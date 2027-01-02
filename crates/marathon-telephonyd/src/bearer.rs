//! MMS on its own access point (docs/MMS.md). mmsd-tng only sends and
//! fetches over a connected bearer on the MMS APN; where that APN isn't the
//! internet one, or mobile data is off, there is none and mmsd-tng says so
//! with `BearerHandlerError`. Root's `marathon-mms-bearer@<apn>.service`
//! then connects one through `ModemManager` and addresses its interface;
//! telephonyd starts it, asks mmsd-tng to retry, and stops it once MMS has
//! been quiet for a while.

use std::collections::HashMap;
use std::process::{Command, ExitCode};
use std::sync::atomic::{AtomicBool, AtomicI64, Ordering};
use std::time::Duration;

use marathon_rt::{
    io, log,
    sims::{self, Choice},
};
use zbus::wire::Endian;
use zbus::Connection;
use zbus::{ObjectPath, OwnedObjectPath, OwnedVariant as OwnedValue, Variant as Value};

use crate::mmsc::Link;
use crate::{mms, modem, now_ms};

const MM: &str = "org.freedesktop.ModemManager1";
const MM_PATH: &str = "/org/freedesktop/ModemManager1";
const MODEM: &str = "org.freedesktop.ModemManager1.Modem";
const BEARER: &str = "org.freedesktop.ModemManager1.Bearer";
const SYSTEMD: &str = "org.freedesktop.systemd1";
const SYSTEMD_PATH: &str = "/org/freedesktop/systemd1";
const MANAGER: &str = "org.freedesktop.systemd1.Manager";
const UNIT: &str = "org.freedesktop.systemd1.Unit";
const STATE_DIR: &str = "/run/marathon-mms-bearer";
/// `MMBearerIpFamily`, as tried: what mobile data asks for, which every
/// network gives, then IPv4 alone. Centres are reached over IPv4.
const FAMILIES: [u32; 2] = [1 << 2, 1];
const STATIC: u32 = 2;
/// `MMBearerApnType` MMS.
const FOR_MMS: u32 = 1 << 3;
/// mmsd-tng found no bearer at all.
const NO_BEARERS: u32 = 1;
/// mmsd-tng found bearers, none on the MMS APN, and could add another.
const ANOTHER_BEARER: u32 = 4;
/// How long MMS stays quiet before the bearer goes.
const IDLE: Duration = Duration::from_secs(90);

static OPEN: AtomicBool = AtomicBool::new(false);
static LAST_USE: AtomicI64 = AtomicI64::new(0);

type Props = HashMap<String, OwnedValue>;

/// The code in mmsd-tng's `BearerHandlerError`, which it sends as a
/// handle (`h`) without a descriptor, so only the raw body holds it.
pub fn error_code(body: &zbus::message::Body) -> Option<u32> {
    if !matches!(body.signature().to_string().as_str(), "h" | "u" | "i") {
        return None;
    }
    let data = body.data();
    let bytes: [u8; 4] = data.get(..4)?.try_into().ok()?;
    Some(match data.context().endian() {
        Endian::Little => u32::from_le_bytes(bytes),
        Endian::Big => u32::from_be_bytes(bytes),
    })
}

/// Whether an MMS bearer of our own can fix mmsd-tng's `code`.
pub const fn fixable(code: u32) -> bool {
    matches!(code, NO_BEARERS | ANOTHER_BEARER)
}

/// An APN as `ModemManager` and carriers write them.
fn valid_apn(apn: &str) -> bool {
    !apn.is_empty()
        && apn.len() <= 100
        && apn
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
}

/// What the unit is told: the APN, after "2@" if it is the second SIM's.
fn instance(slot: i32, apn: &str) -> String {
    if slot == 2 {
        format!("2@{apn}")
    } else {
        apn.to_owned()
    }
}

/// The SIM slot and the APN of an `instance`.
fn slot_and_apn(instance: &str) -> Option<(i32, &str)> {
    let (slot, apn) = instance
        .strip_prefix("2@")
        .map_or((1, instance), |apn| (2, apn));
    valid_apn(apn).then_some((slot, apn))
}

/// The unit for `apn` with the SIM in `slot`, its instance escaped as
/// `systemd-escape` does.
fn unit_for(slot: i32, apn: &str) -> Option<String> {
    let apn = instance(slot, apn);
    slot_and_apn(&apn)?;
    let mut name = String::from("marathon-mms-bearer@");
    for (i, b) in apn.bytes().enumerate() {
        if b.is_ascii_alphanumeric() || b == b'_' || (b == b'.' && i > 0) {
            name.push(char::from(b));
        } else {
            name.push_str("\\x");
            for nibble in [b >> 4, b & 0xf] {
                name.extend(char::from_digit(u32::from(nibble), 16));
            }
        }
    }
    name.push_str(".service");
    Some(name)
}

/// Notes MMS traffic, which keeps an open bearer up.
pub fn used() {
    LAST_USE.store(now_ms(), Ordering::Relaxed);
}

async fn unit_state(system: &Connection, unit: &str) -> Option<String> {
    let path: OwnedObjectPath = system
        .call_method(
            Some(SYSTEMD),
            SYSTEMD_PATH,
            Some(MANAGER),
            "GetUnit",
            &(unit,),
        )
        .await
        .ok()?
        .body()
        .deserialize()
        .ok()?;
    let value: OwnedValue = system
        .call_method(
            Some(SYSTEMD),
            path.as_str(),
            Some("org.freedesktop.DBus.Properties"),
            "Get",
            &(UNIT, "ActiveState"),
        )
        .await
        .ok()?
        .body()
        .deserialize()
        .ok()?;
    String::try_from(value).ok()
}

async fn unit_call(system: &Connection, method: &str, unit: &str) -> zbus::Result<()> {
    system
        .call_method(
            Some(SYSTEMD),
            SYSTEMD_PATH,
            Some(MANAGER),
            method,
            &(unit, "replace"),
        )
        .await
        .map(drop)
}

/// Stops bearers an earlier run of telephonyd left up.
pub async fn close_leftovers() {
    type Units = Vec<(
        String,
        String,
        String,
        String,
        String,
        String,
        OwnedObjectPath,
        u32,
        String,
        OwnedObjectPath,
    )>;
    let Ok(system) = io::system_bus().await else {
        return;
    };
    let units: Units = match system
        .call_method(
            Some(SYSTEMD),
            SYSTEMD_PATH,
            Some(MANAGER),
            "ListUnitsByPatterns",
            &(
                &["active", "activating"][..],
                &["marathon-mms-bearer@*.service"][..],
            ),
        )
        .await
        .and_then(|r| r.body().deserialize())
    {
        Ok(units) => units,
        Err(e) => return log::warn("Mms", format_args!("cannot list MMS bearers: {e}")),
    };
    for (unit, ..) in units {
        if let Err(e) = unit_call(&system, "StopUnit", &unit).await {
            log::warn("Mms", format_args!("cannot stop {unit}: {e}"));
        }
    }
}

/// Starts `unit` and waits until its bearer is up.
async fn start(system: &Connection, unit: &str) -> Result<(), String> {
    unit_call(system, "StartUnit", unit)
        .await
        .map_err(|e| format!("cannot start {unit}: {e}"))?;
    let mut state = None;
    for _ in 0..180 {
        state = unit_state(system, unit).await;
        if matches!(state.as_deref(), Some("active" | "failed")) {
            break;
        }
        async_io::Timer::after(Duration::from_millis(500)).await;
    }
    if state.as_deref() == Some("active") {
        return Ok(());
    }
    unit_call(system, "StopUnit", unit).await.ok();
    Err(format!("{unit} did not come up"))
}

/// One SIM's connection for messages at a time.
static HELD: async_lock::Mutex<()> = async_lock::Mutex::new(());

/// A SIM's connection for messages, up until it is released.
pub struct Held {
    link: Link,
    /// None on the SIM's mobile data.
    unit: Option<String>,
    system: Connection,
    _only: async_lock::MutexGuard<'static, ()>,
}

impl Held {
    pub const fn link(&self) -> &Link {
        &self.link
    }

    pub async fn release(self) {
        if let Some(unit) = &self.unit {
            unit_call(&self.system, "StopUnit", unit).await.ok();
        }
    }
}

/// The connection of the SIM in `slot` on `apn`, the one there is or one of
/// our own. Where the network refuses that, the SIM's mobile data: lists have
/// access points that a carrier on another's network has long left, and with
/// most the centre is reached from its only one.
pub async fn hold(slot: i32, apn: &str) -> Result<Held, String> {
    let only = HELD.lock().await;
    let unit = unit_for(slot, apn).ok_or_else(|| format!("no bearer for MMS APN {apn:?}"))?;
    let system = io::system_bus().await.map_err(|e| e.to_string())?;
    let (link, unit) = match own(&system, &unit, slot, apn).await {
        Ok(link) => (link, Some(unit)),
        Err(e) => match modem::link(&system, slot, None).await {
            Some(link) => {
                log::warn("Mms", format_args!("{e}: trying mobile data"));
                (link, None)
            }
            None => return Err(e),
        },
    };
    Ok(Held {
        link,
        unit,
        system,
        _only: only,
    })
}

async fn own(system: &Connection, unit: &str, slot: i32, apn: &str) -> Result<Link, String> {
    start(system, unit).await?;
    if let Some(link) = modem::link(system, slot, Some(apn)).await {
        return Ok(link);
    }
    unit_call(system, "StopUnit", unit).await.ok();
    Err(format!("{unit} has no connection"))
}

/// Brings the MMS bearer up for mmsd-tng, then has it retry its queue.
pub async fn open(core: &crate::Core, apn: &str) -> bool {
    used();
    if OPEN.swap(true, Ordering::AcqRel) {
        return true;
    }
    let Some(unit) = unit_for(Choice::load().data, apn) else {
        OPEN.store(false, Ordering::Release);
        log::warn("Mms", format_args!("no bearer for MMS APN {apn:?}"));
        return false;
    };
    let Ok(system) = io::system_bus().await else {
        OPEN.store(false, Ordering::Release);
        return false;
    };
    if let Err(e) = start(&system, &unit).await {
        OPEN.store(false, Ordering::Release);
        log::warn("Mms", e);
        return false;
    }
    mms::process_queue(core).await;
    io::spawn(async move {
        loop {
            async_io::Timer::after(IDLE / 3).await;
            let quiet = now_ms() - LAST_USE.load(Ordering::Relaxed);
            if u128::try_from(quiet).unwrap_or_default() >= IDLE.as_millis() {
                break;
            }
        }
        unit_call(&system, "StopUnit", &unit).await.ok();
        OPEN.store(false, Ordering::Release);
    });
    true
}

// Root's side: `marathon-telephonyd mms-bearer up|down <apn>`.

async fn get<T: TryFrom<OwnedValue>>(
    bus: &Connection,
    path: &str,
    iface: &str,
    name: &str,
) -> Option<T> {
    let value: OwnedValue = bus
        .call_method(
            Some(MM),
            path,
            Some("org.freedesktop.DBus.Properties"),
            "Get",
            &(iface, name),
        )
        .await
        .ok()?
        .body()
        .deserialize()
        .ok()?;
    T::try_from(value).ok()
}

fn field<T: TryFrom<OwnedValue>>(props: &Props, key: &str) -> Option<T> {
    props
        .get(key)
        .and_then(|v| v.try_clone().ok())
        .and_then(|v| T::try_from(v).ok())
}

type Objects = HashMap<OwnedObjectPath, HashMap<String, Props>>;

async fn objects(bus: &Connection) -> Option<Objects> {
    bus.call_method(
        Some(MM),
        MM_PATH,
        Some("org.freedesktop.DBus.ObjectManager"),
        "GetManagedObjects",
        &(),
    )
    .await
    .ok()?
    .body()
    .deserialize()
    .ok()
}

async fn two_sims(bus: &Connection) -> bool {
    let with_sim = |props: &Props| {
        field::<OwnedObjectPath>(props, "Sim").is_some_and(|sim| sim.as_str() != "/")
    };
    objects(bus).await.is_some_and(|objects| {
        let modems = objects.values().filter_map(|ifaces| ifaces.get(MODEM));
        modems.filter(|modem| with_sim(modem)).count() > 1
    })
}

/// The modem of the SIM in `slot`, else the only one there is.
async fn modem_of(bus: &Connection, slot: i32) -> Option<OwnedObjectPath> {
    objects(bus)
        .await?
        .into_iter()
        .filter_map(|(path, ifaces)| {
            let device: String = field(ifaces.get(MODEM)?, "Device").unwrap_or_default();
            Some((sims::slot(&device) != slot, path))
        })
        .min_by_key(|(other, path)| (*other, path.to_string()))
        .map(|(_, path)| path)
}

/// A connected bearer already on `apn`.
async fn connected_on(bus: &Connection, modem: &str, apn: &str) -> bool {
    let bearers: Vec<OwnedObjectPath> = get(bus, modem, MODEM, "Bearers").await.unwrap_or_default();
    for bearer in bearers {
        let props: Props = get(bus, bearer.as_str(), BEARER, "Properties")
            .await
            .unwrap_or_default();
        let on = field::<String>(&props, "apn").is_some_and(|a| a.eq_ignore_ascii_case(apn));
        if on && get::<bool>(bus, bearer.as_str(), BEARER, "Connected").await == Some(true) {
            return true;
        }
    }
    false
}

fn ip(args: &[&str]) -> Result<(), String> {
    let status = Command::new("ip")
        .args(args)
        .status()
        .map_err(|e| e.to_string())?;
    if status.success() {
        Ok(())
    } else {
        Err(format!("ip {} failed", args.join(" ")))
    }
}

/// A network interface name the kernel accepts.
fn valid_interface(name: &str) -> bool {
    !name.is_empty()
        && name.len() < 16
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-' | b'.'))
        && !matches!(name, "." | "..")
}

/// Turns IPv6 of a valid interface off, or on again for who has it next.
fn without_ipv6(interface: &str, off: bool) {
    let setting = format!("/proc/sys/net/ipv6/conf/{interface}/disable_ipv6");
    // It is not there without IPv6 or once the interface is gone.
    std::fs::write(setting, if off { "1" } else { "0" }).ok();
}

/// The interface, address and MTU of a bearer's static IPv4.
fn addressing(interface: &str, config: &Props) -> Option<(String, String, Option<u32>)> {
    let address = field::<String>(config, "address")?;
    let prefix = field::<u32>(config, "prefix").filter(|p| (1..=32).contains(p))?;
    let parsed = address.parse::<std::net::Ipv4Addr>().ok()?;
    (valid_interface(interface) && field::<u32>(config, "method") == Some(STATIC)).then(|| {
        (
            interface.to_owned(),
            format!("{parsed}/{prefix}"),
            field::<u32>(config, "mtu").filter(|m| *m >= 576),
        )
    })
}

fn state_file(slot: i32, apn: &str) -> std::path::PathBuf {
    std::path::Path::new(STATE_DIR).join(instance(slot, apn))
}

async fn up(bus: &Connection, slot: i32, apn: &str) -> Result<(), String> {
    let modem = modem_of(bus, slot).await.ok_or("no modem")?;
    if connected_on(bus, modem.as_str(), apn).await {
        return Ok(());
    }
    let two = two_sims(bus).await;
    let mut result = Err("no connection".to_owned());
    for family in FAMILIES {
        result = connect_as(bus, &modem, slot, apn, family, two).await;
        match &result {
            Ok(()) => {
                log::warn(
                    "mms-bearer",
                    format_args!("SIM {slot} is connected on {apn}"),
                );
                break;
            }
            Err(e) => log::warn(
                "mms-bearer",
                format_args!("SIM {slot}, family {family}: {e}"),
            ),
        }
    }
    result
}

async fn connect_as(
    bus: &Connection,
    modem: &OwnedObjectPath,
    slot: i32,
    apn: &str,
    family: u32,
    two: bool,
) -> Result<(), String> {
    let mut settings = HashMap::from([("apn", Value::from(apn)), ("ip-type", Value::from(family))]);
    if two {
        // The modem lends it the mobile data where that is the other SIM's.
        settings.insert("apn-type", Value::from(FOR_MMS));
    }
    let bearer: OwnedObjectPath = bus
        .call_method(
            Some(MM),
            modem.as_str(),
            Some(MODEM),
            "CreateBearer",
            &(settings,),
        )
        .await
        .and_then(|r| r.body().deserialize())
        .map_err(|e| format!("cannot create a bearer: {e}"))?;
    std::fs::write(state_file(slot, apn), bearer.as_str()).map_err(|e| e.to_string())?;
    let connected = connect(bus, &bearer).await;
    if connected.is_err() {
        down(bus, slot, apn).await.ok();
    }
    connected
}

/// Connects a bearer and addresses its interface.
async fn connect(bus: &Connection, bearer: &OwnedObjectPath) -> Result<(), String> {
    bus.call_method(Some(MM), bearer.as_str(), Some(BEARER), "Connect", &())
        .await
        .map_err(|e| format!("cannot connect the bearer: {e}"))?;
    let interface: String = get(bus, bearer.as_str(), BEARER, "Interface")
        .await
        .unwrap_or_default();
    let config: Props = get(bus, bearer.as_str(), BEARER, "Ip4Config")
        .await
        .unwrap_or_default();
    let (interface, address, mtu) =
        addressing(&interface, &config).ok_or("the bearer has no static IPv4 address")?;
    // The phone's other traffic would take the way that IPv6 announces here.
    without_ipv6(&interface, true);
    if let Some(mtu) = mtu {
        ip(&["link", "set", "dev", &interface, "mtu", &mtu.to_string()])?;
    }
    ip(&["link", "set", "dev", &interface, "up"])?;
    ip(&["addr", "replace", &address, "dev", &interface])
}

async fn down(bus: &Connection, slot: i32, apn: &str) -> Result<(), String> {
    let Ok(bearer) = std::fs::read_to_string(state_file(slot, apn)) else {
        return Ok(());
    };
    std::fs::remove_file(state_file(slot, apn)).ok();
    let interface: String = get(bus, &bearer, BEARER, "Interface")
        .await
        .unwrap_or_default();
    if valid_interface(&interface) {
        ip(&["addr", "flush", "dev", &interface]).ok();
        ip(&["link", "set", "dev", &interface, "down"]).ok();
        without_ipv6(&interface, false);
    }
    bus.call_method(Some(MM), bearer.as_str(), Some(BEARER), "Disconnect", &())
        .await
        .ok();
    if let Some(modem) = modem_of(bus, slot).await {
        let path = ObjectPath::try_from(bearer.as_str()).map_err(|e| e.to_string())?;
        bus.call_method(
            Some(MM),
            modem.as_str(),
            Some(MODEM),
            "DeleteBearer",
            &(path,),
        )
        .await
        .map_err(|e| format!("cannot delete the bearer: {e}"))?;
    }
    Ok(())
}

/// `marathon-telephonyd mms-bearer up|down <apn>`, run by root's unit.
pub fn helper(args: &[String]) -> ExitCode {
    let [verb, instance] = args else {
        return ExitCode::FAILURE;
    };
    let Some((slot, apn)) = slot_and_apn(instance) else {
        log::warn("mms-bearer", format_args!("not an APN: {instance:?}"));
        return ExitCode::FAILURE;
    };
    let result = async_io::block_on(async {
        let bus = Connection::system().await.map_err(|e| e.to_string())?;
        match verb.as_str() {
            "up" => up(&bus, slot, apn).await,
            "down" => down(&bus, slot, apn).await,
            _ => Err(format!("unknown verb {verb}")),
        }
    });
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            log::warn("mms-bearer", e);
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn apns_name_their_unit_as_systemd_escapes_them() {
        assert_eq!(
            unit_for(1, "mms.mymeteor.ie").as_deref(),
            Some("marathon-mms-bearer@mms.mymeteor.ie.service")
        );
        assert_eq!(
            unit_for(1, "mms-ie_1").as_deref(),
            Some("marathon-mms-bearer@mms\\x2die_1.service")
        );
        assert_eq!(
            unit_for(1, ".odd").as_deref(),
            Some("marathon-mms-bearer@\\x2eodd.service")
        );
    }

    #[test]
    fn the_second_sims_unit_says_so() {
        assert_eq!(
            unit_for(2, "h2g2").as_deref(),
            Some("marathon-mms-bearer@2\\x40h2g2.service")
        );
        assert_eq!(slot_and_apn("2@h2g2"), Some((2, "h2g2")));
        assert_eq!(slot_and_apn("h2g2"), Some((1, "h2g2")));
        assert_eq!(slot_and_apn("3@h2g2"), None);
    }

    #[test]
    fn anything_but_an_apn_is_refused() {
        for apn in ["", "../etc", "a b", "apn;reboot", "x/y", &"a".repeat(101)] {
            assert_eq!(unit_for(1, apn), None, "{apn:?}");
            assert_eq!(unit_for(2, apn), None, "{apn:?}");
        }
    }

    #[test]
    fn only_missing_bearers_are_ours_to_fix() {
        assert!(fixable(1));
        assert!(fixable(4));
        for code in [0, 2, 3, 5] {
            assert!(!fixable(code), "{code}");
        }
    }

    fn config(entries: &[(&str, Value<'_>)]) -> Props {
        entries
            .iter()
            .map(|(k, v)| {
                (
                    (*k).to_owned(),
                    OwnedValue::try_from(v.try_clone().unwrap()).unwrap(),
                )
            })
            .collect()
    }

    #[test]
    fn a_static_bearer_gives_its_interface_address_and_mtu() {
        let c = config(&[
            ("method", Value::from(STATIC)),
            ("address", Value::from("10.181.228.124")),
            ("prefix", Value::from(32u32)),
            ("mtu", Value::from(1500u32)),
        ]);
        assert_eq!(
            addressing("ccmni3", &c),
            Some((
                "ccmni3".to_owned(),
                "10.181.228.124/32".to_owned(),
                Some(1500)
            ))
        );
    }

    #[test]
    fn bad_addressing_is_not_applied() {
        let good = [
            ("method", Value::from(STATIC)),
            ("address", Value::from("10.0.0.2")),
            ("prefix", Value::from(32u32)),
        ];
        assert_eq!(addressing("ccmni3 up", &config(&good)), None);
        assert_eq!(addressing("", &config(&good)), None);
        let mut dhcp = good.clone();
        dhcp[0] = ("method", Value::from(3u32));
        assert_eq!(addressing("ccmni3", &config(&dhcp)), None);
        let mut bogus = good.clone();
        bogus[1] = ("address", Value::from("10.0.0.2; reboot"));
        assert_eq!(addressing("ccmni3", &config(&bogus)), None);
    }
}
