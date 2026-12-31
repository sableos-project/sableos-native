//! Carrier codes, `Ussd1`: a code typed in the dialler, such as `*100#`
//! for the balance, goes to the network through `ModemManager`'s USSD
//! session, and the network's reply comes back. A reply that asks for an
//! answer keeps the session open for `Respond`.

use std::sync::atomic::{AtomicI32, Ordering};

use zbus::fdo::ObjectManagerProxy;
use zbus::message::Header;
use zbus::{fdo, interface, OwnedObjectPath};

use marathon_rt::daemon::admit;
use marathon_rt::io;
use marathon_rt::sims::{slot, Choice};

use crate::{modem, Core};

pub const PATH: &str = "/org/marathonos/Shell/Ussd";
const MM: &str = "org.freedesktop.ModemManager1";
const MODEM: &str = "org.freedesktop.ModemManager1.Modem";
const USSD: &str = "org.freedesktop.ModemManager1.Modem.Modem3gpp.Ussd";
const CALLERS: &[&str] = &["telephony", "phone"];
/// `MMModem3gppUssdSessionState`: the network waits for an answer.
const USER_RESPONSE: u32 = 3;

#[zbus::proxy(
    interface = "org.freedesktop.ModemManager1.Modem.Modem3gpp.Ussd",
    default_service = "org.freedesktop.ModemManager1"
)]
trait Ussd {
    fn initiate(&self, command: &str) -> zbus::Result<String>;
    fn respond(&self, response: &str) -> zbus::Result<String>;
    fn cancel(&self) -> zbus::Result<()>;
    #[zbus(property)]
    fn state(&self) -> zbus::Result<u32>;
}

/// Whether `code` is a USSD code: `*` or `#` first, `#` last, and not one
/// the phone answers itself (`*#06#`, the IMEI).
pub fn is_ussd(code: &str) -> bool {
    let code = code.trim();
    code.len() >= 2
        && code.starts_with(['*', '#'])
        && code.ends_with('#')
        && code
            .chars()
            .all(|c| c.is_ascii_digit() || c == '*' || c == '#')
        && code != "*#06#"
}

/// The session of the SIM in `wanted`, else of the only one there is.
async fn session(wanted: i32) -> fdo::Result<UssdProxy<'static>> {
    let bus = io::system_bus().await.map_err(|e| failed(&e))?;
    let manager = ObjectManagerProxy::builder(&bus)
        .destination(MM)
        .path("/org/freedesktop/ModemManager1")
        .build()
        .await
        .map_err(|e| failed(&e))?;
    let objects = manager.get_managed_objects().await?;
    let path: OwnedObjectPath = objects
        .into_iter()
        .filter(|(_, interfaces)| interfaces.keys().any(|i| i.as_str() == USSD))
        .min_by_key(|(path, interfaces)| {
            let device = interfaces
                .iter()
                .find(|(i, _)| i.as_str() == MODEM)
                .and_then(|(_, modem)| <&str>::try_from(modem.get("Device")?).ok())
                .unwrap_or_default();
            (slot(device) != wanted, path.to_string())
        })
        .map(|(path, _)| path)
        .ok_or_else(|| fdo::Error::Failed("no-modem".into()))?;
    UssdProxy::builder(&bus)
        .path(path)
        .build()
        .await
        .map_err(|e| failed(&e))
}

/// `ModemManager`'s words for the failure, which the app shows.
fn failed(e: &zbus::Error) -> fdo::Error {
    fdo::Error::Failed(crate::reason(e))
}

/// The reply, and whether the network waits for an answer.
async fn answered(
    ussd: &UssdProxy<'_>,
    reply: zbus::Result<String>,
) -> fdo::Result<(String, bool)> {
    let reply = reply.map_err(|e| failed(&e))?;
    let waiting = ussd.state().await.is_ok_and(|s| s == USER_RESPONSE);
    Ok((reply, waiting))
}

pub struct UssdService {
    core: Core,
    /// The SIM slot of the code sent last, which an answer goes by too.
    slot: AtomicI32,
}

impl UssdService {
    pub const fn new(core: Core) -> Self {
        Self {
            core,
            slot: AtomicI32::new(1),
        }
    }

    async fn last(&self) -> fdo::Result<UssdProxy<'static>> {
        session(self.slot.load(Ordering::Relaxed)).await
    }

    async fn send(&self, code: &str, slot: i32) -> fdo::Result<(String, bool)> {
        if !is_ussd(code) {
            return Err(fdo::Error::InvalidArgs("Not a USSD code".into()));
        }
        self.slot.store(slot, Ordering::Relaxed);
        let ussd = session(slot).await?;
        // A session left waiting would refuse a new code.
        if ussd.state().await.is_ok_and(|s| s == USER_RESPONSE) {
            ussd.cancel().await.ok();
        }
        let reply = ussd.initiate(code.trim()).await;
        answered(&ussd, reply).await
    }
}

#[interface(name = "org.marathonos.Shell.Ussd1")]
impl UssdService {
    /// Sends `code` with the SIM for calls; the reply, and whether the network
    /// waits for an answer.
    async fn initiate(
        &self,
        #[zbus(header)] h: Header<'_>,
        code: String,
    ) -> fdo::Result<(String, bool)> {
        admit(&self.core.bus, &h, "Ussd", CALLERS).await?;
        let slot = match io::system_bus().await {
            Ok(system) => modem::slot_of(&system, Choice::load().calls).await,
            Err(_) => Choice::load().calls,
        };
        self.send(&code, slot).await
    }

    /// `Initiate` with the SIM in `slot`.
    async fn initiate_from(
        &self,
        #[zbus(header)] h: Header<'_>,
        code: String,
        slot: i32,
    ) -> fdo::Result<(String, bool)> {
        admit(&self.core.bus, &h, "Ussd", CALLERS).await?;
        self.send(&code, slot).await
    }

    /// Answers the network's question.
    async fn respond(
        &self,
        #[zbus(header)] h: Header<'_>,
        text: String,
    ) -> fdo::Result<(String, bool)> {
        admit(&self.core.bus, &h, "Ussd", CALLERS).await?;
        let ussd = self.last().await?;
        let reply = ussd.respond(&text).await;
        answered(&ussd, reply).await
    }

    /// Ends the session.
    async fn cancel(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        admit(&self.core.bus, &h, "Ussd", CALLERS).await?;
        self.last().await?.cancel().await.map_err(|e| failed(&e))
    }
}

#[cfg(test)]
mod tests {
    use super::is_ussd;

    #[test]
    fn carrier_codes_are_ussd_and_numbers_are_not() {
        assert!(is_ussd("*100#"));
        assert!(is_ussd(" *123*1# "));
        assert!(is_ussd("#100#"));
        assert!(!is_ussd("*#06#"));
        assert!(!is_ussd("*100"));
        assert!(!is_ussd("+3531555010#"));
        assert!(!is_ussd("015550100"));
        assert!(!is_ussd("#"));
    }
}
