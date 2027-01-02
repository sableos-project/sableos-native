//! Texts that go over the internet instead of the modem, by sable-wificalling.

use std::os::fd::OwnedFd;

use marathon_rt::{daemon::admit, io, wifi_calling};
use zbus::message::Header;
use zbus::{fdo, interface};

use crate::{picture, Core};

pub const PATH: &str = "/org/marathonos/Shell/WifiTexts";

/// Takes the texts that came in that way.
pub struct WifiTexts(pub Core);

#[interface(name = "org.marathonos.Shell.WifiTexts1")]
impl WifiTexts {
    async fn received(
        &self,
        #[zbus(header)] h: Header<'_>,
        slot: i32,
        sender: String,
        text: String,
        timestamp: i64,
    ) -> fdo::Result<()> {
        // An app with only `sms` could forge a text from anyone.
        admit(&self.0.bus, &h, "Sms", &["system"]).await?;
        let kept = self
            .0
            .receive(
                sender,
                text,
                timestamp,
                "received",
                String::new(),
                Vec::new(),
                slot,
            )
            .await;
        // The service has it until then, and tries again.
        if kept {
            Ok(())
        } else {
            Err(fdo::Error::Failed("the text is not stored".to_owned()))
        }
    }

    /// The data of a text for the messages program, as the notice of a picture
    /// message is.
    async fn pushed(
        &self,
        #[zbus(header)] h: Header<'_>,
        slot: i32,
        data: Vec<u8>,
    ) -> fdo::Result<()> {
        admit(&self.0.bus, &h, "Sms", &["system"]).await?;
        if picture::told(&self.0, slot, data).await {
            Ok(())
        } else {
            Err(fdo::Error::Failed("the notice is not stored".to_owned()))
        }
    }
}

/// The service, where the SIM in `slot` is signed in with it.
async fn service(slot: i32) -> Option<wifi_calling::WifiCallingProxy<'static>> {
    let bus = io::session_bus().await.ok()?;
    let there = zbus::fdo::DBusProxy::new(&bus).await.ok()?;
    if !there
        .name_has_owner(wifi_calling::NAME.try_into().ok()?)
        .await
        .ok()?
    {
        return None;
    }
    let service = wifi_calling::WifiCallingProxy::new(&bus).await.ok()?;
    let lines = service.lines().await.ok()?;
    wifi_calling::carries(&lines, slot).then_some(service)
}

/// Whether the SIM in `slot` is signed in over the internet.
pub async fn carries(slot: i32) -> bool {
    service(slot).await.is_some()
}

/// A connection to a server inside the network of that SIM's carrier.
pub async fn reach(slot: i32, apn: &str, host: &str, port: u16) -> Result<OwnedFd, String> {
    let service = service(slot)
        .await
        .ok_or_else(|| "the SIM is not signed in over the internet".to_owned())?;
    let end = service.reach(slot, apn, host, port).await;
    end.map(OwnedFd::from).map_err(|e| e.to_string())
}

/// Sends a text of the SIM in `slot` over the internet; nothing where that
/// SIM isn't signed in, and the text is for the modem.
pub async fn send(slot: i32, to: &str, text: &str) -> Option<zbus::Result<()>> {
    Some(service(slot).await?.send_text(slot, to, text).await)
}
