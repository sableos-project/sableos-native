//! MMS through mmsd-tng (`org.ofono.mms` on the session bus,
//! doc/service-api.txt and doc/message-api.txt in mmsd-tng). mmsd-tng is
//! bus-activated; it is asked for its service at start and whenever it
//! takes its name.

use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use futures_lite::StreamExt;
use image::codecs::jpeg::JpegEncoder;
use image::imageops::FilterType;
use image::{DynamicImage, ImageDecoder, ImageReader};
use marathon_rt::{
    io, log,
    sims::{Card, Choice},
};
use zbus::fdo;
use zbus::{MatchRule, MessageStream};
use zbus::{OwnedObjectPath, OwnedVariant as OwnedValue, Variant as Value};

use crate::pdu::Part;
use crate::{bearer, modem, modem::Carrier, picture, Core, SmsService};

const BUS: &str = "org.ofono.mms";
const MANAGER: &str = "/org/ofono/mms";
const SERVICE: &str = "org.ofono.mms.Service";
const MODEM_MANAGER: &str = "org.ofono.mms.ModemManager";
/// mmsd-tng's MMSC until the carrier's is set.
const UNSET: &str = "http://mms.invalid";
/// A number that no SIM has.
const NO_SIM: &str = "0";
const CARRIER_KEYS: &[&str] = &[
    "CarrierMMSC",
    "MMS_APN",
    "CarrierMMSProxy",
    "DefaultModemNumber",
    "AutoProcessOnConnection",
];
const SERVICE_KEYS: &[&str] = &["UseDeliveryReports"];
/// When mmsd-tng reports no carrier limit.
const DEFAULT_LIMIT: i64 = 300 * 1024;

/// mmsd-tng's service, while it has one.
#[derive(Default)]
pub struct Service {
    path: Option<OwnedObjectPath>,
    max_size: i64,
    /// Two SIMs: each message goes by its own, without mmsd-tng.
    by_sim: bool,
    /// mmsd-tng knows that.
    told: bool,
    /// Since when there is one SIM only.
    alone: Option<Instant>,
}

impl Service {
    /// As the phone was when telephonyd last ran.
    pub fn open() -> Self {
        Self {
            by_sim: std::fs::read_to_string(by_sim_file()).is_ok_and(|s| s.trim() == "1"),
            ..Self::default()
        }
    }
}

type Props = HashMap<String, OwnedValue>;

fn field<T: TryFrom<OwnedValue>>(props: &Props, key: &str) -> Option<T> {
    props
        .get(key)
        .and_then(|v| v.try_clone().ok())
        .and_then(|v| T::try_from(v).ok())
}

fn service(core: &Core) -> Option<OwnedObjectPath> {
    core.mms
        .lock()
        .unwrap_or_else(|_| std::process::abort())
        .path
        .clone()
}

fn available_in(service: &Service) -> bool {
    service.path.is_some() || service.by_sim
}

pub fn available(core: &Core) -> bool {
    available_in(&core.mms.lock().unwrap_or_else(|_| std::process::abort()))
}

async fn call<R>(
    core: &Core,
    path: &str,
    interface: &str,
    method: &str,
    body: &(impl serde::Serialize + zbus::DynamicType),
) -> zbus::Result<R>
where
    R: serde::de::DeserializeOwned + zbus::Type,
{
    core.bus
        .call_method(Some(BUS), path, Some(interface), method, body)
        .await?
        .body()
        .deserialize()
}

async fn discover(core: &Core) {
    let services: Vec<(OwnedObjectPath, Props)> =
        match call(core, MANAGER, "org.ofono.mms.Manager", "GetServices", &()).await {
            Ok(services) => services,
            Err(e) => return log::warn("Mms", format_args!("no mmsd-tng service: {e}")),
        };
    let Some((path, _)) = services.into_iter().next() else {
        return;
    };
    let props: Props = call(core, path.as_str(), SERVICE, "GetProperties", &())
        .await
        .unwrap_or_default();
    let max_size = field::<i64>(&props, "TotalMaxAttachmentSize")
        .or_else(|| field::<u32>(&props, "TotalMaxAttachmentSize").map(i64::from));
    let was = {
        let mut state = core.mms.lock().unwrap_or_else(|_| std::process::abort());
        let was = available_in(&state);
        state.path = Some(path);
        state.max_size = max_size.unwrap_or_default();
        was
    };
    if !was {
        SmsService::mms_available_changed(&core.sms(), true)
            .await
            .ok();
    }
    settle(core).await;
    follow_carrier(core, &mut None).await;
}

/// How a sent message stands, by mmsd-tng's `status`; none while it is still
/// on its way.
fn outcome(status: &str) -> Option<&'static str> {
    match status {
        "sent" | "delivered" => Some("sent"),
        "sending_failed" => Some("failed"),
        _ => None,
    }
}

/// Messages still shown as sending whose end went by unseen, as when
/// telephonyd wasn't running, take the status mmsd-tng has for them.
async fn settle(core: &Core) {
    let waiting = match core.store.with(|s| s.sending_mms()).await {
        Ok(waiting) if waiting.is_empty() => return,
        Ok(waiting) => waiting,
        Err(e) => return log::warn("Mms", format_args!("cannot list unsent messages: {e}")),
    };
    let Some(service) = service(core) else {
        return;
    };
    let known: Vec<(OwnedObjectPath, Props)> =
        match call(core, service.as_str(), SERVICE, "GetMessages", &()).await {
            Ok(known) => known,
            Err(e) => return log::warn("Mms", format_args!("cannot list MMS messages: {e}")),
        };
    for (path, props) in known {
        let status: String = field(&props, "Status").unwrap_or_default();
        if waiting.iter().any(|w| w == path.as_str()) {
            status_changed(core, path.to_string(), &status).await;
        }
    }
}

/// Where the settings that `provision` made are kept, to tell them from the
/// person's own.
fn automatic_file() -> PathBuf {
    marathon_rt::dirs::state().join("marathon/mms-automatic")
}

fn line_of(carrier: &Carrier) -> String {
    format!("{}\n{}\n{}\n", carrier.mmsc, carrier.apn, carrier.proxy)
}

/// What mmsd-tng is set to, "" for no proxy; none while it is unset.
fn set_now(settings: &Props) -> Option<Carrier> {
    let text = |key: &str| field::<String>(settings, key).unwrap_or_default();
    let mmsc = text("CarrierMMSC");
    let proxy = text("CarrierMMSProxy");
    (!mmsc.is_empty() && mmsc != UNSET).then(|| Carrier {
        apn: text("MMS_APN"),
        mmsc,
        proxy: if proxy == "NULL" {
            String::new()
        } else {
            proxy
        },
    })
}

/// Whether `now` is the person's own: neither what was `made` for them last
/// nor what the carrier database, the only source once, has for the SIM.
fn is_own(now: Option<&Carrier>, made: &str, database: &[Carrier]) -> bool {
    now.is_some_and(|now| line_of(now) != made && !database.contains(now))
}

/// Sets mmsd-tng's carrier settings for the SIM that mobile data goes by,
/// unless the person set their own: from Android's carrier list, which knows
/// the carriers on another's network, else from the carrier database.
/// mmsd-tng looks them up itself only by the connected APN, which many
/// networks assign without naming it.
async fn provision(core: &Core, card: Card, apn: String) {
    let settings: Props = match call(core, MANAGER, MODEM_MANAGER, "ViewSettings", &()).await {
        Ok(settings) => settings,
        Err(e) => return log::warn("Mms", format_args!("no MMS settings to see: {e}")),
    };
    let now = set_now(&settings);
    let was = now.clone();
    let operator = card.operator.clone();
    let (carrier, own) = blocking::unblock(move || {
        let read = |path: &str| std::fs::read_to_string(path).unwrap_or_default();
        let providers = read(modem::PROVIDERS);
        let made = std::fs::read_to_string(automatic_file()).unwrap_or_default();
        let database = modem::carriers_of(&providers, &card.operator);
        (look_up(&card, &apn), is_own(was.as_ref(), &made, &database))
    })
    .await;
    if own {
        return;
    }
    let Some(carrier) = carrier else {
        if now.is_none() {
            log::warn(
                "Mms",
                format_args!("no MMS settings for operator {operator}"),
            );
        }
        return;
    };
    let made = line_of(&carrier);
    let kept = blocking::unblock(move || marathon_rt::sims::keep(&automatic_file(), &made)).await;
    if let Err(e) = kept {
        log::warn("Mms", format_args!("cannot keep the MMS settings: {e}"));
    }
    if now.as_ref() == Some(&carrier) {
        return;
    }
    let proxy = if carrier.proxy.is_empty() {
        "NULL".to_owned()
    } else {
        carrier.proxy
    };
    let all = HashMap::from([
        ("CarrierMMSC", Value::from(carrier.mmsc)),
        ("MMS_APN", Value::from(carrier.apn)),
        ("CarrierMMSProxy", Value::from(proxy)),
    ]);
    let set = call::<()>(core, MANAGER, MODEM_MANAGER, "ChangeAllSettings", &(all,)).await;
    if let Err(e) = set {
        return log::warn(
            "Mms",
            format_args!("cannot set the MMS settings for operator {operator}: {e}"),
        );
    }
    process_queue(core).await;
}

/// Where it is kept that messages go by SIM, for the next start: the second
/// SIM may come up late.
fn by_sim_file() -> PathBuf {
    marathon_rt::dirs::state().join("marathon/mms-by-sim")
}

/// How long there must be one SIM only until mmsd-tng sees to it again.
const ONE_SIM_WAIT: Duration = Duration::from_mins(5);

/// Whether `picture` sees to messages, each by its own SIM, and not mmsd-tng.
pub fn by_sim(core: &Core) -> bool {
    core.mms
        .lock()
        .unwrap_or_else(|_| std::process::abort())
        .by_sim
}

/// mmsd-tng sees to one SIM, the first it finds unless it is told a number.
/// With two, it is told one that no SIM has, and `picture` takes its place.
async fn follow_sims(core: &Core, system: &zbus::Connection) {
    let sims = modem::sims(system).await;
    let by_sim = {
        let mut state = core.mms.lock().unwrap_or_else(|_| std::process::abort());
        let alone = if sims == 1 {
            state.alone.get_or_insert_with(Instant::now).elapsed() >= ONE_SIM_WAIT
        } else {
            state.alone = None;
            false
        };
        match sims {
            2.. => true,
            _ if alone => false,
            _ => state.by_sim,
        }
    };
    let (changed, told) = {
        let mut state = core.mms.lock().unwrap_or_else(|_| std::process::abort());
        let was = available_in(&state);
        let changed = state.by_sim != by_sim;
        state.by_sim = by_sim;
        if changed {
            state.told = false;
        }
        ((changed, was != available_in(&state)), state.told)
    };
    if changed.0 {
        let kept = blocking::unblock(move || {
            marathon_rt::sims::keep(&by_sim_file(), if by_sim { "1\n" } else { "0\n" })
        });
        if let Err(e) = kept.await {
            log::warn("Mms", format_args!("cannot keep how messages go: {e}"));
        }
    }
    if changed.1 {
        SmsService::mms_available_changed(&core.sms(), available(core))
            .await
            .ok();
    }
    if !told && sims > 0 && tell_mmsd(core, by_sim).await {
        core.mms
            .lock()
            .unwrap_or_else(|_| std::process::abort())
            .told = true;
    }
}

/// Has mmsd-tng see to the SIM there is, or to none; whether it knows.
async fn tell_mmsd(core: &Core, none: bool) -> bool {
    let number = if none { NO_SIM } else { "NULL" };
    let settings: Props = match call(core, MANAGER, MODEM_MANAGER, "ViewSettings", &()).await {
        Ok(settings) => settings,
        Err(e) => {
            log::warn("Mms", format_args!("no MMS settings to see: {e}"));
            return false;
        }
    };
    let now = field::<String>(&settings, "DefaultModemNumber").unwrap_or_default();
    if now == number || (!none && now != NO_SIM) {
        return true;
    }
    let body = ("DefaultModemNumber", Value::from(number));
    if let Err(e) = call::<()>(core, MANAGER, MODEM_MANAGER, "ChangeSettings", &body).await {
        log::warn("Mms", format_args!("cannot choose the SIM for MMS: {e}"));
        return false;
    }
    // It takes that up as it starts: `watch` sees it come back with its service.
    let Ok(dbus) = zbus::fdo::DBusProxy::new(&core.bus).await else {
        return true;
    };
    let Ok(name) = zbus::names::BusName::try_from(BUS) else {
        return true;
    };
    if let Ok(pid) = dbus.get_connection_unix_process_id(name.clone()).await {
        let ended = blocking::unblock(move || {
            std::process::Command::new("kill")
                .arg(pid.to_string())
                .status()
        });
        if !ended.await.is_ok_and(|status| status.success()) {
            log::warn("Mms", "mmsd-tng goes on with its SIM until it starts next");
            return true;
        }
        for _ in 0..50 {
            if !matches!(dbus.name_has_owner(name.clone()).await, Ok(true)) {
                break;
            }
            async_io::Timer::after(Duration::from_millis(100)).await;
        }
    }
    let Ok(name) = zbus::names::WellKnownName::try_from(BUS) else {
        return true;
    };
    if let Err(e) = dbus.start_service_by_name(name, 0).await {
        log::warn("Mms", format_args!("mmsd-tng did not start again: {e}"));
    }
    true
}

/// The MMS settings for a SIM, from Marathon's additions, Android's carrier
/// list, which knows the carriers on another's network, or the carrier
/// database.
fn look_up(card: &Card, apn: &str) -> Option<Carrier> {
    let read = |path: &str| std::fs::read_to_string(path).unwrap_or_default();
    modem::carrier_of_apns(&read(&modem::marathon_apns()), card, apn)
        .or_else(|| modem::carrier_of_apns(&read(modem::APNS), card, apn))
        .or_else(|| modem::carrier_of(&read(modem::PROVIDERS), &card.operator, apn))
}

/// The MMS settings for the SIM in `slot`: the person's own, which are for
/// the one with mobile data, else its carrier's.
pub async fn carrier(core: &Core, slot: i32) -> Option<Carrier> {
    let system = io::system_bus().await.ok()?;
    let card = modem::card(&system, slot).await?;
    let apn = modem::apn(&system, slot).await.unwrap_or_default();
    let set = if Choice::load().data == slot {
        call::<Props>(core, MANAGER, MODEM_MANAGER, "ViewSettings", &())
            .await
            .ok()
            .and_then(|settings| set_now(&settings))
    } else {
        None
    };
    blocking::unblock(move || {
        let providers = std::fs::read_to_string(modem::PROVIDERS).unwrap_or_default();
        let made = std::fs::read_to_string(automatic_file()).unwrap_or_default();
        let database = modem::carriers_of(&providers, &card.operator);
        if is_own(set.as_ref(), &made, &database) {
            return set;
        }
        look_up(&card, &apn)
    })
    .await
}

/// Provisions anew when the SIM for mobile data or its APN is another than
/// the one `known`.
pub async fn follow_carrier(core: &Core, known: &mut Option<(Card, String)>) {
    let Ok(system) = io::system_bus().await else {
        return;
    };
    follow_sims(core, &system).await;
    if !available(core) {
        *known = None;
        return;
    }
    let Some(card) = modem::card(&system, Choice::load().data).await else {
        return;
    };
    let apn = modem::apn(&system, Choice::load().data)
        .await
        .unwrap_or_default();
    if known.as_ref() == Some(&(card.clone(), apn.clone())) {
        return;
    }
    *known = Some((card.clone(), apn.clone()));
    provision(core, card, apn).await;
}

/// Has mmsd-tng retry what it holds: sends and fetches waiting on a bearer.
pub async fn process_queue(core: &Core) {
    if let Err(e) = call::<()>(core, MANAGER, MODEM_MANAGER, "ProcessMessageQueue", &()).await {
        log::warn("Mms", format_args!("mmsd-tng did not retry its queue: {e}"));
    }
}

/// mmsd-tng has no bearer on the MMS APN: one of our own fixes that,
/// anything else is the person's to know about.
async fn bearer_error(core: &Core, reason: u32) {
    if bearer::fixable(reason) {
        let settings: Props = call(core, MANAGER, MODEM_MANAGER, "ViewSettings", &())
            .await
            .unwrap_or_default();
        if let Some(apn) = field::<String>(&settings, "MMS_APN") {
            if bearer::open(core, &apn).await {
                return;
            }
        }
    }
    SmsService::mms_bearer_error(&core.sms(), reason).await.ok();
}

async fn forget(core: &Core) {
    let gone = {
        let mut state = core.mms.lock().unwrap_or_else(|_| std::process::abort());
        state.path.take().is_some() && !available_in(&state)
    };
    if gone {
        SmsService::mms_available_changed(&core.sms(), false)
            .await
            .ok();
    }
}

/// A received MMS joins its sender's thread; its pictures are copied out of
/// mmsd-tng's store, its text parts joined.
async fn added(core: &Core, path: String, props: Props) {
    let status: String = field(&props, "Status").unwrap_or_default();
    if outcome(&status).is_some() {
        return status_changed(core, path, &status).await;
    }
    if status != "received" && status != "read" {
        return;
    }
    let parts: Vec<(String, String, String, u64, u64)> =
        field(&props, "Attachments").unwrap_or_default();
    let (text, attachments) = blocking::unblock(move || {
        let mut text = String::new();
        let mut attachments = Vec::new();
        for (id, content_type, file, offset, length) in parts {
            let mut data = Vec::new();
            let read = std::fs::File::open(&file).and_then(|mut f| {
                f.seek(SeekFrom::Start(offset))?;
                f.take(length).read_to_end(&mut data)
            });
            if read.is_err() || content_type.starts_with("application/smil") {
                continue;
            }
            if content_type.starts_with("text/plain") {
                if !text.is_empty() {
                    text.push('\n');
                }
                text.push_str(&String::from_utf8_lossy(&data));
            } else {
                attachments.push((content_type, id, data));
            }
        }
        (text, attachments)
    })
    .await;
    let sender: String = field(&props, "Sender").unwrap_or_default();
    let sim = Choice::load().data;
    // As Android has it, a message is of when it got here: carriers' own
    // times are often hours off. mmsd-tng tells of each once.
    core.receive(
        sender,
        text,
        crate::now_ms(),
        "received",
        path,
        attachments,
        sim,
    )
    .await;
}

async fn status_changed(core: &Core, path: String, status: &str) {
    let Some(status) = outcome(status) else {
        return;
    };
    let mms_path = path.clone();
    match core.store.with(move |s| s.sent_as(&mms_path)).await {
        Ok(Some(id)) => core.set_status(id, status).await,
        Ok(None) => {}
        Err(e) => log::warn(
            "Mms",
            format_args!("cannot find the message sent as {path}: {e}"),
        ),
    }
}

/// Follows mmsd-tng: its name, its service, its messages and its settings.
pub async fn watch(core: &Core) {
    let rule = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender(BUS)
        .build();
    let owner = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender("org.freedesktop.DBus")
        .member("NameOwnerChanged")
        .arg(0, BUS)
        .build();
    let (Ok(rule), Ok(owner)) = (rule, owner) else {
        return;
    };
    let (Ok(signals), Ok(owners)) = (
        MessageStream::for_match_rule(rule, &core.bus, None).await,
        MessageStream::for_match_rule(owner, &core.bus, None).await,
    ) else {
        return log::warn("Mms", "cannot follow mmsd-tng");
    };
    bearer::close_leftovers().await;
    if by_sim(core) {
        picture::settle(core).await;
    }
    discover(core).await;
    let mut events = std::pin::pin!(signals.or(owners));
    while let Some(Ok(message)) = events.next().await {
        let header = message.header();
        let (Some(interface), Some(member)) = (header.interface(), header.member()) else {
            continue;
        };
        let path = header.path().map_or_default(ToString::to_string);
        let body = message.body();
        match (interface.as_str(), member.as_str()) {
            ("org.freedesktop.DBus", "NameOwnerChanged") => {
                match body.deserialize::<(String, String, String)>() {
                    Ok((_, _, new)) if new.is_empty() => forget(core).await,
                    Ok(_) => discover(core).await,
                    Err(_) => {}
                }
            }
            ("org.ofono.mms.Manager", "ServiceAdded") => discover(core).await,
            ("org.ofono.mms.Manager", "ServiceRemoved") => forget(core).await,
            (SERVICE, "MessageAdded") => {
                bearer::used();
                if let Ok((path, props)) = body.deserialize::<(OwnedObjectPath, Props)>() {
                    added(core, path.to_string(), props).await;
                }
            }
            (SERVICE, "MessageSendError") => {
                if let Some(path) = body
                    .deserialize::<Props>()
                    .ok()
                    .and_then(|info| field::<String>(&info, "MessagePath"))
                {
                    status_changed(core, path, "sending_failed").await;
                }
            }
            ("org.ofono.mms.Message", "PropertyChanged") => {
                if let Ok((name, value)) = body.deserialize::<(String, OwnedValue)>() {
                    // mmsd-tng says "status" here, whatever its documentation has.
                    let named = name.eq_ignore_ascii_case("status");
                    if let (true, Ok(status)) = (named, String::try_from(value)) {
                        bearer::used();
                        status_changed(core, path, &status).await;
                    }
                }
            }
            (MODEM_MANAGER, "SettingsChanged") => {
                if let Ok((apn, mmsc, proxy)) = body.deserialize::<(String, String, String)>() {
                    let unset = mmsc == UNSET;
                    let settings = HashMap::from([
                        ("MMS_APN".to_owned(), OwnedValue::from(zbus::Str::from(apn))),
                        (
                            "CarrierMMSC".to_owned(),
                            OwnedValue::from(zbus::Str::from(mmsc)),
                        ),
                        (
                            "CarrierMMSProxy".to_owned(),
                            OwnedValue::from(zbus::Str::from(proxy)),
                        ),
                    ]);
                    SmsService::mms_settings_changed(&core.sms(), settings)
                        .await
                        .ok();
                    if unset {
                        follow_carrier(core, &mut None).await;
                    }
                }
            }
            (MODEM_MANAGER, "BearerHandlerError") => {
                if let Some(code) = bearer::error_code(&body) {
                    bearer_error(core, code).await;
                }
            }
            _ => {}
        }
    }
}

/// A picture over `budget` bytes re-encoded as a smaller JPEG.
fn shrink(path: &Path, budget: i64) -> Option<Vec<u8>> {
    let budget = usize::try_from(budget).ok().filter(|b| *b > 0)?;
    let mut decoder = ImageReader::open(path)
        .ok()?
        .with_guessed_format()
        .ok()?
        .into_decoder()
        .ok()?;
    let orientation = decoder.orientation().ok()?;
    let mut image = DynamicImage::from_decoder(decoder).ok()?;
    image.apply_orientation(orientation);
    let mut image = DynamicImage::ImageRgb8(image.to_rgb8());
    let mut quality = 85;
    while image.width() >= 160 {
        let mut jpeg = Vec::new();
        image
            .write_with_encoder(JpegEncoder::new_with_quality(&mut jpeg, quality))
            .ok()?;
        if jpeg.len() <= budget {
            return Some(jpeg);
        }
        #[allow(
            clippy::cast_precision_loss,
            clippy::cast_possible_truncation,
            clippy::cast_sign_loss,
            reason = "pixel sizes"
        )]
        let scale = |side: u32| {
            (f64::from(side) * (budget as f64 / jpeg.len() as f64).sqrt().min(0.9)).round() as u32
        };
        image = image.resize(
            scale(image.width()),
            scale(image.height()),
            FilterType::Triangle,
        );
        quality = (quality - 10).max(60);
    }
    None
}

/// Fits each attachment to the carrier's limit and queues the message with
/// mmsd-tng; its status follows in `MessageStatusChanged`.
#[allow(
    clippy::too_many_lines,
    reason = "MMS preparation and submission is one ordered transaction with shared failure handling"
)]
pub async fn send(
    core: &Core,
    id: i32,
    recipients: Vec<String>,
    text: String,
    attachments: Vec<i32>,
    slot: i32,
) {
    let to = recipients.join(",");
    let fail = |reason: &'static str| async move {
        core.set_status(id, "failed").await;
        core.send_failed(&to, reason).await;
    };
    let by_sim = by_sim(core);
    let service = service(core);
    if service.is_none() && !by_sim {
        return fail("mms-unavailable").await;
    }
    let limit = match core
        .mms
        .lock()
        .unwrap_or_else(|_| std::process::abort())
        .max_size
    {
        0 => DEFAULT_LIMIT,
        limit => limit,
    };
    let count = i64::try_from(attachments.len()).unwrap_or(1).max(1);
    let budget = if attachments.is_empty() {
        limit
    } else {
        (limit - i64::try_from(text.len()).unwrap_or(limit) - 2048) / count
    };
    let parts = core
        .store
        .with(move |s| {
            let mut parts = Vec::new();
            for attachment in attachments {
                let Some(a) = s.attachment(attachment)? else {
                    return Ok(None);
                };
                if a.size > budget {
                    let Some(jpeg) = a
                        .content_type
                        .starts_with("image/")
                        .then(|| shrink(&a.path, budget))
                        .flatten()
                    else {
                        return Ok(None);
                    };
                    if std::fs::write(&a.path, &jpeg).is_err() {
                        return Ok(None);
                    }
                    let Some(size) = i64::try_from(jpeg.len()).ok() else {
                        return Ok(None);
                    };
                    if !s.became_jpeg(attachment, &a.name, size)? {
                        return Ok(None);
                    }
                }
                let Some(a) = s.attachment(attachment)? else {
                    return Ok(None);
                };
                parts.push((
                    a.name,
                    a.content_type,
                    a.path.to_string_lossy().into_owned(),
                ));
            }
            Ok::<_, rusqlite::Error>(Some(parts))
        })
        .await;
    let Some(mut parts) = (match parts {
        Ok(parts) => parts,
        Err(e) => {
            log::warn(
                "Mms",
                format_args!("cannot prepare message {id}'s attachments: {e}"),
            );
            None
        }
    }) else {
        return fail("too-large").await;
    };
    if by_sim {
        let read = blocking::unblock(move || {
            let mut said = Vec::new();
            if !text.is_empty() {
                said.push(Part {
                    content_type: "text/plain".to_owned(),
                    name: "text.txt".to_owned(),
                    data: text.into_bytes(),
                });
            }
            for (name, content_type, path) in parts {
                said.push(Part {
                    content_type,
                    name,
                    data: std::fs::read(path)?,
                });
            }
            Ok::<_, std::io::Error>(said)
        });
        let Ok(parts) = read.await else {
            return fail("attachment").await;
        };
        return match picture::send(core, id, &recipients, parts, slot).await {
            Ok(()) => core.set_status(id, "sent").await,
            Err(reason) => fail(reason).await,
        };
    }
    let Some(service) = service else {
        return fail("mms-unavailable").await;
    };
    let body = (!text.is_empty())
        .then(|| std::env::temp_dir().join(format!("marathon/mms-out/text-{id}.txt")));
    if let Some(file) = &body {
        let written = file
            .parent()
            .map(std::fs::create_dir_all)
            .transpose()
            .and_then(|_| std::fs::write(file, &text));
        if written.is_err() {
            return fail("failed").await;
        }
        parts.insert(
            0,
            (
                "text.txt".to_owned(),
                "text/plain;charset=utf-8".to_owned(),
                file.to_string_lossy().into_owned(),
            ),
        );
    }
    let queued: zbus::Result<OwnedObjectPath> = call(
        core,
        service.as_str(),
        SERVICE,
        "SendMessage",
        &(recipients, Value::from(""), parts),
    )
    .await;
    body.as_deref().map(std::fs::remove_file);
    match queued {
        Ok(path) => {
            let path = path.to_string();
            core.store
                .with(move |s| s.set_mms_path(id, &path))
                .await
                .ok();
        }
        Err(e) => {
            core.set_status(id, "failed").await;
            log::warn(
                "Mms",
                format_args!("mmsd-tng did not take the message: {}", crate::reason(&e)),
            );
            core.send_failed("", "failed").await;
        }
    }
}

/// mmsd-tng's carrier settings merged with its service's properties.
pub async fn settings(core: &Core) -> Props {
    let service = service(core);
    if service.is_none() && !by_sim(core) {
        return Props::new();
    }
    let mut all: Props = call(core, MANAGER, MODEM_MANAGER, "ViewSettings", &())
        .await
        .unwrap_or_default();
    if let Some(service) = service {
        all.extend(
            call::<Props>(core, service.as_str(), SERVICE, "GetProperties", &())
                .await
                .unwrap_or_default(),
        );
    }
    all
}

/// Carrier keys go to `ChangeSettings`, then the queue is processed again;
/// service keys to `SetProperty`. Nothing changes when a key is unknown.
pub async fn change_settings(core: &Core, values: &Props) -> fdo::Result<()> {
    let service = service(core);
    if service.is_none() && !by_sim(core) {
        return Err(fdo::Error::NotSupported("MMS isn't available".into()));
    }
    if let Some(key) = values
        .keys()
        .find(|k| !CARRIER_KEYS.contains(&k.as_str()) && !SERVICE_KEYS.contains(&k.as_str()))
    {
        return Err(fdo::Error::InvalidArgs(format!("{key} can't be changed")));
    }
    let invalid = |e: zbus::Error| fdo::Error::InvalidArgs(crate::reason(&e));
    let mut carrier = false;
    for (key, value) in values {
        let value = Value::from(
            value
                .try_clone()
                .map_err(|e| fdo::Error::InvalidArgs(e.to_string()))?,
        );
        if CARRIER_KEYS.contains(&key.as_str()) {
            carrier = true;
            call::<()>(
                core,
                MANAGER,
                MODEM_MANAGER,
                "ChangeSettings",
                &(key, value),
            )
            .await
            .map_err(invalid)?;
        } else {
            let Some(service) = &service else {
                return Err(fdo::Error::NotSupported(format!("{key} is one SIM's")));
            };
            call::<()>(
                core,
                service.as_str(),
                SERVICE,
                "SetProperty",
                &(key, value),
            )
            .await
            .map_err(invalid)?;
        }
    }
    if carrier {
        call::<()>(core, MANAGER, MODEM_MANAGER, "ProcessMessageQueue", &())
            .await
            .map_err(invalid)?;
    }
    Ok(())
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn the_persons_own_mms_settings_are_told_from_ours() {
        let carrier = |apn: &str, proxy: &str| Carrier {
            apn: apn.to_owned(),
            mmsc: "http://mms/".to_owned(),
            proxy: proxy.to_owned(),
        };
        let settings = |mmsc: &str, proxy: &str| {
            let text = |s: &str| OwnedValue::from(zbus::Str::from(s.to_owned()));
            Props::from([
                ("CarrierMMSC".to_owned(), text(mmsc)),
                ("MMS_APN".to_owned(), text("a")),
                ("CarrierMMSProxy".to_owned(), text(proxy)),
            ])
        };
        assert_eq!(set_now(&settings(UNSET, "NULL")), None);
        assert_eq!(
            set_now(&settings("http://mms/", "NULL")),
            Some(carrier("a", ""))
        );
        let now = set_now(&settings("http://mms/", "10.0.0.1:80"));
        assert_eq!(now, Some(carrier("a", "10.0.0.1:80")));
        assert!(!is_own(None, "", &[]));
        assert!(is_own(now.as_ref(), "", &[carrier("b", "")]));
        assert!(!is_own(now.as_ref(), "", &[carrier("a", "10.0.0.1:80")]));
        assert!(!is_own(
            now.as_ref(),
            &line_of(&carrier("a", "10.0.0.1:80")),
            &[]
        ));
    }

    #[test]
    fn a_big_photo_is_scaled_down_to_fit() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("big.png");
        let noise = image::RgbImage::from_fn(1600, 1200, |x, y| {
            image::Rgb([
                ((x * 7) ^ (y * 13)).to_le_bytes()[0],
                (x * y).to_le_bytes()[0],
                (x + y).to_le_bytes()[0],
            ])
        });
        noise.save(&path).unwrap();
        let jpeg = shrink(&path, 100 * 1024).unwrap();
        assert!(jpeg.len() <= 100 * 1024);
        assert!(image::load_from_memory(&jpeg).unwrap().width() < 1600);
        assert!(shrink(&path, 10).is_none());
    }
}
