//! Texts through `ModemManager`: a received text moves from the modem's
//! storage into `messages.db`; a sent one goes out through a modem that has
//! `Messaging`. Two SIMs are two modems.

use std::collections::HashMap;
use std::time::{Duration, Instant};

use async_io::Timer;
use futures_lite::StreamExt;
use marathon_rt::{
    io, log,
    sims::{self, Card, Choice},
};
use phonenumber::country;
use zbus::fdo::{ObjectManagerProxy, PropertiesProxy};
use zbus::{MatchRule, MessageStream};
use zbus::{OwnedObjectPath, OwnedVariant as OwnedValue, Variant as Value};

use crate::mmsc::Link;
use crate::picture::{self, Notice};
use crate::store::Message;
use crate::{mms, now_ms, pdu, Core, SmsService};

const MM: &str = "org.freedesktop.ModemManager1";
const MESSAGING: &str = "org.freedesktop.ModemManager1.Modem.Messaging";
const SMS: &str = "org.freedesktop.ModemManager1.Sms";
const MODEM: &str = "org.freedesktop.ModemManager1.Modem";
const SIM: &str = "org.freedesktop.ModemManager1.Sim";
const BEARER: &str = "org.freedesktop.ModemManager1.Bearer";
pub const PROVIDERS: &str = "/usr/share/mobile-broadband-provider-info/serviceproviders.xml";
/// Marathon's additions to the carrier database (marathon-base-config), in
/// AOSP's apns-conf.xml format; read before it.
const MARATHON_APNS: &str = "/usr/share/marathon/apns-conf.xml";
/// `MARATHON_APNS`, or the file that the tests name.
pub fn marathon_apns() -> String {
    std::env::var("MARATHON_APNS_CONF").unwrap_or_else(|_| MARATHON_APNS.to_owned())
}
/// Android's carrier list with the device's own additions.
pub const APNS: &str = "/usr/share/mobile-broadband-provider-info/apns-conf.xml";
/// `MMSmsState`.
/// The state of a modem on a network, or more than that.
const REGISTERED: i32 = 8;
const RECEIVING: u32 = 2;
const RECEIVED: u32 = 3;
const SENT: u32 = 5;

#[zbus::proxy(
    interface = "org.freedesktop.ModemManager1.Modem.Messaging",
    default_service = "org.freedesktop.ModemManager1"
)]
trait Messaging {
    fn list(&self) -> zbus::Result<Vec<OwnedObjectPath>>;
    fn create(&self, properties: HashMap<&str, Value<'_>>) -> zbus::Result<OwnedObjectPath>;
    fn delete(&self, path: &OwnedObjectPath) -> zbus::Result<()>;
}

#[zbus::proxy(
    interface = "org.freedesktop.ModemManager1.Sms",
    default_service = "org.freedesktop.ModemManager1"
)]
trait Sms {
    fn send(&self) -> zbus::Result<()>;
}

/// An ISO 8601 time (`ModemManager`'s and mmsd-tng's) as Unix milliseconds.
pub fn iso_ms(text: &str) -> Option<i64> {
    let digits = |s: &str| s.parse::<u8>().ok();
    let (date, time) = text.trim().split_once('T')?;
    let mut ymd = date.splitn(3, '-');
    let year: i32 = ymd.next()?.parse().ok()?;
    let (month, day) = (digits(ymd.next()?)?, digits(ymd.next()?)?);
    let zone_at = time.find(['Z', '+', '-']).unwrap_or(time.len());
    let (clock, zone) = time.split_at(zone_at);
    let mut hms = clock.split(':');
    let (hour, minute) = (digits(hms.next()?)?, digits(hms.next()?)?);
    let second = hms
        .next()
        .map_or(Some(0), |s| digits(s.split('.').next()?))?;
    let offset = match zone.chars().next() {
        Some(sign @ ('+' | '-')) => {
            let zone: String = zone[1..].chars().filter(char::is_ascii_digit).collect();
            let hours: i64 = zone.get(..2)?.parse().ok()?;
            let minutes: i64 = zone.get(2..4).map_or(Some(0), |m| m.parse().ok())?;
            (hours * 60 + minutes) * 60 * if sign == '-' { -1 } else { 1 }
        }
        _ => 0,
    };
    let utc = tz::UtcDateTime::new(year, month, day, hour, minute, second, 0).ok()?;
    Some((utc.unix_time() - offset) * 1000)
}

/// A SIM's modem.
struct Line {
    slot: i32,
    has_sim: bool,
    modem: MessagingProxy<'static>,
}

/// The modems with messaging, by slot.
async fn modems(bus: &zbus::Connection) -> zbus::Result<Vec<Line>> {
    let manager = ObjectManagerProxy::builder(bus)
        .destination(MM)
        .path("/org/freedesktop/ModemManager1")
        .build()
        .await?;
    let mut found = Vec::new();
    let off = Choice::load().off;
    for (path, interfaces) in manager.get_managed_objects().await? {
        if interfaces.keys().any(|i| i.as_str() == MESSAGING) {
            let modem = interfaces
                .iter()
                .find(|(i, _)| i.as_str() == MODEM)
                .map(|(_, properties)| properties);
            let device = modem.and_then(|m| field::<String>(m, "Device"));
            let sim = modem.and_then(|m| field::<OwnedObjectPath>(m, "Sim"));
            let slot = sims::slot(&device.unwrap_or_default());
            found.push(Line {
                slot,
                // A SIM switched off is as good as none.
                has_sim: sim.is_some_and(|sim| sim.as_str() != "/") && slot != off,
                modem: MessagingProxy::builder(bus).path(path).build().await?,
            });
        }
    }
    found.sort_by_key(|line| line.slot);
    Ok(found)
}

/// The line of the SIM in `slot`, as `sims::settle` has it, else the first.
fn pick(lines: &[(i32, bool)], slot: i32) -> Option<usize> {
    let usable: Vec<i32> = lines.iter().filter(|l| l.1).map(|l| l.0).collect();
    let slot = sims::settle(slot, &usable);
    let at = lines.iter().position(|line| line.0 == slot);
    at.or(if lines.is_empty() { None } else { Some(0) })
}

fn take(mut lines: Vec<Line>, slot: i32) -> Option<Line> {
    let known: Vec<_> = lines.iter().map(|l| (l.slot, l.has_sim)).collect();
    pick(&known, slot).map(|i| lines.swap_remove(i))
}

/// The modem of the SIM in `slot`, else of the only one there is.
async fn modem_of(bus: &zbus::Connection, slot: i32) -> Option<MessagingProxy<'static>> {
    Some(take(modems(bus).await.ok()?, slot)?.modem)
}

/// The slot that `slot` stands for: its own with a SIM in it, else that of
/// the SIM there is.
pub async fn slot_of(bus: &zbus::Connection, slot: i32) -> i32 {
    let lines = modems(bus).await.unwrap_or_default();
    take(lines, slot).map_or(slot, |line| line.slot)
}

/// How many SIMs there are in the phone.
pub async fn sims(bus: &zbus::Connection) -> usize {
    modems(bus)
        .await
        .map_or(0, |lines| lines.iter().filter(|line| line.has_sim).count())
}

fn providers(text: &str) -> Option<roxmltree::Document<'_>> {
    let options = roxmltree::ParsingOptions {
        allow_dtd: true,
        ..roxmltree::ParsingOptions::default()
    };
    roxmltree::Document::parse_with_options(text, options).ok()
}

/// The country of the carrier database's networks with `mcc`.
fn country_of(text: &str, mcc: &str) -> Option<country::Id> {
    providers(text)?
        .descendants()
        .find(|n| n.has_tag_name("network-id") && n.attribute("mcc") == Some(mcc))?
        .ancestors()
        .find(|n| n.has_tag_name("country"))?
        .attribute("code")?
        .to_uppercase()
        .parse()
        .ok()
}

/// An operator's MMS settings, as mmsd-tng names them.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Carrier {
    pub apn: String,
    pub mmsc: String,
    pub proxy: String,
}

/// The carrier database's MMS settings for `operator` (MCC and MNC), all of
/// those that its carriers have.
pub fn carriers_of(text: &str, operator: &str) -> Vec<Carrier> {
    let Some(doc) = providers(text) else {
        return Vec::new();
    };
    doc.descendants()
        .filter(|n| {
            n.has_tag_name("network-id")
                && n.attribute("mcc")
                    .and_then(|mcc| operator.strip_prefix(mcc))
                    .is_some_and(|mnc| n.attribute("mnc") == Some(mnc))
        })
        .filter_map(|n| n.parent())
        .flat_map(|gsm| gsm.children().filter(|n| n.has_tag_name("apn")))
        .filter(|apn| {
            apn.children()
                .any(|n| n.has_tag_name("usage") && n.attribute("type") == Some("mms"))
        })
        .filter_map(|apn| {
            let text = |tag: &str| {
                apn.children()
                    .find(|n| n.has_tag_name(tag))
                    .and_then(|n| n.text())
                    .map(|t| t.trim().to_owned())
            };
            Some(Carrier {
                apn: apn.attribute("value")?.to_owned(),
                mmsc: text("mmsc")?,
                proxy: text("mmsproxy").unwrap_or_default(),
            })
        })
        .collect()
}

/// The one of `carriers_of` whose APN is `data_apn` if there is one, as
/// mmsd-tng picks, else the first, as oFono's provisioning does.
pub fn carrier_of(text: &str, operator: &str, data_apn: &str) -> Option<Carrier> {
    let mut found = carriers_of(text, operator);
    let pick = found
        .iter()
        .position(|c| c.apn.eq_ignore_ascii_case(data_apn))
        .unwrap_or(0);
    (!found.is_empty()).then(|| found.swap_remove(pick))
}

/// The MMS settings for a SIM in an apns-conf.xml (AOSP's format). Rows of
/// this very carrier on another's network come before the network's own, then
/// one whose APN is `data_apn`, which needs no connection of its own.
pub fn carrier_of_apns(text: &str, card: &Card, data_apn: &str) -> Option<Carrier> {
    let doc = roxmltree::Document::parse(text).ok()?;
    let get = |n: &roxmltree::Node<'_, '_>, key: &str| {
        n.attribute(key).unwrap_or_default().trim().to_owned()
    };
    doc.descendants()
        .filter(|n| n.has_tag_name("apn"))
        .filter(|n| {
            card.operator
                .strip_prefix(&get(n, "mcc"))
                .is_some_and(|mnc| !mnc.is_empty() && mnc == get(n, "mnc"))
                && get(n, "type")
                    .split(',')
                    .any(|t| matches!(t.trim(), "mms" | "*"))
        })
        .filter_map(|n| {
            let own = card.is_for(&get(&n, "mvno_type"), &get(&n, "mvno_match_data"));
            if !own && !get(&n, "mvno_type").is_empty() {
                return None;
            }
            let (proxy, port) = (get(&n, "mmsproxy"), get(&n, "mmsport"));
            let carrier = Carrier {
                apn: get(&n, "apn"),
                mmsc: get(&n, "mmsc"),
                proxy: if proxy.is_empty() || port.is_empty() {
                    proxy
                } else {
                    format!("{proxy}:{port}")
                },
            };
            let same = carrier.apn.eq_ignore_ascii_case(data_apn);
            (!carrier.apn.is_empty() && !carrier.mmsc.is_empty())
                .then_some(((!own, !same), carrier))
        })
        .min_by_key(|(rank, _)| *rank)
        .map(|(_, carrier)| carrier)
}

async fn properties(bus: &zbus::Connection, path: OwnedObjectPath) -> Option<PropertiesProxy<'_>> {
    PropertiesProxy::builder(bus)
        .destination(MM)
        .path(path)
        .build()
        .await
        .ok()
}

/// The carrier of the SIM in `slot`.
pub async fn card(bus: &zbus::Connection, slot: i32) -> Option<Card> {
    let modem = modem_of(bus, slot).await?;
    let sim = properties(bus, modem.inner().path().to_owned().into())
        .await?
        .get(MODEM.try_into().ok()?, "Sim")
        .await
        .ok()?;
    let sim = OwnedObjectPath::try_from(sim).ok()?;
    if sim.as_str() == "/" {
        return None;
    }
    let card = properties(bus, sim)
        .await?
        .get_all(SIM.try_into().ok()?)
        .await
        .ok()?;
    Some(Card::read(&card)).filter(|card| card.operator.len() >= 5)
}

/// Whether the SIM in `slot` itself, no other, is on a mobile network.
pub async fn has_network(bus: &zbus::Connection, slot: i32) -> bool {
    let lines = modems(bus).await.unwrap_or_default();
    let Some(line) = lines.into_iter().find(|l| l.slot == slot && l.has_sim) else {
        return false;
    };
    let path = line.modem.inner().path().to_owned().into();
    let Some(modem) = properties(bus, path).await else {
        return false;
    };
    let Ok(interface) = MODEM.try_into() else {
        return false;
    };
    let state = modem.get(interface, "State").await;
    state.is_ok_and(|state| i32::try_from(state).is_ok_and(|state| state >= REGISTERED))
}

/// The data SIM's home network, as MCC and MNC.
async fn home_operator(bus: &zbus::Connection) -> Option<String> {
    Some(card(bus, Choice::load().data).await?.operator)
}

/// The connected bearers of the SIM in `slot`: the APN and all else of each.
async fn bearers(
    bus: &zbus::Connection,
    slot: i32,
) -> Option<Vec<(String, HashMap<String, OwnedValue>)>> {
    let modem = modem_of(bus, slot).await?;
    let bearers = properties(bus, modem.inner().path().to_owned().into())
        .await?
        .get(MODEM.try_into().ok()?, "Bearers")
        .await
        .ok()?;
    let mut connected = Vec::new();
    for bearer in Vec::<OwnedObjectPath>::try_from(bearers).ok()? {
        let Some(props) = properties(bus, bearer).await else {
            continue;
        };
        let bearer = props.get_all(BEARER.try_into().ok()?).await.ok()?;
        if field::<bool>(&bearer, "Connected") == Some(true) {
            let settings: HashMap<String, OwnedValue> = field(&bearer, "Properties")?;
            connected.push((field(&settings, "apn").unwrap_or_default(), bearer));
        }
    }
    Some(connected)
}

/// The APN of the connected bearer of the SIM in `slot`.
pub async fn apn(bus: &zbus::Connection, slot: i32) -> Option<String> {
    let (apn, _) = bearers(bus, slot).await?.into_iter().next()?;
    Some(apn)
}

/// The connection of the SIM in `slot` on `apn`, or without one the first
/// that there is.
pub async fn link(bus: &zbus::Connection, slot: i32, apn: Option<&str>) -> Option<Link> {
    bearers(bus, slot)
        .await?
        .into_iter()
        .filter(|(on, _)| apn.is_none_or(|apn| on.eq_ignore_ascii_case(apn)))
        .find_map(|(_, bearer)| link_of(&bearer))
}

fn link_of(bearer: &HashMap<String, OwnedValue>) -> Option<Link> {
    let config = |key: &str| field::<HashMap<String, OwnedValue>>(bearer, key).unwrap_or_default();
    let (v4, v6) = (config("Ip4Config"), config("Ip6Config"));
    let dns = [&v4, &v6]
        .iter()
        .flat_map(|config| ["dns1", "dns2", "dns3"].map(|key| field::<String>(config, key)))
        .filter_map(|server| server?.parse().ok())
        .collect();
    Some(Link {
        interface: field(bearer, "Interface").filter(|i: &String| !i.is_empty())?,
        dns,
        v4: field::<String>(&v4, "address").is_some(),
        v6: field::<String>(&v6, "address").is_some(),
    })
}

/// Rekeys the threads when the SIM's country is first known or changes.
async fn follow_region(core: &Core, bus: &zbus::Connection, known: &mut Option<String>) {
    let Some(mcc) = home_operator(bus)
        .await
        .and_then(|o| o.get(..3).map(str::to_owned))
    else {
        return;
    };
    if known.as_ref() == Some(&mcc) {
        return;
    }
    *known = Some(mcc.clone());
    let lookup = mcc.clone();
    let region =
        blocking::unblock(move || country_of(&std::fs::read_to_string(PROVIDERS).ok()?, &lookup))
            .await;
    let Some(region) = region else {
        return log::warn("Sms", format_args!("no country for MCC {mcc}"));
    };
    match core.store.with(move |s| s.set_region(region)).await {
        Ok(true) => {
            SmsService::conversations_changed(&core.sms()).await.ok();
        }
        Ok(false) => {}
        Err(e) => {
            *known = None;
            log::warn("Sms", format_args!("cannot rekey the threads: {e}"));
        }
    }
}

fn field<T: TryFrom<OwnedValue>>(props: &HashMap<String, OwnedValue>, key: &str) -> Option<T> {
    props
        .get(key)
        .and_then(|v| v.try_clone().ok())
        .and_then(|v| T::try_from(v).ok())
}

/// A text without the code that Google Messages puts after one it could not
/// send as a chat: " ~" and some sixteen letters and digits, which tell only
/// that app something. Marks that show nothing may stand around it.
fn without_chat_code(text: &str) -> &str {
    let blank = |c: char| {
        c.is_whitespace()
            || c.is_control()
            || matches!(c, '\u{200b}'..='\u{200f}' | '\u{2060}'..='\u{2064}' | '\u{feff}')
    };
    let Some((said, code)) = text.trim_end_matches(blank).rsplit_once('~') else {
        return text;
    };
    let is_code = (12..=24).contains(&code.len())
        && code
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"+/-_=".contains(&b))
        && code.bytes().any(|b| b.is_ascii_uppercase())
        && code.bytes().any(|b| b.is_ascii_lowercase());
    let words = said.trim_end_matches(blank);
    if is_code && words.len() < said.len() && !words.is_empty() {
        words
    } else {
        text
    }
}

/// How long a text of several parts waits for a missing part before the
/// parts that came are kept: a network retries a part it could not deliver
/// within minutes (one came six minutes late in testing). The tests shorten
/// it with `MARATHON_SMS_PARTS_WAIT_MS`.
fn parts_wait() -> Duration {
    std::env::var("MARATHON_SMS_PARTS_WAIT_MS")
        .ok()
        .and_then(|ms| ms.parse().ok())
        .map_or(Duration::from_mins(15), Duration::from_millis)
}

/// Stores a text from the modem unless it is stored already; false if the
/// store could not say, so the text stays on the modem.
async fn keep(
    core: &Core,
    props: &HashMap<String, OwnedValue>,
    text: String,
    status: &'static str,
    slot: i32,
) -> bool {
    let sender: String = field(props, "Number").unwrap_or_default();
    let timestamp = field::<String>(props, "Timestamp")
        .and_then(|t| iso_ms(&t))
        .unwrap_or_else(now_ms);
    let (who, said) = (sender.clone(), text.clone());
    match core
        .store
        .with(move |s| s.has(&who, timestamp, &said))
        .await
    {
        Ok(false) => {
            core.receive(
                sender,
                text,
                timestamp,
                status,
                String::new(),
                Vec::new(),
                slot,
            )
            .await;
            true
        }
        Ok(true) => true,
        Err(e) => {
            log::warn(
                "Sms",
                format_args!("cannot check whether a text from {sender} is stored: {e}"),
            );
            false
        }
    }
}

/// Moves each received text into the store. A text still arriving is left
/// until `parts_wait` after it was first seen in `arriving`, then its parts
/// so far are kept as incomplete; a part that comes later arrives as a text
/// of its own. One without text (an MMS notification) is fetched by
/// `picture`, which deletes it when done.
/// Returns when the next text still arriving is due.
async fn drain(
    core: &Core,
    bus: &zbus::Connection,
    arriving: &mut HashMap<OwnedObjectPath, Instant>,
) -> zbus::Result<Option<Instant>> {
    let wait = parts_wait();
    let mut seen = Vec::new();
    let mut due: Option<Instant> = None;
    let by_sim = mms::by_sim(core);
    let mut failed = None;
    for Line { slot, modem, .. } in modems(bus).await? {
        let texts = match modem.list().await {
            Ok(texts) => texts,
            // That of a SIM switched off; the other one has its own.
            Err(e) => {
                failed = Some(e);
                continue;
            }
        };
        for path in texts {
            let props = PropertiesProxy::builder(bus)
                .destination(MM)
                .path(&path)
                .build()
                .await?;
            let props = props.get_all(SMS.try_into()?).await?;
            let state: u32 = field(&props, "State").unwrap_or_default();
            let text: String = field(&props, "Text").unwrap_or_default();
            let text = without_chat_code(&text).to_owned();
            let done = match state {
                SENT => true,
                RECEIVED if text.is_empty() && by_sim => {
                    let data: Vec<u8> = field(&props, "Data").unwrap_or_default();
                    if let Some(told) = pdu::notification(&data) {
                        picture::arrived(core, slot, Notice::Modem(path.clone()), told).await;
                    } else {
                        picture::unread(slot, &path, data.len());
                    }
                    false
                }
                RECEIVED if !text.is_empty() => keep(core, &props, text, "received", slot).await,
                RECEIVING => {
                    let since = *arriving.entry(path.clone()).or_insert_with(Instant::now);
                    if since.elapsed() < wait {
                        let at = since + wait;
                        due = Some(due.map_or(at, |d| d.min(at)));
                        false
                    } else if text.is_empty() {
                        log::warn("Sms", format_args!("{path} never came in full"));
                        true
                    } else {
                        keep(core, &props, text, "incomplete", slot).await
                    }
                }
                _ => false,
            };
            if done {
                if let Err(e) = modem.delete(&path).await {
                    log::warn(
                        "Sms",
                        format_args!("cannot delete {path} from the modem: {e}"),
                    );
                }
            }
            seen.push(path);
        }
    }
    if let Some(e) = failed {
        return Err(e);
    }
    arriving.retain(|path, _| seen.contains(path));
    Ok(due)
}

/// A rule's signals, or none if it cannot be followed.
async fn signals(
    bus: &zbus::Connection,
    rule: zbus::Result<MatchRule<'static>>,
    what: &str,
) -> futures_lite::stream::Boxed<()> {
    let stream = match rule {
        Ok(rule) => MessageStream::for_match_rule(rule, bus, None).await,
        Err(e) => Err(e),
    };
    match stream {
        Ok(stream) => stream.map(|_| ()).boxed(),
        Err(e) => {
            log::warn("Sms", format_args!("no {what}: {e}"));
            futures_lite::stream::pending().boxed()
        }
    }
}

/// Whether a modem that goes from one state to another gets its network.
const fn is_registration(old: i32, new: i32) -> bool {
    old < REGISTERED && new >= REGISTERED
}

/// Each time a SIM gets a mobile network.
async fn registrations(bus: &zbus::Connection) -> futures_lite::stream::Boxed<()> {
    let rule = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender(MM)
        .interface(MODEM)
        .member("StateChanged")
        .build();
    let stream = match rule {
        Ok(rule) => MessageStream::for_match_rule(rule, bus, None).await,
        Err(e) => Err(e),
    };
    match stream {
        Ok(stream) => stream
            .filter_map(|message| {
                let (old, new, _): (i32, i32, u32) = message.ok()?.body().deserialize().ok()?;
                is_registration(old, new).then_some(())
            })
            .boxed(),
        Err(e) => {
            log::warn("Sms", format_args!("cannot follow the networks: {e}"));
            futures_lite::stream::pending().boxed()
        }
    }
}

/// Drains the modem at start, on each `Messaging.Added` and change to a text, when a SIM gets its network, when `ModemManager`
/// comes onto the bus and, while it is there, once a minute and when a text
/// still arriving is due. While it is not
/// there nothing is asked of it (asking would try to start it) and a failure
/// is logged once, not each minute.
pub async fn watch(core: &Core) {
    let Ok(bus) = io::system_bus().await else {
        return log::warn("Sms", "no system bus");
    };
    let dbus = zbus::fdo::DBusProxy::new(&bus).await.ok();
    let mut owner_changed = match &dbus {
        Some(dbus) => match dbus.receive_name_owner_changed_with_args(&[(0, MM)]).await {
            Ok(stream) => stream.map(|_| ()).boxed(),
            Err(e) => {
                log::warn("Sms", format_args!("cannot follow ModemManager: {e}"));
                futures_lite::stream::pending().boxed()
            }
        },
        None => futures_lite::stream::pending().boxed(),
    };
    let added = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender(MM)
        .interface(MESSAGING)
        .member("Added")
        .build();
    // A text of several parts is added when its first part comes, and is
    // received when its last part does.
    let changed = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender(MM)
        .path_namespace("/org/freedesktop/ModemManager1/SMS")
        .interface("org.freedesktop.DBus.Properties")
        .member("PropertiesChanged")
        .arg(0, SMS)
        .build();
    let mut added =
        signals(&bus, added, "Messaging.Added")
            .await
            .or(signals(&bus, changed, "Sms changes").await);
    // What waits for a SIM's own network is fetched as soon as that is there.
    let mut registered = registrations(&bus).await;
    let (mut mcc, mut carrier) = (None, None);
    let mut failing: Option<String> = None;
    let mut arriving = HashMap::new();
    loop {
        let mut due = None;
        let present = match &dbus {
            Some(dbus) => match zbus::names::BusName::try_from(MM) {
                Ok(name) => dbus.name_has_owner(name).await.unwrap_or(true),
                Err(_) => true,
            },
            None => true,
        };
        let result = if present {
            follow_region(core, &bus, &mut mcc).await;
            mms::follow_carrier(core, &mut carrier).await;
            picture::fetch_kept(core).await;
            drain(core, &bus, &mut arriving)
                .await
                .map(|next| due = next)
                .map_err(|e| e.to_string())
        } else {
            Err("ModemManager is not running".to_owned())
        };
        match result {
            Err(e) if failing.as_ref() != Some(&e) => {
                log::warn("Sms", format_args!("cannot read the modem's texts: {e}"));
                failing = Some(e);
            }
            Err(_) => {}
            Ok(()) => {
                if failing.take().is_some() {
                    log::warn("Sms", "the modem's texts can be read again");
                }
            }
        }
        let signal = futures_lite::future::or(async { added.next().await.unwrap_or(()) }, async {
            owner_changed.next().await.unwrap_or(());
        });
        let signal = futures_lite::future::or(signal, async {
            registered.next().await.unwrap_or(());
        });
        if present {
            futures_lite::future::or(signal, async {
                let sweep = Instant::now() + Duration::from_mins(1);
                Timer::at(due.map_or(sweep, |due: Instant| due.min(sweep))).await;
            })
            .await;
        } else {
            signal.await;
        }
    }
}

/// Why a text was not sent, as `SendFailed` names it: the app words it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SendError {
    /// No modem, or none with messaging yet.
    NoModem,
    /// The SIM has no message centre number.
    NoSmsc,
    /// No network, or it did not answer.
    Network,
    /// The SIM is missing, locked or failing.
    Sim,
    /// The network or modem refused it.
    Refused,
    /// Anything else.
    Failed,
}

impl SendError {
    pub fn code(self) -> &'static str {
        match self {
            SendError::NoModem => "no-modem",
            SendError::NoSmsc => "no-smsc",
            SendError::Network => "network",
            SendError::Sim => "sim",
            SendError::Refused => "refused",
            SendError::Failed => "failed",
        }
    }

    /// `ModemManager`'s error, by its D-Bus name (`...Error.Message.<name>`,
    /// the modem's CMS error).
    fn of(e: &zbus::Error) -> SendError {
        let name = match e {
            zbus::Error::MethodError(name, _, _) => name.as_str(),
            _ => return SendError::Failed,
        };
        match name.rsplit('.').next().unwrap_or_default() {
            "SmscAddressUnknown" => SendError::NoSmsc,
            "NoNetwork" | "NetworkTimeout" => SendError::Network,
            "SimNotInserted" | "SimPin" | "PhSimPin" | "SimFailure" | "SimBusy" | "SimWrong"
            | "SimPuk" | "SimPin2" | "SimPuk2" => SendError::Sim,
            "NotAllowed" | "NotSupported" | "SmsServiceReserved" => SendError::Refused,
            _ => SendError::Failed,
        }
    }
}

/// How long a send waits for a modem with messaging: `ModemManager` adds it
/// a few seconds after the modem, and again after it restarts.
const MESSAGING_WAIT: Duration = Duration::from_secs(10);

async fn messaging_modem(bus: &zbus::Connection, slot: i32) -> Option<Line> {
    let until = std::time::Instant::now() + MESSAGING_WAIT;
    loop {
        match modems(bus).await {
            Ok(m) if !m.is_empty() => return take(m, slot),
            Ok(_) => {}
            Err(e) => log::warn("Sms", format_args!("no modem: {e}")),
        }
        if std::time::Instant::now() >= until {
            return None;
        }
        Timer::after(Duration::from_secs(1)).await;
    }
}

/// Sends through the SIM in `slot` if it is there; `used` is the one it went by.
async fn send_through_modem(
    recipient: &str,
    text: &str,
    slot: i32,
    used: &mut i32,
) -> Result<(), SendError> {
    let bus = io::system_bus().await.map_err(|e| {
        log::warn("Sms", format_args!("no system bus: {e}"));
        SendError::NoModem
    })?;
    let line = messaging_modem(&bus, slot)
        .await
        .ok_or(SendError::NoModem)?;
    *used = line.slot;
    let modem = line.modem;
    let properties = HashMap::from([
        ("number", Value::from(recipient)),
        ("text", Value::from(text)),
    ]);
    let path = modem.create(properties).await.map_err(|e| {
        log::warn(
            "Sms",
            format_args!("the modem would not take the text: {e}"),
        );
        SendError::of(&e)
    })?;
    let sms = SmsProxy::builder(&bus)
        .path(path)
        .build()
        .await
        .map_err(|e| {
            log::warn("Sms", format_args!("{e}"));
            SendError::Failed
        })?;
    sms.send().await.map_err(|e| {
        log::warn("Sms", format_args!("the text was not sent: {e}"));
        SendError::of(&e)
    })
}

/// Deletes a text of the SIM in `slot` from its modem.
pub async fn delete(slot: i32, path: &OwnedObjectPath) -> bool {
    let Ok(bus) = io::system_bus().await else {
        return false;
    };
    let Some(modem) = modem_of(&bus, slot).await else {
        return false;
    };
    modem
        .delete(path)
        .await
        .inspect_err(|e| {
            log::warn(
                "Sms",
                format_args!("cannot delete {path} from the modem: {e}"),
            );
        })
        .is_ok()
}

/// The SIM a message to `recipient` goes by: the one in `slot`, or with 0 that
/// of the chat; the other where that is not in the phone or off.
pub async fn settled(core: &Core, recipient: &str, slot: i32) -> i32 {
    let slot = if matches!(slot, 1 | 2) {
        slot
    } else {
        sim_for(core, recipient.to_owned()).await
    };
    match io::system_bus().await {
        Ok(system) => slot_of(&system, slot).await,
        Err(_) => slot,
    }
}

/// The SIM a text to `recipient` goes by unless told otherwise, 0 to ask.
pub async fn sim_for(core: &Core, recipient: String) -> i32 {
    let last = core.store.with(move |s| s.last_sim(&recipient)).await;
    Choice::load().for_text(last.unwrap_or_else(|e| {
        log::warn("Sms", format_args!("cannot look up a chat's SIM: {e}"));
        None
    }))
}

/// Sends a text by the SIM in `slot`, or the one that fits for 0, and stores
/// it as sent, or as failed with `SendFailed`.
pub async fn send(core: &Core, recipient: String, text: String, slot: i32) {
    if recipient.is_empty() || text.is_empty() {
        return core.send_failed(&recipient, SendError::Failed.code()).await;
    }
    let (sim, sent) = give(core, &recipient, &text, slot).await;
    keep_sent(core, recipient, text, sim, sent).await;
}

/// Hands a text to the network: the SIM it went by, and how.
pub async fn give(
    core: &Core,
    recipient: &str,
    text: &str,
    slot: i32,
) -> (i32, Result<(), SendError>) {
    let mut sim = settled(core, recipient, slot).await;
    let sent = match crate::wifi::send(sim, recipient, text).await {
        Some(sent) => sent.map_err(|e| {
            log::warn(
                "Sms",
                format_args!("the text did not go over the internet: {e}"),
            );
            SendError::Failed
        }),
        None => send_through_modem(recipient, text, sim, &mut sim).await,
    };
    (sim, sent)
}

/// Stores a text as sent or failed and says so.
pub async fn keep_sent(
    core: &Core,
    recipient: String,
    text: String,
    sim: i32,
    sent: Result<(), SendError>,
) {
    let timestamp = now_ms();
    let (to, body, ok) = (recipient.clone(), text, sent.is_ok());
    let stored = core
        .store
        .with(move |s| {
            let status = if ok { "sent" } else { "failed" };
            s.insert(&Message {
                sender: "me",
                recipient: &to,
                text: &body,
                timestamp,
                outgoing: true,
                status,
                mms_path: "",
                sim,
            })
        })
        .await;
    if let Err(e) = stored {
        log::warn(
            "Sms",
            format_args!("cannot store a text to {recipient}: {e}"),
        );
    }
    SmsService::conversations_changed(&core.sms()).await.ok();
    match sent {
        Ok(()) => SmsService::message_sent(&core.sms(), &recipient, timestamp)
            .await
            .ok(),
        Err(reason) => SmsService::send_failed(&core.sms(), &recipient, reason.code())
            .await
            .ok(),
    };
}

#[cfg(test)]
mod tests {
    use super::{
        carrier_of, carrier_of_apns, country, country_of, is_registration, iso_ms, pick,
        without_chat_code, Card, Carrier, SendError,
    };

    #[test]
    fn a_network_that_comes_is_told_from_data_that_connects() {
        assert!(is_registration(3, 8));
        assert!(is_registration(7, 11));
        assert!(!is_registration(8, 10));
        assert!(!is_registration(11, 8));
        assert!(!is_registration(8, 3));
    }

    #[test]
    fn a_text_loses_only_the_code_of_a_chat_app() {
        assert_eq!(
            without_chat_code("Yes I got it ~RU8XAgBGku7A5Qgx"),
            "Yes I got it"
        );
        assert_eq!(
            without_chat_code("Two\nlines ~aB3-_xYz01234567"),
            "Two\nlines"
        );
        assert_eq!(
            without_chat_code("Did it come? \u{200b}~GUimHABOMkaNXAg\u{0}\u{2060}"),
            "Did it come?"
        );
        for text in [
            "",
            "~RU8XAgBGku7A5Qgx",
            "home in ~20 minutes",
            "see you ~Alexandra",
            "see /home/me~RU8XAgBGku7A5Qgx",
            "it was ~extraordinarily late",
            "ends in ~",
        ] {
            assert_eq!(without_chat_code(text), text);
        }
    }

    #[test]
    fn a_text_goes_by_the_chosen_sim_or_the_one_there_is() {
        assert_eq!(pick(&[(1, true), (2, true)], 2), Some(1));
        assert_eq!(pick(&[(1, true), (2, true)], 1), Some(0));
        assert_eq!(pick(&[(1, true), (2, false)], 2), Some(0));
        assert_eq!(pick(&[(1, false), (2, true)], 1), Some(1));
        assert_eq!(pick(&[(1, false)], 1), Some(0));
        assert_eq!(pick(&[], 1), None);
    }

    #[test]
    #[allow(clippy::unwrap_used, reason = "tests")]
    fn a_modem_error_is_named_by_its_cms_error() {
        let error = |name: &str| {
            zbus::Error::MethodError(
                zbus::names::OwnedErrorName::try_from(name.to_owned()).unwrap(),
                Some("text the app never shows".into()),
                zbus::message::Message::method_call("/", "x")
                    .build(&())
                    .unwrap(),
            )
        };
        let prefix = "org.freedesktop.ModemManager1.Error.Message.";
        assert_eq!(
            SendError::of(&error(&format!("{prefix}SmscAddressUnknown"))),
            SendError::NoSmsc
        );
        assert_eq!(
            SendError::of(&error(&format!("{prefix}NetworkTimeout"))),
            SendError::Network
        );
        assert_eq!(
            SendError::of(&error(&format!("{prefix}SimPin"))),
            SendError::Sim
        );
        assert_eq!(
            SendError::of(&error(&format!("{prefix}NotAllowed"))),
            SendError::Refused
        );
        assert_eq!(
            SendError::of(&error("org.freedesktop.ModemManager1.Error.Core.Failed")),
            SendError::Failed
        );
        assert_eq!(SendError::NoSmsc.code(), "no-smsc");
    }

    #[test]
    fn an_mcc_names_its_carriers_country() {
        let providers = r#"<?xml version="1.0"?>
<!DOCTYPE serviceproviders SYSTEM "serviceproviders.2.dtd">
<serviceproviders format="2.0">
<country code="gb"><provider><gsm><network-id mcc="234" mnc="15"/></gsm></provider></country>
<country code="ie"><provider><gsm><network-id mcc="272" mnc="01"/></gsm></provider></country>
</serviceproviders>"#;
        assert_eq!(country_of(providers, "272"), Some(country::Id::IE));
        assert_eq!(country_of(providers, "999"), None);
    }

    #[test]
    fn marathons_carrier_file_gives_tesco_its_mms_settings() {
        let xml = include_str!("../../../packaging/packages/marathon-base-config/apns-conf.xml");
        let tesco = Carrier {
            apn: "tescomobile.liffeytelecom.com".to_owned(),
            mmsc: "http://mmc1/servlets/mms".to_owned(),
            proxy: "10.1.11.19:8080".to_owned(),
        };
        let of = |operator: &str| {
            let card = Card {
                operator: operator.to_owned(),
                ..Card::default()
            };
            carrier_of_apns(xml, &card, "")
        };
        assert_eq!(of("27211"), Some(tesco));
        // eir's entry is data only: its MMS settings come from the database.
        assert_eq!(of("27203"), None);
        assert_eq!(of("2721"), None);
    }

    #[test]
    fn an_operator_has_its_mms_settings() {
        let providers = r#"<?xml version="1.0"?>
<serviceproviders format="2.0">
<country code="ie">
<provider><name>eir</name><gsm><network-id mcc="272" mnc="03"/>
  <apn value="broadband.eircommbb.ie"><usage type="internet"/></apn>
  <apn value="mms.mymeteor.ie"><usage type="mms"/>
    <mmsc>http://mms.mymeteor.ie</mmsc><mmsproxy>10.85.85.85:8799</mmsproxy></apn>
</gsm></provider>
<provider><name>Meteor</name><gsm><network-id mcc="272" mnc="03"/>
  <apn value="data.mymeteor.ie"><usage type="internet"/></apn>
</gsm></provider>
<provider><name>Three</name><gsm><network-id mcc="272" mnc="05"/><network-id mcc="272" mnc="02"/>
  <apn value="3ireland.ie"><usage type="mms"/><mmsc>http://mms.um.3ireland.ie:10021/mmsc</mmsc></apn>
  <apn value="mms.3ireland.ie"><usage type="mms"/><mmsc>http://mms.3ireland.ie/mmsc</mmsc></apn>
</gsm></provider>
</country></serviceproviders>"#;
        let eir = Carrier {
            apn: "mms.mymeteor.ie".to_owned(),
            mmsc: "http://mms.mymeteor.ie".to_owned(),
            proxy: "10.85.85.85:8799".to_owned(),
        };
        assert_eq!(carrier_of(providers, "27203", ""), Some(eir));
        let apn = |operator: &str, data: &str| carrier_of(providers, operator, data).map(|c| c.apn);
        assert_eq!(apn("27205", "x").as_deref(), Some("3ireland.ie"));
        assert_eq!(
            apn("27205", "MMS.3ireland.ie").as_deref(),
            Some("mms.3ireland.ie")
        );
        assert_eq!(apn("27202", "").as_deref(), Some("3ireland.ie"));
        assert_eq!(carrier_of(providers, "2720", ""), None);
        assert_eq!(carrier_of(providers, "27201", ""), None);
    }

    #[test]
    fn a_sims_own_mms_settings_come_first() {
        let list = r#"<apns>
  <apn carrier="Dish" mcc="310" mnc="240" apn="wireless.dish.com" mmsc="http://dish/mms" type="default,mms"/>
  <apn carrier="Fi" mcc="310" mnc="240" apn="h2g2" mmsc="http://fi/mms" type="default,mms,ia" mvno_type="gid" mvno_match_data="4276"/>
  <apn carrier="A" mcc="272" mnc="03" apn="data" type="default"/>
  <apn carrier="B" mcc="272" mnc="03" apn="mms" mmsc="http://ie/mms" mmsproxy="10.0.0.1" mmsport="8080" type="mms"/>
  <apn carrier="C" mcc="272" mnc="03" apn="Both" mmsc="http://ie/both" type="default,mms"/>
</apns>"#;
        let apn = |operator: &str, group: &str, data: &str| {
            let card = Card {
                operator: operator.to_owned(),
                group: group.to_owned(),
                ..Card::default()
            };
            carrier_of_apns(list, &card, data).map(|c| (c.apn, c.proxy))
        };
        let is = |apn: &str, proxy: &str| Some((apn.to_owned(), proxy.to_owned()));
        assert_eq!(apn("310240", "4276ff", "wireless.dish.com"), is("h2g2", ""));
        assert_eq!(apn("310240", "", ""), is("wireless.dish.com", ""));
        assert_eq!(apn("27203", "", ""), is("mms", "10.0.0.1:8080"));
        assert_eq!(apn("27203", "", "both"), is("Both", ""));
        assert_eq!(apn("310", "", ""), None);
        assert_eq!(apn("", "", ""), None);
    }

    #[test]
    fn modem_times_keep_their_zone() {
        assert_eq!(iso_ms("2026-10-20T10:00:00Z"), Some(1_792_490_400_000));
        assert_eq!(iso_ms("2026-10-20T12:00:00+02"), Some(1_792_490_400_000));
        assert_eq!(iso_ms("2026-10-20T05:30:00-0430"), Some(1_792_490_400_000));
        assert_eq!(
            iso_ms("2026-10-20T10:00:00.5+00:00"),
            Some(1_792_490_400_000)
        );
        assert_eq!(iso_ms("yesterday"), None);
    }
}
