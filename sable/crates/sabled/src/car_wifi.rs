//! The car's own Wi-Fi: joined for as long as Android Auto runs, and never
//! kept. The phone's internet stays on mobile data, as the car has none.

use std::collections::HashMap;
use std::time::Duration;

use async_io::Timer;
use zbus::{Connection, ObjectPath, OwnedObjectPath, Variant};

use crate::car_talk::Network;
use crate::Fault;

const WIFI: u32 = 2;
const ACTIVATED: u32 = 2;
const DEACTIVATED: u32 = 4;
/// Longer than `NetworkManager` itself waits for an address.
const JOINS_WITHIN: Duration = Duration::from_secs(50);
const LOOK_EVERY: Duration = Duration::from_millis(500);

type Settings<'a> = HashMap<&'a str, HashMap<&'a str, Variant<'a>>>;

#[zbus::proxy(
    interface = "org.freedesktop.NetworkManager",
    default_service = "org.freedesktop.NetworkManager",
    default_path = "/org/freedesktop/NetworkManager"
)]
trait Manager {
    fn get_devices(&self) -> zbus::Result<Vec<OwnedObjectPath>>;
    #[allow(clippy::type_complexity, reason = "as NetworkManager has it")]
    fn add_and_activate_connection2(
        &self,
        settings: Settings<'_>,
        device: &ObjectPath<'_>,
        specific: &ObjectPath<'_>,
        options: HashMap<&str, Variant<'_>>,
    ) -> zbus::Result<(
        OwnedObjectPath,
        OwnedObjectPath,
        HashMap<String, zbus::OwnedVariant>,
    )>;
    fn deactivate_connection(&self, active: &ObjectPath<'_>) -> zbus::Result<()>;
}

#[zbus::proxy(
    interface = "org.freedesktop.NetworkManager.Device",
    default_service = "org.freedesktop.NetworkManager"
)]
trait Device {
    #[zbus(property)]
    fn device_type(&self) -> zbus::Result<u32>;
}

#[zbus::proxy(
    interface = "org.freedesktop.NetworkManager.Connection.Active",
    default_service = "org.freedesktop.NetworkManager"
)]
trait Active {
    #[zbus(property)]
    fn state(&self) -> zbus::Result<u32>;
}

fn settings(network: &Network) -> Settings<'_> {
    let mut wifi = HashMap::from([
        ("ssid", Variant::from(network.ssid.as_slice())),
        ("mode", Variant::from("infrastructure")),
    ]);
    let parts: Option<Vec<u8>> = network
        .bssid
        .split(':')
        .map(|part| u8::from_str_radix(part, 16).ok())
        .collect();
    if let Some(bssid) = parts.filter(|parts| parts.len() == 6 && parts.iter().any(|&p| p != 0)) {
        wifi.insert("bssid", Variant::from(bssid));
    }
    let mut all = HashMap::from([
        (
            "connection",
            HashMap::from([
                ("id", Variant::from("Android Auto")),
                ("type", Variant::from("802-11-wireless")),
                ("autoconnect", Variant::from(false)),
            ]),
        ),
        ("802-11-wireless", wifi),
        (
            "ipv4",
            HashMap::from([
                ("method", Variant::from("auto")),
                ("never-default", Variant::from(true)),
                ("ignore-auto-dns", Variant::from(true)),
            ]),
        ),
        (
            "ipv6",
            HashMap::from([("method", Variant::from("disabled"))]),
        ),
    ]);
    if !network.key.is_empty() {
        all.insert(
            "802-11-wireless-security",
            HashMap::from([
                ("key-mgmt", Variant::from("wpa-psk")),
                ("psk", Variant::from(network.key.as_str())),
            ]),
        );
    }
    all
}

/// The phone on a car's Wi-Fi.
pub struct Joined {
    bus: Connection,
    active: OwnedObjectPath,
}

impl Joined {
    async fn state(&self) -> u32 {
        let state = async {
            ActiveProxy::builder(&self.bus)
                .path(&self.active)
                .cache_properties(zbus::proxy::CacheProperties::No)
                .build()
                .await?
                .state()
                .await
        };
        // One that is gone is not there to ask.
        state.await.unwrap_or(DEACTIVATED)
    }

    /// Returns once the car is out of reach.
    pub async fn lost(&self) {
        while self.state().await == ACTIVATED {
            Timer::after(LOOK_EVERY * 4).await;
        }
    }

    pub async fn leave(self) {
        let left = async {
            ManagerProxy::new(&self.bus)
                .await?
                .deactivate_connection(&self.active)
                .await
        };
        // It is gone already when the car is.
        left.await.ok();
    }
}

pub async fn join(bus: &Connection, network: &Network) -> Result<Joined, Fault> {
    let manager = ManagerProxy::new(bus).await?;
    let mut wifi = None;
    for path in manager.get_devices().await? {
        let device = DeviceProxy::builder(bus).path(&path).build().await?;
        if device.device_type().await? == WIFI {
            wifi = Some(path);
            break;
        }
    }
    let wifi = wifi.ok_or("the phone's Wi-Fi is not there")?;
    let options = HashMap::from([("persist", Variant::from("volatile"))]);
    let any = ObjectPath::try_from("/")?;
    let (_, active, _) = manager
        .add_and_activate_connection2(settings(network), &wifi, &any, options)
        .await?;
    let joined = Joined {
        bus: bus.clone(),
        active,
    };
    let reached = marathon_rt::io::timeout(JOINS_WITHIN, async {
        loop {
            match joined.state().await {
                ACTIVATED => return true,
                DEACTIVATED => return false,
                _ => Timer::after(LOOK_EVERY).await,
            };
        }
    })
    .await;
    if reached == Some(true) {
        return Ok(joined);
    }
    joined.leave().await;
    Err("the car's Wi-Fi could not be joined".into())
}
