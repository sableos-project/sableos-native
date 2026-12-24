//! Wireless Android Auto.
//!
//! Google's app runs in Android, which has neither Bluetooth nor Wi-Fi here:
//! Linux has them. So this does what the app does on other phones before the
//! car's screen lights up. When a paired car with Android Auto connects, it
//! has Android wait for a car, hears over Bluetooth which Wi-Fi the car is
//! on, joins it, and passes what the car and the app say to each other on.
//! It does not look into that; it is encrypted between the two.
//!
//! In the app, "head unit server" is what waits for a car on the network.
//! Only root can start it and reach it whatever network the phone is on, as
//! Android's own address changes with the phone's. So `serve_android` runs as
//! root for each connection to `ANDROID`, which only the owner can open. It
//! says `READY`, or why not; at the first byte it hears it calls the app, and
//! from then on passes all on.

use std::collections::HashMap;
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4, TcpStream};
use std::os::fd::AsFd;
use std::os::unix::net::UnixStream;
use std::time::{Duration, Instant};

use async_channel::{Receiver, Sender};
use async_io::{Async, Timer};
use futures_lite::{future, io, AsyncReadExt, AsyncWriteExt, StreamExt};
use marathon_rt::io::{call_within, session_bus, system_bus, timeout};
use marathon_rt::log;
use zbus::proxy::CacheProperties;
use zbus::{
    fdo, interface, Connection, MatchRule, MessageStream, ObjectPath, OwnedObjectPath, Variant,
};

use crate::{android, car_talk, car_wifi, notify, Fault};

/// Android Auto's service in a car.
const SERVICE: &str = "4de17a00-52cb-11e6-bdf4-0800200c9a66";
const PROFILE: &str = "/org/sableos/Car";
/// Owned while a car is connected, so that the shell does not stop Android.
pub const IN_USE: &str = "org.sableos.Car";
const APP: &str = "com.google.android.projection.gearhead";
/// Where the app's head unit server waits.
const PORT: u16 = 5277;
/// Android's network on the phone, on which there is no car.
const ANDROID_NET: [u8; 3] = [192, 168, 240];

/// The socket of `sable-car.socket`.
const ANDROID: &str = "/run/sable-car";
const READY: &str = "ready";
const STARTS_WITHIN: Duration = Duration::from_mins(2);
/// Longer than `STARTS_WITHIN`, so that the reason is heard.
const ANSWERS_WITHIN: Duration = Duration::from_secs(150);
const TALKS_WITHIN: Duration = Duration::from_secs(30);
const CONNECTS_WITHIN: Duration = Duration::from_secs(20);
const TRIES: u32 = 5;
const BETWEEN: Duration = Duration::from_secs(8);
/// A drive this long was not a failed try.
const DROVE: Duration = Duration::from_mins(1);

/// Whether a `/proc/net/tcp` table has something waiting on `port`.
fn waits(table: &str, port: u16) -> bool {
    let port = format!(":{port:04X}");
    table.lines().any(|line| {
        let mut words = line.split_ascii_whitespace().skip(1);
        words.next().is_some_and(|at| at.ends_with(&port)) && words.nth(1) == Some("0A")
    })
}

/// Has the app wait for a car, in the Android that runs or is starting. The
/// process id of Android's init.
fn app_waits() -> Result<u32, Fault> {
    let start = Instant::now();
    let mut asked = false;
    loop {
        if let Some(pid) = android::pid() {
            let waiting = ["tcp", "tcp6"].iter().any(|table| {
                std::fs::read_to_string(format!("/proc/{pid}/net/{table}"))
                    .is_ok_and(|table| waits(&table, PORT))
            });
            if waiting {
                return Ok(pid);
            }
            let up = android::run(&["/system/bin/getprop", "sys.boot_completed"])
                .is_ok_and(|said| said.trim() == "1");
            if up && !asked {
                let server = format!("{APP}/{APP}.companion.DeveloperHeadUnitNetworkService");
                android::run(&["/system/bin/am", "start-foreground-service", "-n", &server])?;
                asked = true;
            }
        }
        if start.elapsed() > STARTS_WITHIN {
            return Err(if asked {
                "Android Auto did not start its head unit server".into()
            } else {
                "Android did not start".into()
            });
        }
        std::thread::sleep(Duration::from_secs(1));
    }
}

/// The app, called from within the network of the Android whose init is
/// `pid`. This thread stays in it.
fn call_app(pid: u32) -> Result<TcpStream, Fault> {
    let network = std::fs::File::open(format!("/proc/{pid}/ns/net"))?;
    let kind = Some(rustix::thread::LinkNameSpaceType::Network);
    rustix::thread::move_into_link_name_space(network.as_fd(), kind)?;
    let app = TcpStream::connect((Ipv4Addr::LOCALHOST, PORT))?;
    app.set_nodelay(true)?;
    Ok(app)
}

/// Root's part, for one connection, which is its standard input.
pub async fn serve_android() -> Result<(), Fault> {
    let owner = UnixStream::from(std::io::stdin().as_fd().try_clone_to_owned()?);
    let mut owner = Async::new(owner)?;
    let pid = match blocking::unblock(app_waits).await {
        Ok(pid) => pid,
        Err(e) => {
            owner.write_all(format!("{e}\n").as_bytes()).await?;
            return Err(e);
        }
    };
    owner.write_all(format!("{READY}\n").as_bytes()).await?;
    let mut go = [0];
    if owner.read(&mut go).await? == 0 {
        // No car came after all.
        return Ok(());
    }
    let app = Async::new(blocking::unblock(move || call_app(pid)).await?)?;
    pass(&owner, &app).await;
    Ok(())
}

/// The first line of what `from` says.
async fn line(from: &mut Async<UnixStream>) -> Result<String, Fault> {
    let mut said = Vec::new();
    let mut byte = [0];
    while said.len() < 500 {
        from.read_exact(&mut byte).await?;
        if byte == *b"\n" {
            break;
        }
        said.extend(byte);
    }
    Ok(String::from_utf8(said)?)
}

/// Starts Android if it does not run, and has the app wait for a car.
async fn wake_android() -> Result<Async<UnixStream>, Fault> {
    session_bus()
        .await?
        .call_method(
            Some("org.freedesktop.systemd1"),
            "/org/freedesktop/systemd1",
            Some("org.freedesktop.systemd1.Manager"),
            "StartUnit",
            &("deckard-session.service", "replace"),
        )
        .await?;
    let mut android = Async::<UnixStream>::connect(ANDROID).await?;
    let said = timeout(ANSWERS_WITHIN, line(&mut android))
        .await
        .ok_or("Android did not answer")??;
    if said == READY {
        Ok(android)
    } else {
        Err(said.into())
    }
}

#[zbus::proxy(
    interface = "org.bluez.ProfileManager1",
    default_service = "org.bluez",
    default_path = "/org/bluez"
)]
trait Profiles {
    fn register_profile(
        &self,
        profile: &ObjectPath<'_>,
        uuid: &str,
        options: HashMap<&str, Variant<'_>>,
    ) -> zbus::Result<()>;
}

#[zbus::proxy(interface = "org.bluez.Device1", default_service = "org.bluez")]
trait Device {
    fn connect_profile(&self, uuid: &str) -> zbus::Result<()>;
    #[zbus(property)]
    fn connected(&self) -> zbus::Result<bool>;
    #[zbus(property, name = "UUIDs")]
    fn uuids(&self) -> zbus::Result<Vec<String>>;
}

/// What `BlueZ` hands a car's Bluetooth connection to.
struct Profile(Sender<UnixStream>);

#[interface(name = "org.bluez.Profile1")]
impl Profile {
    async fn new_connection(
        &self,
        device: OwnedObjectPath,
        fd: zbus::OwnedFd,
        properties: HashMap<String, zbus::OwnedVariant>,
    ) -> fdo::Result<()> {
        // One car at a time, which `drive` asked for.
        drop((device, properties));
        // A socket all the same, with reads and writes alike.
        let stream = UnixStream::from(std::os::fd::OwnedFd::from(fd));
        let taken = self.0.send(stream).await;
        taken.map_err(|e| fdo::Error::Failed(e.to_string()))
    }

    #[expect(clippy::unused_self, reason = "D-Bus methods have one")]
    fn request_disconnection(&self, device: OwnedObjectPath) {
        drop(device);
    }

    #[expect(clippy::unused_self, reason = "D-Bus methods have one")]
    fn release(&self) {}
}

/// Passes on all that `a` and `b` say, until either ends.
async fn pass<A, B>(a: &Async<A>, b: &Async<B>)
where
    for<'a> &'a Async<A>: io::AsyncRead + io::AsyncWrite,
    for<'b> &'b Async<B>: io::AsyncRead + io::AsyncWrite,
{
    future::or(async { io::copy(a, b).await.ok() }, async {
        io::copy(b, a).await.ok()
    })
    .await;
}

async fn dial(at: SocketAddrV4) -> Result<Async<TcpStream>, Fault> {
    let connect = Async::<TcpStream>::connect(SocketAddr::V4(at));
    let stream = timeout(CONNECTS_WITHIN, connect)
        .await
        .ok_or("no answer")??;
    stream.get_ref().set_nodelay(true)?;
    Ok(stream)
}

fn a_car_can_be_at(ip: Ipv4Addr) -> bool {
    (ip.is_private() || ip.is_link_local()) && ip.octets()[..3] != ANDROID_NET
}

/// The buses and what is passed in by tests.
struct Link<A> {
    system: Connection,
    calls: Receiver<UnixStream>,
    android: A,
    between: Duration,
}

impl<A: AsyncFn() -> Result<Async<UnixStream>, Fault>> Link<A> {
    /// One drive: from the car's first word until it is gone. How long the
    /// car's screen was in use.
    async fn drive(&self, device: &DeviceProxy<'static>) -> Result<Duration, Fault> {
        // First, as a car does not wait for Android to start.
        let mut app = (self.android)().await?;
        while self.calls.try_recv().is_ok() {}
        let asked = device.clone();
        let connect = async move { asked.connect_profile(SERVICE).await };
        call_within(CONNECTS_WITHIN, connect)
            .await
            .ok_or("the car did not answer over Bluetooth")??;
        let stream = timeout(CONNECTS_WITHIN, self.calls.recv())
            .await
            .ok_or("the car opened no Bluetooth connection")??;
        // Kept open to the end, as some cars end Android Auto with it.
        let mut talk = Async::new(stream)?;
        let car = timeout(TALKS_WITHIN, car_talk::meet(&mut talk))
            .await
            .ok_or("the car did not name its Wi-Fi in time")??;
        if !a_car_can_be_at(*car.address.ip()) {
            return Err(format!("{} is not a car's address", car.address).into());
        }
        let wifi = car_wifi::join(&self.system, &car.network).await?;
        let drove = async {
            car_talk::joined(&mut talk, car.address).await?;
            let car = dial(car.address)
                .await
                .map_err(|e| format!("the car's Android Auto: {e}"))?;
            app.write_all(b"\n").await?;
            let start = Instant::now();
            future::or(pass(&car, &app), wifi.lost()).await;
            Ok(start.elapsed())
        };
        let drove = drove.await;
        wifi.leave().await;
        drove
    }

    /// Drives with the car at `path` for as long as it is connected.
    async fn attend(&self, path: &OwnedObjectPath) -> Result<(), Fault> {
        let device = DeviceProxy::builder(&self.system)
            .path(path.clone())
            .cache_properties(CacheProperties::No)
            .build()
            .await?;
        let mut failed = 0;
        while failed < TRIES && has_car(&self.system, path).await {
            match self.drive(&device).await {
                Ok(drove) if drove >= DROVE => failed = 0,
                Ok(_) => failed += 1,
                Err(e) => {
                    log::warn("car", format_args!("{e}"));
                    failed += 1;
                    if failed == TRIES {
                        return Err(e);
                    }
                }
            }
            Timer::after(self.between).await;
        }
        Ok(())
    }
}

/// Sends each device of Bluetooth's that connects, or whose services are now
/// known. Ends when Bluetooth does.
async fn watch(bus: Connection, to: Sender<OwnedObjectPath>) -> Result<(), Fault> {
    let device = "org.bluez.Device1";
    let changed = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender("org.bluez")
        .interface("org.freedesktop.DBus.Properties")
        .member("PropertiesChanged")
        .arg(0, device)
        .build()?;
    let changed = MessageStream::for_match_rule(changed, &bus, None).await?;
    let gone = MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender("org.freedesktop.DBus")
        .member("NameOwnerChanged")
        .arg(0, "org.bluez")
        .build()?;
    let gone = MessageStream::for_match_rule(gone, &bus, None).await?;
    let objects = fdo::ObjectManagerProxy::builder(&bus)
        .destination("org.bluez")
        .path("/")
        .build()
        .await?
        .get_managed_objects()
        .await?;
    for (path, interfaces) in objects {
        if interfaces.keys().any(|name| name.as_str() == device) {
            to.send(path).await?;
        }
    }
    let mut news = changed.or(gone);
    while let Some(message) = news.next().await {
        let message = message?;
        let header = message.header();
        if header
            .member()
            .is_some_and(|m| m.as_str() == "NameOwnerChanged")
        {
            break;
        }
        let body = message.body();
        let (_, now, _): (String, HashMap<String, Variant<'_>>, Vec<String>) =
            body.deserialize()?;
        if ["Connected", "ServicesResolved", "UUIDs"]
            .iter()
            .any(|&name| now.contains_key(name))
        {
            if let Some(path) = header.path() {
                to.send(path.to_owned().into()).await?;
            }
        }
    }
    Err("Bluetooth ended".into())
}

/// Has `BlueZ` hand over connections to cars' Android Auto.
async fn register(bus: &Connection) -> Result<Receiver<UnixStream>, Fault> {
    let (to, calls) = async_channel::unbounded();
    bus.object_server().at(PROFILE, Profile(to)).await?;
    let options = HashMap::from([
        ("Name", Variant::from("Android Auto")),
        ("Role", Variant::from("client")),
        ("AutoConnect", Variant::from(false)),
    ]);
    ProfilesProxy::new(bus)
        .await?
        .register_profile(&ObjectPath::try_from(PROFILE)?, SERVICE, options)
        .await?;
    Ok(calls)
}

/// Whether the device at `path` is a car with Android Auto, and connected.
async fn has_car(bus: &Connection, path: &OwnedObjectPath) -> bool {
    let has = async {
        let device = DeviceProxy::builder(bus)
            .path(path)
            .cache_properties(CacheProperties::No)
            .build()
            .await?;
        zbus::Result::Ok(
            device.connected().await? && device.uuids().await?.iter().any(|id| id == SERVICE),
        )
    };
    has.await.unwrap_or(false)
}

pub async fn serve() -> Result<(), Fault> {
    let system = system_bus().await?;
    let link = Link {
        calls: register(&system).await?,
        system: system.clone(),
        android: wake_android,
        between: BETWEEN,
    };
    let (to, connected) = async_channel::unbounded();
    let bus = system.clone();
    marathon_rt::io::spawn(async move {
        if let Err(e) = watch(bus, to).await {
            log::warn("car", format_args!("{e}"));
        }
    });
    let session = session_bus().await?;
    loop {
        // systemd starts this again, for when Bluetooth is back.
        let path = connected.recv().await?;
        if !has_car(&system, &path).await {
            continue;
        }
        session.request_name(IN_USE).await?;
        // Held to keep the phone awake.
        let awake = awake(&system).await;
        if let Err(e) = link.attend(&path).await {
            let text = format!("It could not start in the car: {e}.");
            notify::show("settings", "device.error", "Android Auto", &text)
                .await
                .ok();
        }
        drop(awake);
        session.release_name(IN_USE).await?;
    }
}

async fn awake(bus: &Connection) -> Option<zbus::OwnedFd> {
    let held = bus
        .call_method(
            Some("org.freedesktop.login1"),
            "/org/freedesktop/login1",
            Some("org.freedesktop.login1.Manager"),
            "Inhibit",
            &("sleep", "SableOS", "Android Auto in the car", "block"),
        )
        .await;
    match held.and_then(|reply| reply.body().deserialize()) {
        Ok(fd) => Some(fd),
        Err(e) => {
            log::warn("car", format_args!("the phone may sleep: {e}"));
            None
        }
    }
}

#[cfg(test)]
#[allow(clippy::needless_pass_by_value, reason = "D-Bus hands arguments over")]
mod tests {
    use super::*;
    use marathon_rt::testing::PrivateBus;
    use std::net::TcpListener;
    use std::sync::atomic::{AtomicU32, Ordering};
    use std::sync::Arc;

    #[test]
    fn finds_what_waits_on_a_port() {
        let table = "  sl  local_address rem_address   st tx_queue\n\
                     0: 00000000:149D 00000000:0000 0A 00000000:00000000\n\
                     1: 0100007F:149E 0100007F:149D 01 00000000:00000000\n";
        assert!(waits(table, 5277));
        assert!(!waits(table, 5278));
        let six = " 0: 00000000000000000000000000000000:149D 00000000000000000000000000000000:0000 0A 0:0";
        assert!(waits(six, 5277));
        assert!(!waits("", 5277));
    }

    #[test]
    fn a_car_is_not_the_phone_itself() {
        assert!(a_car_can_be_at(Ipv4Addr::new(192, 168, 50, 1)));
        assert!(!a_car_can_be_at(Ipv4Addr::LOCALHOST));
        assert!(!a_car_can_be_at(Ipv4Addr::new(192, 168, 240, 9)));
        assert!(!a_car_can_be_at(Ipv4Addr::new(8, 8, 8, 8)));
    }

    /// `BlueZ`, as far as a car needs it.
    struct Profiles(async_channel::Sender<String>);

    #[interface(name = "org.bluez.ProfileManager1")]
    impl Profiles {
        async fn register_profile(
            &self,
            #[zbus(header)] header: zbus::message::Header<'_>,
            profile: ObjectPath<'_>,
            uuid: &str,
            options: HashMap<String, Variant<'_>>,
        ) -> fdo::Result<()> {
            assert_eq!((profile.as_str(), uuid), (PROFILE, SERVICE));
            assert_eq!(options.get("Role"), Some(&Variant::from("client")));
            let from = header.sender().map(ToString::to_string);
            self.0.send(from.unwrap_or_default()).await.ok();
            Ok(())
        }
    }

    struct Car {
        phone: Receiver<String>,
        at: SocketAddrV4,
        meets: Sender<UnixStream>,
        connected: Arc<AtomicU32>,
    }

    #[interface(name = "org.bluez.Device1")]
    impl Car {
        async fn connect_profile(
            &self,
            #[zbus(connection)] bus: &Connection,
            uuid: &str,
        ) -> fdo::Result<()> {
            assert_eq!(uuid, SERVICE);
            let failed = |e: String| fdo::Error::Failed(e);
            let phone = self.phone.recv().await.map_err(|e| failed(e.to_string()))?;
            let (ours, theirs) = UnixStream::pair().map_err(|e| failed(e.to_string()))?;
            self.meets
                .send(ours)
                .await
                .map_err(|e| failed(e.to_string()))?;
            let fd = zbus::OwnedFd::from(std::os::fd::OwnedFd::from(theirs));
            let path = ObjectPath::try_from("/car").map_err(|e| failed(e.to_string()))?;
            let none = HashMap::<&str, Variant<'_>>::new();
            bus.call_method(
                Some(phone.as_str()),
                PROFILE,
                Some("org.bluez.Profile1"),
                "NewConnection",
                &(path, fd, none),
            )
            .await?;
            Ok(())
        }
        #[zbus(property)]
        fn connected(&self) -> bool {
            assert_ne!(self.at.port(), 0);
            // The car is off once it has been driven.
            self.connected.load(Ordering::Relaxed) > 0
        }
        #[zbus(property, name = "UUIDs")]
        fn uuids(&self) -> Vec<String> {
            assert_ne!(self.at.port(), 0);
            vec![
                "0000110a-0000-1000-8000-00805f9b34fb".into(),
                SERVICE.into(),
            ]
        }
    }

    /// `NetworkManager`, with the car's Wi-Fi in reach.
    struct Networks(Arc<AtomicU32>);

    #[interface(name = "org.freedesktop.NetworkManager")]
    impl Networks {
        fn get_devices(&self) -> Vec<OwnedObjectPath> {
            assert_eq!(self.0.load(Ordering::Relaxed), 0);
            ["/modem", "/wifi"]
                .iter()
                .filter_map(|&p| ObjectPath::try_from(p).ok().map(Into::into))
                .collect()
        }
        fn add_and_activate_connection2(
            &self,
            settings: HashMap<String, HashMap<String, Variant<'_>>>,
            device: ObjectPath<'_>,
            specific: ObjectPath<'_>,
            options: HashMap<String, Variant<'_>>,
        ) -> fdo::Result<(
            OwnedObjectPath,
            OwnedObjectPath,
            HashMap<String, Variant<'static>>,
        )> {
            let has = |part: &str, key: &str, value: Variant<'_>| {
                settings.get(part).and_then(|p| p.get(key)) == Some(&value)
            };
            assert!(has(
                "802-11-wireless",
                "ssid",
                b"Pretend car".as_slice().into()
            ));
            assert!(has(
                "802-11-wireless",
                "bssid",
                vec![2u8, 0, 0, 0, 0, 1].into()
            ));
            assert!(has(
                "802-11-wireless-security",
                "psk",
                "not a secret".into()
            ));
            assert!(has("ipv4", "never-default", true.into()));
            assert_eq!((device.as_str(), specific.as_str()), ("/wifi", "/"));
            assert_eq!(options.get("persist"), Some(&Variant::from("volatile")));
            self.0.store(ACTIVATED, Ordering::Relaxed);
            let path =
                ObjectPath::try_from("/active").map_err(|e| fdo::Error::Failed(e.to_string()))?;
            Ok((
                path.to_owned().into(),
                path.to_owned().into(),
                HashMap::new(),
            ))
        }
        fn deactivate_connection(&self, active: ObjectPath<'_>) {
            assert_eq!(active.as_str(), "/active");
            self.0.store(4, Ordering::Relaxed);
        }
    }
    const ACTIVATED: u32 = 2;

    struct Hardware(u32);

    #[interface(name = "org.freedesktop.NetworkManager.Device")]
    impl Hardware {
        #[zbus(property)]
        fn device_type(&self) -> u32 {
            self.0
        }
    }

    struct Active(Arc<AtomicU32>);

    #[interface(name = "org.freedesktop.NetworkManager.Connection.Active")]
    impl Active {
        #[zbus(property)]
        fn state(&self) -> u32 {
            self.0.load(Ordering::Relaxed)
        }
    }

    /// The phone's address on its network, where a pretend car can be too.
    fn here() -> Option<Ipv4Addr> {
        let all = if_addrs::get_if_addrs().ok()?;
        all.into_iter().find_map(|i| match i.ip() {
            std::net::IpAddr::V4(ip) if a_car_can_be_at(ip) => Some(ip),
            _ => None,
        })
    }

    #[test]
    fn drives_with_a_pretend_car() -> Result<(), Fault> {
        let bus = PrivateBus::start().ok_or("no dbus-daemon")?;
        let at = here().ok_or("no network")?;
        let screen = Async::new(TcpListener::bind((at, 30515))?)?;
        let (tell_app, apps) = async_channel::unbounded();
        let screen_at = SocketAddrV4::new(at, 30515);
        let wifi = Arc::new(AtomicU32::new(0));
        let connected = Arc::new(AtomicU32::new(1));
        let (tell, phone) = async_channel::unbounded();
        let (meets, met) = async_channel::unbounded();
        let car = Car {
            phone,
            at: screen_at,
            meets,
            connected: Arc::clone(&connected),
        };
        async_io::block_on(async {
            let _phone = zbus::connection::Builder::address(bus.address.as_str())
                .name("org.bluez")
                .name("org.freedesktop.NetworkManager")
                .serve_at("/", fdo::ObjectManager)
                .serve_at("/org/bluez", Profiles(tell))
                .serve_at("/car", car)
                .serve_at(
                    "/org/freedesktop/NetworkManager",
                    Networks(Arc::clone(&wifi)),
                )
                .serve_at("/modem", Hardware(8))
                .serve_at("/wifi", Hardware(2))
                .serve_at("/active", Active(Arc::clone(&wifi)))
                .build()
                .await?;
            let system = bus.connect().await?;
            let link = Link {
                calls: register(&system).await?,
                system: system.clone(),
                android: async || {
                    let (app, phone) = UnixStream::pair()?;
                    tell_app.send(app).await?;
                    Ok(Async::new(phone)?)
                },
                between: Duration::from_millis(10),
            };
            let (to, devices) = async_channel::unbounded::<OwnedObjectPath>();
            let drive = async {
                let path: OwnedObjectPath = devices.recv().await?;
                assert_eq!(path.as_str(), "/car");
                assert!(has_car(&system, &path).await);
                link.attend(&path).await
            };
            let car = async {
                let mut bluetooth = Async::new(met.recv().await?)?;
                car_talk::pretend::car(&mut bluetooth, screen_at).await?;
                let (mut screen, _) = screen.accept().await?;
                let mut app = Async::new(apps.recv().await?)?;
                // The word to call the app.
                assert_eq!(line(&mut app).await?, "");
                // Each hears the other through the phone.
                let mut heard = [0; 9];
                screen.write_all(b"from car!").await?;
                app.read_exact(&mut heard).await?;
                assert_eq!(&heard, b"from car!");
                app.write_all(b"from app!").await?;
                screen.read_exact(&mut heard).await?;
                assert_eq!(&heard, b"from app!");
                connected.store(0, Ordering::Relaxed);
                Ok(())
            };
            let all = future::or(
                async { watch(system.clone(), to).await.map(|()| ((), ())) },
                future::try_zip(drive, car),
            );
            timeout(Duration::from_secs(20), Box::pin(all))
                .await
                .ok_or("the drive did not end")?
        })?;
        // The phone left the car's Wi-Fi.
        assert_eq!(wifi.load(Ordering::Relaxed), 4);
        Ok(())
    }
}
