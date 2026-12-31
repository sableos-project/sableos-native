//! Picture messages with two SIMs in the phone or one, on a private bus: with a
//! `ModemManager`, a systemd and a carrier's MMS centre of the test's own.

#![allow(clippy::unwrap_used, clippy::panic, reason = "tests")]
#![allow(clippy::unused_self, reason = "D-Bus methods and properties")]

use std::collections::HashMap;
use std::io::{Read, Write};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use marathon_rt::testing::PrivateBus;
use zbus::{Connection, OwnedObjectPath, OwnedVariant as OwnedValue, Variant as Value};

const BUS: &str = "org.marathonos.Telephony";
const MM: &str = "/org/freedesktop/ModemManager1";
type Props = HashMap<String, OwnedValue>;

fn path(of: &str) -> OwnedObjectPath {
    OwnedObjectPath::try_from(format!("{MM}/{of}")).unwrap()
}

fn value(of: impl Into<Value<'static>>) -> OwnedValue {
    OwnedValue::try_from(of.into()).unwrap()
}

/// Two modems, as the Titan 2's are; the second's device is the "-sim2" one.
/// How many have a SIM.
struct Modems(i32);

#[zbus::interface(name = "org.freedesktop.DBus.ObjectManager")]
impl Modems {
    fn get_managed_objects(&self) -> HashMap<OwnedObjectPath, HashMap<String, Props>> {
        [1, 2]
            .map(|slot| {
                let device = if slot == 1 {
                    "/sys/ccci"
                } else {
                    "/sys/ccci-sim2"
                };
                let modem = HashMap::from([
                    ("Device".to_owned(), value(device)),
                    ("Sim".to_owned(), value(sim_in(slot, self.0))),
                ]);
                let interfaces = HashMap::from([
                    ("org.freedesktop.ModemManager1.Modem".to_owned(), modem),
                    (
                        "org.freedesktop.ModemManager1.Modem.Messaging".to_owned(),
                        Props::new(),
                    ),
                ]);
                (path(&format!("Modem/{slot}")), interfaces)
            })
            .into()
    }
}

fn sim_in(slot: i32, sims: i32) -> OwnedObjectPath {
    if slot <= sims {
        path(&format!("SIM/{slot}"))
    } else {
        OwnedObjectPath::try_from("/").unwrap()
    }
}

struct Modem(i32);

#[zbus::interface(name = "org.freedesktop.ModemManager1.Modem")]
impl Modem {
    #[zbus(property)]
    fn sim(&self) -> OwnedObjectPath {
        path(&format!("SIM/{}", self.0))
    }

    #[zbus(property)]
    fn bearers(&self) -> Vec<OwnedObjectPath> {
        vec![path(&format!("Bearer/{}", self.0))]
    }
}

struct Sim(i32);

#[zbus::interface(name = "org.freedesktop.ModemManager1.Sim")]
impl Sim {
    #[zbus(property)]
    fn operator_identifier(&self) -> String {
        format!("0010{}", self.0)
    }
}

/// A SIM's connection on an APN, which here is the machine's own.
struct Bearer(String);

#[zbus::interface(name = "org.freedesktop.ModemManager1.Bearer")]
impl Bearer {
    #[zbus(property)]
    fn connected(&self) -> bool {
        true
    }

    #[zbus(property)]
    fn interface(&self) -> String {
        "lo".to_owned()
    }

    #[zbus(property)]
    fn properties(&self) -> Props {
        HashMap::from([("apn".to_owned(), value(self.0.clone()))])
    }

    #[zbus(property, name = "Ip4Config")]
    fn ip4_config(&self) -> Props {
        HashMap::from([("address".to_owned(), value("127.0.0.1"))])
    }
}

/// What waits on a SIM's modem.
struct Messaging(Arc<Mutex<Vec<OwnedObjectPath>>>);

#[zbus::interface(name = "org.freedesktop.ModemManager1.Modem.Messaging")]
#[allow(clippy::needless_pass_by_value, reason = "D-Bus arguments")]
impl Messaging {
    fn list(&self) -> Vec<OwnedObjectPath> {
        self.0.lock().unwrap().clone()
    }

    fn delete(&self, path: OwnedObjectPath) {
        self.0.lock().unwrap().retain(|p| *p != path);
    }
}

/// A push from the carrier: it has data and no text.
struct Push(Vec<u8>);

#[zbus::interface(name = "org.freedesktop.ModemManager1.Sms")]
impl Push {
    #[zbus(property)]
    fn state(&self) -> u32 {
        3
    }

    #[zbus(property)]
    fn text(&self) -> String {
        String::new()
    }

    #[zbus(property)]
    fn data(&self) -> Vec<u8> {
        self.0.clone()
    }
}

/// Keeps which units ran.
struct Systemd(Arc<Mutex<Vec<String>>>);

#[zbus::interface(name = "org.freedesktop.systemd1.Manager")]
impl Systemd {
    fn start_unit(&self, name: &str, mode: &str) -> OwnedObjectPath {
        let _ = mode;
        self.0.lock().unwrap().push(format!("+{name}"));
        path("job")
    }

    fn stop_unit(&self, name: &str, mode: &str) -> OwnedObjectPath {
        let _ = mode;
        self.0.lock().unwrap().push(format!("-{name}"));
        path("job")
    }

    fn get_unit(&self, name: &str) -> OwnedObjectPath {
        let _ = name;
        path("unit")
    }
}

struct Unit(&'static str);

#[zbus::interface(name = "org.freedesktop.systemd1.Unit")]
impl Unit {
    #[zbus(property)]
    fn active_state(&self) -> String {
        self.0.to_owned()
    }
}

/// The message on the carrier's side: "Hi" and a picture.
fn waiting() -> Vec<u8> {
    let mut pdu = b"\x8c\x84\x98T1\0\x8d\x92\x89\x18\x80+14155550142/TYPE=PLMN\0".to_vec();
    pdu.extend(b"\x84\xa3\x02");
    pdu.extend(b"\x01\x02\x83Hi");
    pdu.extend(b"\x01\x03\x9eJPG");
    pdu
}

/// What the centre was sent: the request's first line and its body.
type Heard = Arc<Mutex<Vec<(String, Vec<u8>)>>>;

/// The centre: hands the message out, and takes what is posted.
fn centre(heard: Heard) -> u16 {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let mut stream = stream.unwrap();
            let (mut request, mut buffer) = (Vec::new(), [0; 4096]);
            let (asked, body) = loop {
                let length = stream.read(&mut buffer).unwrap();
                request.extend(&buffer[..length]);
                let Some(end) = request.windows(4).position(|w| w == b"\r\n\r\n") else {
                    continue;
                };
                let text = String::from_utf8(request[..end].to_vec()).unwrap();
                let wanted = text
                    .lines()
                    .find_map(|line| line.strip_prefix("Content-Length: "))
                    .map_or(0, |length| length.parse().unwrap());
                if request.len() >= end + 4 + wanted {
                    break (text, request[end + 4..].to_vec());
                }
            };
            let answer = match (asked.starts_with("GET"), body.get(1)) {
                (true, _) => waiting(),
                (false, Some(0x80)) => b"\x8c\x81\x98T\0\x8d\x92\x92\x80".to_vec(),
                (false, _) => Vec::new(),
            };
            let first = asked.lines().next().unwrap().to_owned();
            heard.lock().unwrap().push((first, body));
            write!(
                stream,
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\n\r\n",
                answer.len()
            )
            .unwrap();
            stream.write_all(&answer).unwrap();
        }
    });
    port
}

async fn sms<R: serde::de::DeserializeOwned + zbus::Type>(
    app: &Connection,
    method: &str,
    body: &(impl serde::Serialize + zbus::DynamicType),
) -> R {
    app.call_method(
        Some(BUS),
        "/org/marathonos/Shell/Sms",
        Some("org.marathonos.Shell.Sms1"),
        method,
        body,
    )
    .await
    .unwrap()
    .body()
    .deserialize()
    .unwrap()
}

/// The chat's messages, once `done` with them.
async fn chat(app: &Connection, done: impl Fn(&[Props]) -> bool) -> Vec<Props> {
    let until = Instant::now() + Duration::from_secs(20);
    loop {
        let list: Vec<OwnedValue> = sms(app, "GetMessages", &("+14155550142",)).await;
        let list: Vec<Props> = list
            .into_iter()
            .map(|row| HashMap::try_from(row).unwrap())
            .collect();
        if done(&list) {
            return list;
        }
        assert!(Instant::now() < until, "{list:?}");
        async_io::Timer::after(Duration::from_millis(50)).await;
    }
}

fn text(row: &Props, key: &str) -> String {
    String::try_from(row[key].try_clone().unwrap()).unwrap()
}

fn number(row: &Props, key: &str) -> i32 {
    i32::try_from(row[key].try_clone().unwrap()).unwrap()
}

/// SIM 1 has mobile data. A picture sent to SIM 2 comes by SIM 2 and is
/// answered by it.
#[test]
fn a_picture_comes_and_goes_by_the_sim_of_its_chat() {
    let (Some(mut bus), Some(system)) = (PrivateBus::start(), PrivateBus::start()) else {
        return;
    };
    let home = tempfile::tempdir().unwrap();
    let state = home.path().join(".local/state/marathon");
    std::fs::create_dir_all(&state).unwrap();
    std::fs::write(state.join("sims"), "data=1\ncalls=1\ntexts=1\n").unwrap();
    let heard = Arc::new(Mutex::new(Vec::new()));
    let port = centre(Arc::clone(&heard));
    let apns = home.path().join("apns.xml");
    let row = |sim| {
        format!(
            r#"<apn mcc="001" mnc="0{sim}" apn="apn{sim}" type="mms" mmsc="http://127.0.0.1:{port}/sim{sim}"/>"#
        )
    };
    std::fs::write(&apns, format!("<apns>{}{}</apns>", row(1), row(2))).unwrap();
    let push = [
        b"\x01\x06\x01\xbe\x8c\x82\x98T1\0\x8d\x92\x89\x18\x80+14155550142/TYPE=PLMN\0\x83"
            .as_slice(),
        format!("http://127.0.0.1:{port}/waiting\0").as_bytes(),
    ]
    .concat();

    async_io::block_on(async {
        let _shell = bus.shell(&[]).await.unwrap();
        let units = Arc::new(Mutex::new(Vec::new()));
        let on_modem = [Vec::new(), vec![path("SMS/7")]].map(|list| Arc::new(Mutex::new(list)));
        let mut mm = zbus::connection::Builder::address(system.address.as_str())
            .name("org.freedesktop.ModemManager1")
            .name("org.freedesktop.systemd1")
            .serve_at(MM, Modems(2))
            .serve_at("/org/freedesktop/systemd1", Systemd(Arc::clone(&units)))
            .serve_at(path("unit"), Unit("active"))
            .serve_at(path("SMS/7"), Push(push));
        for (slot, texts) in (1..).zip(&on_modem) {
            mm = mm
                .serve_at(path(&format!("Modem/{slot}")), Modem(slot))
                .serve_at(path(&format!("Modem/{slot}")), Messaging(Arc::clone(texts)))
                .serve_at(path(&format!("SIM/{slot}")), Sim(slot))
                .serve_at(
                    path(&format!("Bearer/{slot}")),
                    Bearer(format!("apn{slot}")),
                );
        }
        let _mm = mm.build().await.unwrap();
        let env = [("MARATHON_APNS_CONF", apns.to_str().unwrap())];
        let exe = env!("CARGO_BIN_EXE_marathon-telephonyd");
        bus.run_with_system_bus(exe, home.path(), BUS, &system.address, &env)
            .await
            .unwrap();
        let app = bus.connect().await.unwrap();

        let got = chat(&app, |list| !list.is_empty()).await;
        assert_eq!(text(&got[0], "text"), "Hi");
        assert_eq!(text(&got[0], "status"), "received");
        assert_eq!(number(&got[0], "sim"), 2);
        // It leaves the modem last, when the carrier knows.
        let until = Instant::now() + Duration::from_secs(10);
        while !on_modem[1].lock().unwrap().is_empty() {
            assert!(Instant::now() < until);
            async_io::Timer::after(Duration::from_millis(50)).await;
        }
        assert!(sms::<bool>(&app, "IsMmsAvailable", &()).await);

        // The answer: no SIM is named, so the chat's.
        let nothing: Vec<(String, String, zbus::OwnedFd)> = Vec::new();
        let to = vec!["+14155550142".to_owned()];
        let id: i32 = sms(&app, "SendMms", &(&to, "Thanks", &nothing)).await;
        let sent = |list: &[Props]| {
            list.iter()
                .any(|m| number(m, "id") == id && text(m, "status") == "sent")
        };
        let list = chat(&app, sent).await;
        assert!(list.iter().all(|m| number(m, "sim") == 2));
        // And one by the SIM picked beside the text.
        let id: i32 = sms(&app, "SendMmsFrom", &(&to, "By the other", &nothing, 1)).await;
        let sent = |list: &[Props]| {
            list.iter().any(|m| {
                (number(m, "id"), number(m, "sim")) == (id, 1) && text(m, "status") == "sent"
            })
        };
        chat(&app, sent).await;

        let requests: Vec<String> = heard.lock().unwrap().iter().map(|h| h.0.clone()).collect();
        assert_eq!(
            requests,
            [
                "GET /waiting HTTP/1.1",
                "POST /sim2 HTTP/1.1",
                "POST /sim2 HTTP/1.1",
                "POST /sim1 HTTP/1.1",
            ]
        );
        // Each had its SIM's connection, and gave it back.
        let up = |sim: &str| format!("+marathon-mms-bearer@{sim}.service");
        let down = |sim: &str| format!("-marathon-mms-bearer@{sim}.service");
        let (second, first) = ("2\\x40apn2", "apn1");
        async_io::Timer::after(Duration::from_millis(300)).await;
        assert_eq!(
            *units.lock().unwrap(),
            [
                up(second),
                down(second),
                up(second),
                down(second),
                up(first),
                down(first)
            ]
        );
    });
}

/// The SIM chosen for all is not in the phone any more, and the network has no
/// connection on the APN of the list for the one that is: the picture goes by
/// its mobile data, whose APN the network named.
#[test]
fn a_picture_goes_by_the_only_sim_and_its_mobile_data() {
    let (Some(mut bus), Some(system)) = (PrivateBus::start(), PrivateBus::start()) else {
        return;
    };
    let home = tempfile::tempdir().unwrap();
    let state = home.path().join(".local/state/marathon");
    std::fs::create_dir_all(&state).unwrap();
    std::fs::write(state.join("sims"), "data=2\ncalls=2\ntexts=2\n").unwrap();
    let heard = Arc::new(Mutex::new(Vec::new()));
    let port = centre(Arc::clone(&heard));
    let apns = home.path().join("apns.xml");
    let row = format!(
        r#"<apn mcc="001" mnc="01" apn="left.long.ago" type="mms" mmsc="http://127.0.0.1:{port}/sim1"/>"#
    );
    std::fs::write(&apns, format!("<apns>{row}</apns>")).unwrap();

    async_io::block_on(async {
        let _shell = bus.shell(&[]).await.unwrap();
        let units = Arc::new(Mutex::new(Vec::new()));
        let texts = || Messaging(Arc::new(Mutex::new(Vec::new())));
        let _mm = zbus::connection::Builder::address(system.address.as_str())
            .name("org.freedesktop.ModemManager1")
            .name("org.freedesktop.systemd1")
            .serve_at(MM, Modems(1))
            .serve_at("/org/freedesktop/systemd1", Systemd(Arc::clone(&units)))
            .serve_at(path("unit"), Unit("failed"))
            .serve_at(path("Modem/1"), Modem(1))
            .serve_at(path("Modem/1"), texts())
            .serve_at(path("Modem/2"), texts())
            .serve_at(path("SIM/1"), Sim(1))
            .serve_at(path("Bearer/1"), Bearer(String::new()))
            .build()
            .await
            .unwrap();
        let env = [("MARATHON_APNS_CONF", apns.to_str().unwrap())];
        let exe = env!("CARGO_BIN_EXE_marathon-telephonyd");
        bus.run_with_system_bus(exe, home.path(), BUS, &system.address, &env)
            .await
            .unwrap();
        let app = bus.connect().await.unwrap();
        let until = Instant::now() + Duration::from_secs(10);
        while !sms::<bool>(&app, "IsMmsAvailable", &()).await {
            assert!(Instant::now() < until);
            async_io::Timer::after(Duration::from_millis(50)).await;
        }

        let nothing: Vec<(String, String, zbus::OwnedFd)> = Vec::new();
        let to = vec!["+14155550142".to_owned()];
        let _: i32 = sms(&app, "SendMms", &(&to, "Hello", &nothing)).await;
        let sent = |list: &[Props]| list.iter().any(|m| text(m, "status") == "sent");
        let list = chat(&app, sent).await;
        assert_eq!(number(&list[0], "sim"), 1);
        assert_eq!(heard.lock().unwrap()[0].0, "POST /sim1 HTTP/1.1");
        assert_eq!(
            units.lock().unwrap()[0],
            "+marathon-mms-bearer@left.long.ago.service"
        );
    });
}
