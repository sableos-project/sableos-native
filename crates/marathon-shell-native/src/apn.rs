//! The mobile data APN: the one in use, the one the person set, and the
//! carrier's from the device's APN database. With none set, data rides the
//! LTE attach bearer, whose APN the modem's bring-up takes from the same
//! database for the SIM (q25-modem-init).

use std::collections::HashMap;

use marathon_rt::sims::{slot, Card, Choice};
use zbus::fdo::{ObjectManagerProxy, PropertiesProxy};
use zbus::names::InterfaceName;
use zbus::{OwnedObjectPath, OwnedVariant as OwnedValue, Variant as Value};

use crate::network::{SavedConnectionProxy, Settings};

const MM: &str = "org.freedesktop.ModemManager1";
const APNS: &str = "/usr/share/mobile-broadband-provider-info/apns-conf.xml";
const PROVIDERS: &str = "/usr/share/mobile-broadband-provider-info/serviceproviders.xml";
/// Carriers the upstream database lacks, in the same format; read first.
const MARATHON_APNS: &str = "/usr/share/marathon/apns-conf.xml";
/// `ModemManager` access technologies with an EPS attach PDN: LTE and 5G NR.
const ATTACH_TECHNOLOGIES: u32 = (1 << 14) | (1 << 15);

/// In the profile's own data, on an APN that came from the database.
const AUTOMATIC: &str = "marathon.apn-automatic";

/// A carrier APN: (name, apn, user, password).
pub type Suggestion = (String, String, String, String);

/// The APN data rides now, the one set on the profile ("" for automatic),
/// and the carrier's internet APNs for the SIM.
pub async fn read(bus: &zbus::Connection) -> (String, String, Vec<Suggestion>) {
    let (live, card) = modem_apn(bus).await.unwrap_or_default();
    let custom = crate::modem::gsm_profile(bus)
        .await
        .filter(|(_, settings)| !is_automatic(settings))
        .and_then(|(_, settings)| {
            settings
                .get("gsm")?
                .get("apn")
                .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
        })
        .unwrap_or_default();
    let suggestions = [MARATHON_APNS, APNS]
        .iter()
        .filter_map(|path| std::fs::read_to_string(path).ok())
        .flat_map(|xml| carrier_apns(&xml, &card))
        .map(|(_, apn)| apn)
        .collect();
    (live, custom, suggestions)
}

/// With no APN set, data rides the LTE attach PDN; on 2G or 3G there is none
/// and the bearer needs an APN of its own. Saves the carrier's first internet
/// APN on the profile then, as if picked in Settings; whether it did.
pub async fn fill_without_attach(bus: &zbus::Connection) -> bool {
    if access_technologies(bus)
        .await
        .is_none_or(|t| t & ATTACH_TECHNOLOGIES != 0)
    {
        return false;
    }
    let (_, custom, suggestions) = read(bus).await;
    let Some((_, apn, user, password)) = suggestions.into_iter().next() else {
        return false;
    };
    if !custom.is_empty() {
        return false;
    }
    match set(bus, &apn, &user, &password).await {
        Ok(_) => true,
        Err(e) => {
            crate::log::warn("modem", format_args!("carrier APN: {e}"));
            false
        }
    }
}

async fn access_technologies(bus: &zbus::Connection) -> Option<u32> {
    let objects = ObjectManagerProxy::builder(bus)
        .destination(MM)
        .path("/org/freedesktop/ModemManager1")
        .build()
        .await
        .ok()?
        .get_managed_objects()
        .await
        .ok()?;
    let data = Choice::load().data;
    objects
        .values()
        .filter_map(|interfaces| {
            let modem = interfaces
                .iter()
                .find(|(k, _)| k.as_str() == "org.freedesktop.ModemManager1.Modem")?
                .1;
            let device = <&str>::try_from(modem.get("Device")?).ok()?;
            let technologies = u32::try_from(modem.get("AccessTechnologies")?).ok()?;
            Some((slot(device) != data, technologies))
        })
        .min_by_key(|(other, _)| *other)
        .map(|(_, technologies)| technologies)
}

/// Whether the profile's APN is one that `choose` took from the database.
fn is_automatic(settings: &crate::modem::SavedSettings) -> bool {
    user_data(settings).contains_key(AUTOMATIC)
}

fn user_data(settings: &crate::modem::SavedSettings) -> HashMap<String, String> {
    settings
        .get("user")
        .and_then(|u| u.get("data"))
        .and_then(|v| HashMap::<String, String>::try_from(v.try_clone().ok()?).ok())
        .unwrap_or_default()
}

/// A carrier on another's network, such as Google Fi, needs its own APN, which
/// the modem doesn't know: gives the profile the database's for the SIM that
/// mobile data goes by. One that the person set stays. Whether it changed.
pub async fn choose(bus: &zbus::Connection) -> zbus::Result<bool> {
    let Some((path, mut settings)) = crate::modem::gsm_profile(bus).await else {
        return Ok(false);
    };
    let now = settings
        .get("gsm")
        .and_then(|g| g.get("apn"))
        .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
        .unwrap_or_default();
    let ours = is_automatic(&settings);
    if !now.is_empty() && !ours {
        return Ok(false);
    }
    let (_, card) = modem_apn(bus).await?;
    if card.operator.is_empty() {
        return Ok(false);
    }
    let own = std::fs::read_to_string(APNS)
        .ok()
        .and_then(|xml| carrier_apns(&xml, &card).into_iter().find(|(own, _)| *own))
        .map(|(_, apn)| apn);
    if own.as_ref().map_or("", |(_, apn, ..)| apn) == now {
        return Ok(false);
    }
    let on = own.is_some();
    let (_, apn, user, password) = own.unwrap_or_default();
    put(&mut settings, &apn, &user, &password, on);
    crate::modem::save_profile(bus, &path, &settings).await?;
    crate::log::warn("modem", format_args!("mobile data's APN: {apn:?}"));
    Ok(true)
}

fn put(
    settings: &mut crate::modem::SavedSettings,
    apn: &str,
    user: &str,
    password: &str,
    automatic: bool,
) {
    let gsm = settings.entry("gsm".to_owned()).or_default();
    for (key, value) in [("apn", apn), ("username", user), ("password", password)] {
        if value.is_empty() {
            gsm.remove(key);
        } else {
            gsm.insert(
                key.to_owned(),
                OwnedValue::from(zbus::Str::from(value.to_owned())),
            );
        }
    }
    let mut data = user_data(settings);
    data.remove(AUTOMATIC);
    if automatic {
        data.insert(AUTOMATIC.to_owned(), "1".to_owned());
    }
    if data.is_empty() {
        settings.remove("user");
    } else if let Ok(data) = OwnedValue::try_from(Value::from(data)) {
        settings
            .entry("user".to_owned())
            .or_default()
            .insert("data".to_owned(), data);
    }
}

/// Sets the profile's APN and credentials, "" for automatic; whether mobile
/// data is on, to be brought up again on it.
pub async fn set(
    bus: &zbus::Connection,
    apn: &str,
    user: &str,
    password: &str,
) -> zbus::Result<bool> {
    let Some((path, mut settings)) = crate::modem::gsm_profile(bus).await else {
        return Err(zbus::Error::Failure("no mobile data profile".to_owned()));
    };
    put(&mut settings, apn, user, password, false);
    let on = settings
        .get("connection")
        .and_then(|c| c.get("autoconnect"))
        .and_then(|v| bool::try_from(v).ok())
        .unwrap_or(true);
    let update: Settings<'_> = settings
        .iter()
        .map(|(group, props)| {
            let props = props
                .iter()
                .filter_map(|(k, v)| Some((k.as_str(), Value::try_from(v).ok()?)))
                .collect();
            (group.as_str(), props)
        })
        .collect();
    SavedConnectionProxy::builder(bus)
        .path(path)
        .build()
        .await?
        .update(update)
        .await?;
    Ok(on)
}

/// The connected bearer's APN, else the LTE attach bearer's; and the SIM's
/// carrier. With two SIMs, those of the one for mobile data.
async fn modem_apn(bus: &zbus::Connection) -> zbus::Result<(String, Card)> {
    let objects = ObjectManagerProxy::builder(bus)
        .destination(MM)
        .path("/org/freedesktop/ModemManager1")
        .build()
        .await?
        .get_managed_objects()
        .await?;
    let data = marathon_rt::sims::Choice::load().data;
    let modem = objects
        .iter()
        .filter_map(|(path, interfaces)| {
            let (_, properties) = interfaces
                .iter()
                .find(|(k, _)| k.as_str() == "org.freedesktop.ModemManager1.Modem")?;
            let sim = properties
                .get("Sim")
                .and_then(|v| OwnedObjectPath::try_from(v.try_clone().ok()?).ok());
            let device = properties
                .get("Device")
                .and_then(|v| <&str>::try_from(v).ok())
                .unwrap_or_default();
            let slot = marathon_rt::sims::slot(device);
            let empty = sim.is_none_or(|sim| sim.as_str() == "/");
            Some(((empty, slot != data, slot), path, interfaces))
        })
        .min_by_key(|(rank, path, _)| (*rank, path.to_string()));
    let Some((_, _, interfaces)) = modem else {
        return Ok(Default::default());
    };
    let get = |interface: &str, key: &str| -> Option<OwnedValue> {
        interfaces
            .iter()
            .find(|(k, _)| k.as_str() == interface)?
            .1
            .get(key)?
            .try_clone()
            .ok()
    };
    let apn_of = |settings: HashMap<String, OwnedValue>| {
        settings
            .get("apn")
            .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
            .filter(|a| !a.is_empty())
    };
    // The connected bearer's APN; with none of its own (data on the attach
    // PDN), the attach bearer's as the network granted it, then as it was
    // asked for. Nothing connected uses no APN.
    let (mut connected, mut own) = (false, None);
    let bearers = get("org.freedesktop.ModemManager1.Modem", "Bearers")
        .and_then(|v| Vec::<OwnedObjectPath>::try_from(v).ok())
        .unwrap_or_default();
    for bearer in bearers {
        if let Some((true, apn)) = bearer_apn(bus, bearer).await {
            (connected, own) = (true, apn);
            break;
        }
    }
    let mut attach = None;
    if connected && own.is_none() {
        if let Some(initial) = get(
            "org.freedesktop.ModemManager1.Modem.Modem3gpp",
            "InitialEpsBearer",
        )
        .and_then(|v| OwnedObjectPath::try_from(v).ok())
        .filter(|p| p.as_str() != "/")
        {
            attach = bearer_apn(bus, initial).await.and_then(|(_, apn)| apn);
        }
        attach = attach.or_else(|| {
            get(
                "org.freedesktop.ModemManager1.Modem.Modem3gpp",
                "InitialEpsBearerSettings",
            )
            .and_then(|v| HashMap::<String, OwnedValue>::try_from(v).ok())
            .and_then(apn_of)
        });
    }
    let live = in_use(connected, own, attach);
    let sim = get("org.freedesktop.ModemManager1.Modem", "Sim")
        .and_then(|v| OwnedObjectPath::try_from(v).ok())
        .filter(|p| p.as_str() != "/");
    let card = match sim {
        Some(sim) => card(bus, sim).await?,
        None => Card::default(),
    };
    Ok((live, card))
}

async fn card(bus: &zbus::Connection, sim: OwnedObjectPath) -> zbus::Result<Card> {
    let properties = PropertiesProxy::builder(bus)
        .destination(MM)
        .path(sim)
        .build()
        .await?
        .get_all(InterfaceName::from_static_str_unchecked(
            "org.freedesktop.ModemManager1.Sim",
        ))
        .await
        .unwrap_or_default();
    Ok(Card::read(&properties))
}

/// The APN data uses: the connected bearer's, else the attach PDN's it rides
/// on, without the operator part; "" with no bearer connected.
fn in_use(connected: bool, own: Option<String>, attach: Option<String>) -> String {
    own.or(attach)
        .filter(|_| connected)
        .map_or_default(|apn| network_name(&apn).to_owned())
}

/// A bearer's connected state and APN.
async fn bearer_apn(
    bus: &zbus::Connection,
    path: OwnedObjectPath,
) -> Option<(bool, Option<String>)> {
    let props = PropertiesProxy::builder(bus)
        .destination(MM)
        .path(path)
        .build()
        .await
        .ok()?;
    let interface =
        InterfaceName::from_static_str_unchecked("org.freedesktop.ModemManager1.Bearer");
    let connected = props
        .get(interface.clone(), "Connected")
        .await
        .ok()
        .and_then(|v| bool::try_from(v).ok())
        .unwrap_or(false);
    let apn = props
        .get(interface, "Properties")
        .await
        .ok()
        .and_then(|v| HashMap::<String, OwnedValue>::try_from(v).ok())
        .and_then(|settings| {
            settings
                .get("apn")
                .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
        })
        .filter(|a| !a.is_empty());
    Some((connected, apn))
}

/// An APN without the operator part the network appends (TS 23.003:
/// "<apn>.mnc<MNC>.mcc<MCC>.gprs").
fn network_name(apn: &str) -> &str {
    let lower = apn.to_ascii_lowercase();
    match lower.find(".mnc") {
        Some(at) if lower.strip_suffix(".gprs").is_some() && lower[at..].contains(".mcc") => {
            &apn[..at]
        }
        _ => apn,
    }
}

/// What people call the network of this number (its MCC and MNC), which some
/// modems give in place of a name. The database is read once.
pub fn carrier_name(number: &str) -> Option<String> {
    static NAMES: std::sync::OnceLock<HashMap<String, String>> = std::sync::OnceLock::new();
    NAMES
        .get_or_init(|| carrier_names(&std::fs::read_to_string(PROVIDERS).unwrap_or_default()))
        .get(number)
        .cloned()
}

/// Each network's number and name in serviceproviders.xml. Of the carriers on
/// one network, the primary one names it, else the first.
fn carrier_names(xml: &str) -> HashMap<String, String> {
    use quick_xml::events::Event;
    let mut names = HashMap::new();
    let mut reader = quick_xml::Reader::from_str(xml);
    let (mut name, mut primary, mut in_name) = (String::new(), false, false);
    loop {
        match reader.read_event() {
            Ok(Event::Start(e) | Event::Empty(e)) => {
                let attr = |name: &str| {
                    e.try_get_attribute(name)
                        .ok()
                        .flatten()
                        .and_then(|a| {
                            a.normalized_value(quick_xml::XmlVersion::default())
                                .ok()
                                .map(std::borrow::Cow::into_owned)
                        })
                        .unwrap_or_default()
                };
                match AsRef::<str>::as_ref(&e.name()) {
                    "provider" => {
                        name.clear();
                        primary = attr("primary") == "true";
                    }
                    // The first; the others are translations, or an APN's.
                    "name" => in_name = name.is_empty(),
                    "network-id" if !name.is_empty() => {
                        let number = attr("mcc") + &attr("mnc");
                        if primary || !names.contains_key(&number) {
                            names.insert(number, name.clone());
                        }
                    }
                    _ => {}
                }
            }
            Ok(Event::Text(t)) if in_name => name.push_str(t.as_ref()),
            // "AT&amp;T" comes in three parts.
            Ok(Event::GeneralRef(r)) if in_name => {
                if AsRef::<str>::as_ref(&r) == "amp" {
                    name.push('&');
                }
            }
            Ok(Event::End(_)) => in_name = false,
            Ok(Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    names
}

/// The internet ("default") APNs for a SIM in an AOSP apns-conf.xml, in its
/// order. Those of this very carrier on another's network come first, with true.
fn carrier_apns(xml: &str, card: &Card) -> Vec<(bool, Suggestion)> {
    let operator = &card.operator;
    let mut found = Vec::new();
    if operator.len() < 5 {
        return found;
    }
    let (mcc, mnc) = operator.split_at(3);
    let mut reader = quick_xml::Reader::from_str(xml);
    loop {
        match reader.read_event() {
            Ok(quick_xml::events::Event::Start(e) | quick_xml::events::Event::Empty(e))
                if AsRef::<str>::as_ref(&e.name()) == "apn" =>
            {
                let attr = |name: &str| {
                    e.try_get_attribute(name)
                        .ok()
                        .flatten()
                        .and_then(|a| {
                            a.normalized_value(quick_xml::XmlVersion::default())
                                .ok()
                                .map(std::borrow::Cow::into_owned)
                        })
                        .unwrap_or_default()
                };
                let internet = attr("type")
                    .split(',')
                    .any(|t| matches!(t.trim(), "default" | "*"))
                    || attr("type").is_empty();
                if attr("mcc") == mcc && attr("mnc") == mnc && internet {
                    let own = card.is_for(&attr("mvno_type"), &attr("mvno_match_data"));
                    let apn = (attr("carrier"), attr("apn"), attr("user"), attr("password"));
                    found.push((own, apn));
                }
            }
            Ok(quick_xml::events::Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    found.sort_by_key(|(own, _)| !own);
    found
}

#[cfg(test)]
mod tests {
    use super::{carrier_apns, carrier_names, in_use, is_automatic, network_name, put, Card};

    #[test]
    fn drops_the_operator_part() {
        assert_eq!(
            network_name("wap.mymeteor.ie.mnc003.mcc272.gprs"),
            "wap.mymeteor.ie"
        );
        assert_eq!(network_name("internet"), "internet");
    }

    #[test]
    fn only_a_connected_bearer_has_an_apn_in_use() {
        let attach = || Some("wap.mymeteor.ie.mnc003.mcc272.gprs".to_owned());
        assert_eq!(in_use(false, None, attach()), "");
        assert_eq!(in_use(true, None, attach()), "wap.mymeteor.ie");
        assert_eq!(
            in_use(true, Some("data.mymeteor.ie".to_owned()), attach()),
            "data.mymeteor.ie"
        );
    }

    fn on(operator: &str) -> Card {
        Card {
            operator: operator.to_owned(),
            ..Card::default()
        }
    }

    #[test]
    fn a_networks_number_has_a_name() {
        let names = carrier_names(
            r#"<?xml version="1.0"?>
<serviceproviders format="2.0"><country code="us">
<provider primary="false"><name>Mint</name><gsm><network-id mcc="310" mnc="260"/></gsm></provider>
<provider primary="true"><name>T-Mobile</name><name xml:lang="de">Anders</name>
  <gsm><network-id mcc="310" mnc="260"/><apn value="a"><name>Internet</name></apn></gsm></provider>
<provider><name>AT&amp;T</name><gsm><network-id mcc="310" mnc="410"/><network-id mcc="310" mnc="280"/></gsm></provider>
<provider><name>AweSIM</name><gsm><network-id mcc="310" mnc="410"/></gsm></provider>
</country></serviceproviders>"#,
        );
        assert_eq!(names["310260"], "T-Mobile");
        assert_eq!(names["310410"], "AT&T");
        assert_eq!(names["310280"], "AT&T");
        assert_eq!(names.len(), 3);
        assert!(carrier_names("").is_empty());
    }

    #[test]
    fn marathons_additions_name_tesco_mobile_ireland() {
        let xml = include_str!("../../../packaging/packages/marathon-base-config/apns-conf.xml");
        let found = carrier_apns(xml, &on("27211"));
        assert_eq!(found.len(), 1);
        assert_eq!(found[0].1 .1, "tescomobile.liffeytelecom.com");
    }

    #[test]
    fn marathons_additions_put_eirs_phone_apn_first() {
        let xml = include_str!("../../../packaging/packages/marathon-base-config/apns-conf.xml");
        assert_eq!(
            carrier_apns(xml, &on("27203"))[0].1 .1,
            "data.myeirmobile.ie"
        );
    }

    #[test]
    fn picks_the_carriers_internet_apns() {
        let xml = r#"<apns>
  <apn carrier="Broadband To Go" mcc="272" mnc="03" apn="broadband.eircommbb.ie" type="default,supl"/>
  <apn carrier="MMS" mcc="272" mnc="03" apn="mms.mymeteor.ie" user="my" password="wap" type="mms"/>
  <apn carrier="Meteor Data" mcc="272" mnc="03" apn="data.mymeteor.ie" user="my" password="meteor" type="default,supl"/>
  <apn carrier="Three" mcc="272" mnc="05" apn="3ireland.ie" type="default"/>
</apns>"#;
        let card = |operator: &str| Card {
            operator: operator.to_owned(),
            ..Card::default()
        };
        let found = carrier_apns(xml, &card("27203"));
        assert_eq!(
            found.iter().map(|(_, s)| s.1.as_str()).collect::<Vec<_>>(),
            ["broadband.eircommbb.ie", "data.mymeteor.ie"]
        );
        assert_eq!(found[1].1 .2, "my");
        assert!(found.iter().all(|(own, _)| !own));
        assert_eq!(carrier_apns(xml, &card("")), Vec::new());
    }

    #[test]
    fn a_carrier_on_anothers_network_has_its_own() {
        let xml = r#"<apns>
  <apn carrier="T-Mobile US" mcc="310" mnc="260" apn="fast.t-mobile.com" type="default"/>
  <apn carrier="Named" mcc="310" mnc="260" apn="named" type="default" mvno_type="spn" mvno_match_data="Named"/>
  <apn carrier="Numbered" mcc="310" mnc="260" apn="numbered" type="default" mvno_type="imsi" mvno_match_data="310260x9"/>
  <apn carrier="Google Fi" mcc="310" mnc="260" apn="h2g2" type="default" mvno_type="gid" mvno_match_data="4276"/>
</apns>"#;
        let first = |imsi: &str, group: &str, name: &str| {
            let card = Card {
                operator: "310260".to_owned(),
                imsi: imsi.to_owned(),
                group: group.to_owned(),
                name: name.to_owned(),
            };
            let (own, apn) = carrier_apns(xml, &card).swap_remove(0);
            (own, apn.1)
        };
        assert_eq!(first("3102600", "4276ffff", ""), (true, "h2g2".to_owned()));
        assert_eq!(first("3102600", "", "NAMED"), (true, "named".to_owned()));
        assert_eq!(first("31026059123", "", ""), (true, "numbered".to_owned()));
        assert_eq!(
            first("3102600", "ffff", "T-Mobile"),
            (false, "fast.t-mobile.com".to_owned())
        );
    }

    #[test]
    fn the_persons_own_apn_is_not_automatic() {
        let mut settings = crate::modem::SavedSettings::default();
        put(&mut settings, "h2g2", "", "", true);
        assert!(is_automatic(&settings));
        put(&mut settings, "mine", "me", "", false);
        assert!(!is_automatic(&settings));
        assert_eq!(settings["gsm"].len(), 2);
        assert!(!settings.contains_key("user"));
    }
}
