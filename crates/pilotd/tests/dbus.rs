// SPDX-FileCopyrightText: 2026 Patrick Quinn
// SPDX-License-Identifier: Apache-2.0

//! `org.shipwright.Pilot1` on a private session bus, and the privacy
//! switch followed through a stand-in `org.sailfishos.privacyswitch`
//! service on the same bus.

#![allow(clippy::unwrap_used, clippy::expect_used, reason = "tests")]

mod common;

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use common::{chat_text, chat_tool, jev_reply, FakeHttp, Log, Reply};
use futures_util::StreamExt as _;
use marathon_rt::testing::PrivateBus;
use pilotd::adapters::voice::{SystemdVoice, VOICE_BUS_NAME, VOICE_PATH};
use pilotd::adapters::{AdapterError, VoiceControl as _};
use pilotd::privacy::{SailfishSwitch, SWITCH_BUS_NAME, SWITCH_PATH};
use serde_json::Value;
use zbus::object_server::SignalEmitter;

/// Stand-in for the Sailfish OS privacy switch service.
struct Switch(Arc<AtomicBool>);

#[zbus::interface(name = "org.sailfishos.privacyswitch")]
impl Switch {
    #[zbus(name = "privacyModeActive")]
    fn privacy_mode_active(&self) -> bool {
        self.0.load(Ordering::SeqCst)
    }

    #[zbus(signal, name = "privacyModeActiveChanged")]
    async fn changed(emitter: &SignalEmitter<'_>, active: bool) -> zbus::Result<()>;
}

async fn pilot(conn: &zbus::Connection) -> zbus::Proxy<'static> {
    zbus::Proxy::new(
        conn,
        "org.shipwright.Pilot",
        "/org/shipwright/Pilot",
        "org.shipwright.Pilot1",
    )
    .await
    .unwrap()
}

#[tokio::test]
#[allow(clippy::too_many_lines, reason = "one end-to-end scenario")]
async fn service_round_trip_and_privacy_switch() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    let srv = FakeHttp::start(|req: &common::Seen, _| match req.path.as_str() {
        "/v1/jev" => {
            if req.body["state"]["utterance"]
                .as_str()
                .unwrap_or("")
                .contains("timer")
            {
                Reply::ok(jev_reply(&[("timer", 0.97)], 0.0, 0.0))
            } else {
                Reply::ok(jev_reply(&[("open_ended", 0.9)], 0.9, 0.0))
            }
        }
        "/home/v1/models" => {
            Reply::ok(serde_json::json!({"data": [{"id": "tall"}, {"id": "small"}]}))
        }
        "/home/v1/chat/completions" => Reply::ok(chat_text("ready")),
        _ => Reply::us(chat_text("Helsinki.")),
    })
    .await;
    let dir = tempfile::tempdir().unwrap();
    let log = Arc::new(Log::default());
    let d = Arc::new(common::daemon(&srv.base, &log, Some(dir.path().to_owned())));
    let server = bus.connect().await.unwrap();
    pilotd::daemon::serve_on(&d, &server).await.unwrap();

    // The switch service, released to start with.
    let state = Arc::new(AtomicBool::new(false));
    let switch_conn = bus.connect().await.unwrap();
    switch_conn
        .object_server()
        .at(SWITCH_PATH, Switch(Arc::clone(&state)))
        .await
        .unwrap();
    switch_conn.request_name(SWITCH_BUS_NAME).await.unwrap();
    let sw = Arc::new(SailfishSwitch {
        conn: server.clone(),
    });
    tokio::spawn(Arc::clone(&d).follow_switch(sw, Some(server.clone())));

    let client = bus.connect().await.unwrap();
    let p = pilot(&client).await;
    let mut finished = p.receive_signal("TurnFinished").await.unwrap();
    // The first-run choice: nothing goes to the cloud before it.
    let () = p.call("SetConsent", &("text_qa", true)).await.unwrap();

    let json: String = p
        .call("Ask", &("set a timer for 3 minutes, starting now", false))
        .await
        .unwrap();
    let r: Value = serde_json::from_str(&json).unwrap();
    assert_eq!(r["route"], "handler");
    assert_eq!(r["cards"][0]["kind"], "timer");
    assert_eq!(r["cards"][0]["text"], "Timer set for 3 minutes.");
    assert_eq!(r["cards"][0]["seconds"], 180);
    assert_eq!(r["via"], "phone");
    let sig = tokio::time::timeout(Duration::from_secs(2), finished.next())
        .await
        .unwrap()
        .unwrap();
    let body: String = sig.body().deserialize().unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(&body).unwrap()["turn"],
        r["turn"]
    );
    let last: String = p.get_property("LastResponse").await.unwrap();
    assert_eq!(last, "Timer set for 3 minutes.");

    // A transcribed question needs the spoken-questions consent.
    p.call::<_, _, ()>("SetConsent", &("voice_cloud", true))
        .await
        .unwrap();
    let json: String = p.call("Ask", &("capital of Finland?", true)).await.unwrap();
    let r: Value = serde_json::from_str(&json).unwrap();
    assert_eq!(r["cards"][0]["text"], "Helsinki.");
    assert_eq!(r["spoken"], true);

    // Settings: defaults, a change persisted to disk, bad names refused.
    let s: Value =
        serde_json::from_str(&p.call::<_, _, String>("Settings", &()).await.unwrap()).unwrap();
    assert_eq!(s["consent"]["text_qa"], true);
    assert_eq!(s["consent"]["vision"], false);

    // Cosgrove's own server: none, then one that is set up and tried; its
    // key is never read back, and goes with the server it was for.
    let of = |s: &str| serde_json::from_str::<Value>(s).unwrap();
    assert_eq!(s["cosgrove"]["problem"], "no_provider");
    let check: String = p.call("CheckServer", &()).await.unwrap();
    assert_eq!(of(&check)["error"], "no_provider");
    let mut server = serde_json::json!({
        "provider": "custom", "address": format!("{}/home/v1", srv.base),
        "model": "", "local_only": true, "name": "Jeeves", "key": "secret"});
    let () = p.call("SetServer", &(server.to_string(),)).await.unwrap();
    let check: String = p.call("CheckServer", &()).await.unwrap();
    assert_eq!(of(&check)["models"], serde_json::json!(["small", "tall"]));
    assert_eq!(of(&check)["error"], "no_model");
    server["model"] = "tall".into();
    server.as_object_mut().unwrap().remove("key");
    let () = p.call("SetServer", &(server.to_string(),)).await.unwrap();
    let check: String = p.call("CheckServer", &()).await.unwrap();
    assert_eq!(of(&check)["ok"], true);
    let now: String = p.call("Settings", &()).await.unwrap();
    assert!(!now.contains("secret"));
    assert_eq!(of(&now)["cosgrove"]["has_key"], true);
    assert_eq!(of(&now)["cosgrove"]["name"], "Jeeves");
    server["address"] = "https://example.com".into();
    let () = p.call("SetServer", &(server.to_string(),)).await.unwrap();
    let now: String = p.call("Settings", &()).await.unwrap();
    assert_eq!(of(&now)["cosgrove"]["has_key"], false);
    assert_eq!(of(&now)["cosgrove"]["problem"], "local_only");
    assert_eq!(s["backends"], serde_json::json!(["lighthouse", "standard"]));
    p.call::<_, _, ()>("SetConsent", &("vision", true))
        .await
        .unwrap();
    assert!(p
        .call::<_, _, ()>("SetConsent", &("everything", true))
        .await
        .is_err());
    p.call::<_, _, ()>("SetBackend", &("lighthouse",))
        .await
        .unwrap();
    assert!(p
        .call::<_, _, ()>("SetBackend", &("nowhere",))
        .await
        .is_err());
    let saved: Value =
        serde_json::from_slice(&std::fs::read(dir.path().join("settings.json")).unwrap()).unwrap();
    assert_eq!(saved["consent"]["vision"], true);
    assert_eq!(saved["backend"], "lighthouse");
    p.call::<_, _, ()>("SetBackend", &("standard",))
        .await
        .unwrap();

    // Egress log and export.
    let eg: Value =
        serde_json::from_str(&p.call::<_, _, String>("EgressLog", &(0u32,)).await.unwrap())
            .unwrap();
    let providers: Vec<&str> = eg
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["provider"].as_str().unwrap())
        .collect();
    assert_eq!(
        providers,
        ["127.0.0.1", "127.0.0.1", "127.0.0.1", "groq", "jev", "jev"]
    );
    let ex: Value =
        serde_json::from_str(&p.call::<_, _, String>("Export", &()).await.unwrap()).unwrap();
    assert_eq!(ex["format"], "shoal-pilot-export/1");
    assert_eq!(ex["decisions"].as_array().unwrap().len(), 2);
    assert!(
        !ex.to_string().contains("Finland"),
        "no utterances in the export"
    );

    // Privacy switch engaged through the Sailfish service: offline, voice
    // stopped, property signalled, nothing leaves the device.
    assert!(!p.get_property::<bool>("Offline").await.unwrap());
    let mut offline_changes = p.receive_property_changed::<bool>("Offline").await;
    state.store(true, Ordering::SeqCst);
    Switch::changed(
        &SignalEmitter::new(&switch_conn, SWITCH_PATH).unwrap(),
        true,
    )
    .await
    .unwrap();
    // The stream may first yield the cached value; wait for `true`.
    tokio::time::timeout(Duration::from_secs(2), async {
        while let Some(ch) = offline_changes.next().await {
            if ch.get().await.unwrap() {
                return;
            }
        }
    })
    .await
    .expect("Offline changed to true");
    assert!(log.all().contains(&"voice stopped".to_owned()));
    let before = srv.seen.lock().unwrap().len();
    let json: String = p.call("Ask", &("capital of Sweden?", false)).await.unwrap();
    assert_eq!(
        serde_json::from_str::<Value>(&json).unwrap()["cards"][0]["kind"],
        "offline"
    );
    assert_eq!(srv.seen.lock().unwrap().len(), before);

    // Wipe empties both logs and the cover text.
    p.call::<_, _, ()>("Wipe", &()).await.unwrap();
    let eg: String = p.call("EgressLog", &(0u32,)).await.unwrap();
    assert_eq!(eg, "[]");
    assert_eq!(p.get_property::<String>("LastResponse").await.unwrap(), "");
}

/// A confirmation card is answered only by the connection whose turn made
/// it: another process of the person's, watching `TurnFinished` for card
/// ids, cannot say yes to a call on their behalf.
#[tokio::test]
async fn only_the_asking_app_can_answer_its_card() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    let srv = FakeHttp::start(|req: &common::Seen, _| match req.path.as_str() {
        "/v1/jev" => Reply::ok(jev_reply(&[("call", 0.95)], 0.1, 0.1)),
        _ => Reply::us(common::chat_tool("call_dial", r#"{"number": "112"}"#)),
    })
    .await;
    let log = Arc::new(Log::default());
    let d = Arc::new(common::daemon(&srv.base, &log, None));
    let server = bus.connect().await.unwrap();
    pilotd::daemon::serve_on(&d, &server).await.unwrap();
    let app = bus.connect().await.unwrap();
    let other = bus.connect().await.unwrap();
    let p = pilot(&app).await;
    let () = p.call("SetConsent", &("text_qa", true)).await.unwrap();
    let json: String = p.call("Ask", &("call 112", false)).await.unwrap();
    let r: Value = serde_json::from_str(&json).unwrap();
    let id = r["cards"][0]["id"]
        .as_str()
        .expect("a confirmation card")
        .to_owned();
    // Another connection, with the id from the broadcast: refused.
    let refused: zbus::Result<String> = pilot(&other)
        .await
        .call("Confirm", &(id.as_str(), true))
        .await;
    assert!(
        matches!(&refused, Err(zbus::Error::FDO(error)) if matches!(error.as_ref(), zbus::fdo::Error::AccessDenied(_))),
        "{refused:?}"
    );
    assert!(
        !log.all().iter().any(|l| l.starts_with("dial")),
        "nothing was called"
    );
    // The app that asked: done.
    let _: String = p.call("Confirm", &(id.as_str(), true)).await.unwrap();
    assert!(log.all().iter().any(|l| l.starts_with("dial 112")));
}

fn denied<T: std::fmt::Debug>(r: &zbus::Result<T>) -> bool {
    matches!(r, Err(zbus::Error::FDO(error)) if matches!(error.as_ref(), zbus::fdo::Error::AccessDenied(_)))
}

/// On Marathon a process that is neither the Pilot app nor the shell is
/// refused: it cannot ask (and so say yes to a card of its own), read what
/// Pilot remembers or wipe it. The shell, the process that owns
/// `org.marathonos.Shell`, is answered.
#[tokio::test]
async fn on_marathon_only_pilot_and_the_shell_may_call() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    let srv =
        FakeHttp::start(|_: &common::Seen, _| Reply::ok(jev_reply(&[("timer", 0.97)], 0.0, 0.0)))
            .await;
    let log = Arc::new(Log::default());
    let mut d = common::daemon(&srv.base, &log, None);
    d.callers = Arc::new(pilotd::callers::Callers::new(
        pilotd::callers::Policy::Marathon,
    ));
    let d = Arc::new(d);
    let server = bus.connect().await.unwrap();
    pilotd::daemon::serve_on(&d, &server).await.unwrap();

    let app = bus.connect().await.unwrap();
    let p = pilot(&app).await;
    let asked: zbus::Result<String> = p
        .call("Ask", &("set a timer for 3 minutes, starting now", false))
        .await;
    assert!(denied(&asked), "{asked:?}");
    let memories: zbus::Result<String> = p.call("Memories", &()).await;
    assert!(denied(&memories), "{memories:?}");
    let wiped: zbus::Result<()> = p.call("Wipe", &()).await;
    assert!(denied(&wiped), "{wiped:?}");
    assert!(!log.all().iter().any(|l| l.starts_with("timer")));

    let shell = bus.connect().await.unwrap();
    shell.request_name("org.marathonos.Shell").await.unwrap();
    let json: String = pilot(&shell)
        .await
        .call("Ask", &("set a timer for 3 minutes, starting now", false))
        .await
        .unwrap();
    let r: Value = serde_json::from_str(&json).unwrap();
    assert_eq!(r["cards"][0]["kind"], "timer");
}

/// The shell's `Navigation1`: records what it was asked to start.
struct Navigation(Arc<std::sync::Mutex<Vec<String>>>);

#[zbus::interface(name = "org.marathonos.Shell.Navigation1")]
impl Navigation {
    #[allow(clippy::needless_pass_by_value, reason = "a D-Bus method")]
    fn start_app_in_background(&self, app_id: String) -> bool {
        self.0.lock().unwrap().push(app_id);
        true
    }
}

/// Summoned, a frozen Pilot would never see `SheetRequested`: the shell
/// wakes it (`StartAppInBackground` thaws a running app) before the signal.
#[tokio::test]
async fn summoning_wakes_pilot_before_asking_for_the_sheet() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    let srv = FakeHttp::start(|_: &common::Seen, _| Reply::ok(Value::Null)).await;
    let mut d = common::daemon(&srv.base, &Arc::new(Log::default()), None);
    d.callers = Arc::new(pilotd::callers::Callers::new(
        pilotd::callers::Policy::Marathon,
    ));
    let d = Arc::new(d);
    let server = bus.connect().await.unwrap();
    pilotd::daemon::serve_on(&d, &server).await.unwrap();

    let started: Arc<std::sync::Mutex<Vec<String>>> = Arc::default();
    let shell = bus.connect().await.unwrap();
    shell
        .object_server()
        .at(
            "/org/marathonos/Shell/Navigation",
            Navigation(Arc::clone(&started)),
        )
        .await
        .unwrap();
    shell.request_name("org.marathonos.Shell").await.unwrap();

    let p = pilot(&shell).await;
    let mut requested = p.receive_property_changed::<u32>("SheetRequested").await;
    let () = p.call("ShowSheet", &()).await.unwrap();
    tokio::time::timeout(Duration::from_secs(2), async {
        while let Some(ch) = requested.next().await {
            if ch.get().await.unwrap() == 1 {
                return;
            }
        }
    })
    .await
    .expect("SheetRequested changed");
    assert_eq!(*started.lock().unwrap(), ["shoal-pilot"]);
}

#[tokio::test]
async fn stop_ends_the_turn_in_flight() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    // A model that takes half a minute to answer.
    let srv = FakeHttp::start(|req: &common::Seen, _| match req.path.as_str() {
        "/v1/jev" => Reply::ok(jev_reply(&[("open_ended", 0.9)], 0.9, 0.0)),
        _ => Reply {
            delay: Duration::from_secs(30),
            ..Reply::us(chat_text("Too late."))
        },
    })
    .await;
    let log = Arc::new(Log::default());
    let d = Arc::new(common::daemon(&srv.base, &log, None));
    let server = bus.connect().await.unwrap();
    pilotd::daemon::serve_on(&d, &server).await.unwrap();
    let client = bus.connect().await.unwrap();
    let p = pilot(&client).await;
    let () = p.call("SetConsent", &("text_qa", true)).await.unwrap();

    let asking = p.clone();
    let asked = tokio::spawn(async move {
        let started = std::time::Instant::now();
        let json: String = asking
            .call("Ask", &("why is the sky blue?", false))
            .await
            .unwrap();
        (json, started.elapsed())
    });
    tokio::time::sleep(Duration::from_secs(1)).await;
    let () = p.call("Stop", &()).await.unwrap();
    let (json, took) = tokio::time::timeout(Duration::from_secs(5), asked)
        .await
        .expect("Ask came back")
        .unwrap();
    let r: Value = serde_json::from_str(&json).unwrap();
    assert_eq!(r["route"], "stopped", "{r}");
    assert_eq!(r["cards"][0]["text"], "Stopped.");
    assert!(took < Duration::from_secs(5), "{took:?}");
}

/// Stand-in for pilot-voice: listens until `Finish`, or has no model.
#[derive(Default)]
struct Ears {
    model: bool,
    finished: tokio::sync::Notify,
}

#[zbus::interface(name = "org.shipwright.Pilot.Voice1")]
impl Ears {
    async fn listen_held(&self) -> zbus::fdo::Result<String> {
        if !self.model {
            return Err(zbus::fdo::Error::Failed(
                "NoModel: speech recognition is not downloaded".into(),
            ));
        }
        // A `Finish` before it listens is lost, as in pilot-voice.
        self.finished.notified().await;
        Ok(r#"{"text":"hello"}"#.into())
    }

    fn finish(&self) {
        self.finished.notify_waiters();
    }

    #[zbus(signal)]
    async fn level(emitter: &SignalEmitter<'_>, level: f64) -> zbus::Result<()>;
}

async fn ears(bus: &PrivateBus, model: bool) -> (zbus::Connection, SystemdVoice) {
    let service = bus.connect().await.unwrap();
    let ears = Ears {
        model,
        ..Ears::default()
    };
    service.object_server().at(VOICE_PATH, ears).await.unwrap();
    service.request_name(VOICE_BUS_NAME).await.unwrap();
    let voice = SystemdVoice {
        session: bus.connect().await.unwrap(),
        unit: "shoal-pilot-voice.service".into(),
        released: AtomicBool::default(),
    };
    (service, voice)
}

/// The daemon looks at how the failure begins to offer the download.
#[tokio::test]
async fn a_missing_speech_model_is_told_as_such() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    let (_service, voice) = ears(&bus, false).await;
    voice.hold();
    let heard = voice.listen_held(&|_, _| {}).await;
    assert!(
        matches!(&heard, Err(AdapterError::Failed(why)) if why.starts_with("NoModel")),
        "{heard:?}"
    );
}

/// Let go before pilot-voice listens: it does not go on listening.
#[tokio::test]
async fn a_key_let_go_early_ends_the_listening() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    let (_service, voice) = ears(&bus, true).await;
    voice.hold();
    voice.finish().await.unwrap();
    let heard = tokio::time::timeout(Duration::from_secs(5), voice.listen_held(&|_, _| {})).await;
    assert_eq!(heard.expect("still listening").unwrap(), "hello");
}

/// Stand-in for marathon-weatherd: 5 °C in Albany, where the phone is, and
/// anywhere asked for.
struct Sky {
    here: bool,
    searched: Arc<std::sync::Mutex<Vec<String>>>,
}

#[zbus::interface(name = "org.marathonos.Weather1")]
impl Sky {
    #[zbus(property)]
    fn forecast(&self) -> String {
        if self.here {
            serde_json::json!({
                "location": {"name": "Albany"},
                "current": {"temperature": 5.0, "symbol": "cloudy"}
            })
            .to_string()
        } else {
            String::new()
        }
    }

    fn search(&self, query: &str) -> String {
        self.searched.lock().unwrap().push(query.to_owned());
        serde_json::json!([{"name": query, "latitude": 1.0, "longitude": 2.0}]).to_string()
    }

    #[allow(clippy::unused_self, reason = "a D-Bus method")]
    fn forecast_at(&self, latitude: f64, longitude: f64) -> String {
        assert_eq!((latitude, longitude), (1.0, 2.0));
        r#"{"current": {"temperature": 5.0, "symbol": "cloudy"}}"#.into()
    }
}

/// The weather is for where the phone is unless a town is named: plain
/// questions are answered with no model, and a town the model makes up
/// ("London", in New York) is left out.
#[tokio::test]
async fn the_weather_is_for_here_unless_a_town_is_named() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    let srv = FakeHttp::start(|req: &common::Seen, i| match req.path.as_str() {
        "/v1/jev" => Reply::ok(jev_reply(&[("weather", 0.9)], 0.1, 0.1)),
        _ if i == 0 => Reply::stamped(
            chat_tool("weather_forecast", r#"{"place": "London"}"#),
            "device",
        ),
        _ => Reply::stamped(chat_text("Cold."), "device"),
    })
    .await;
    let searched = Arc::default();
    let service = bus.connect().await.unwrap();
    let sky = Sky {
        here: true,
        searched: Arc::clone(&searched),
    };
    service
        .object_server()
        .at("/org/marathonos/Weather", sky)
        .await
        .unwrap();
    service
        .request_name("org.marathonos.Weather")
        .await
        .unwrap();
    let session = bus.connect().await.unwrap();
    let d = common::phone_model_daemon_on(&srv.base, &Arc::new(Log::default()), Some(session));
    let ask = async |text: &str| {
        let r = d.pipeline.ask(text, false).await;
        serde_json::to_value(r.cards.last().unwrap()).unwrap()["text"]
            .as_str()
            .unwrap()
            .to_owned()
    };

    assert!(ask("What's the weather?").await.starts_with("Albany: "));
    let there = ask("what's the weather in Boston").await;
    assert!(there.starts_with("Boston: "), "{there}");
    assert!(srv.seen("/v1/llm/chat/completions").is_empty(), "no model");
    assert_eq!(*searched.lock().unwrap(), ["Boston"]);

    let guessed = ask("should I wear something warm to go out").await;
    assert!(guessed.starts_with("Albany: "), "{guessed}");
    assert_eq!(*searched.lock().unwrap(), ["Boston"], "no London");

    let place = service
        .object_server()
        .interface::<_, Sky>("/org/marathonos/Weather")
        .await
        .unwrap();
    place.get_mut().await.here = false;
    let unknown = ask("What's the weather?").await;
    assert!(
        unknown.starts_with("I don't know where you are"),
        "{unknown}"
    );
}

struct Feeds(Arc<std::sync::Mutex<Vec<String>>>);

#[zbus::interface(name = "org.sableos.News1")]
impl Feeds {
    #[allow(clippy::unwrap_in_result, reason = "tests")]
    fn headlines(&self, about: &str, most: u32, online: bool) -> zbus::fdo::Result<String> {
        if about == "outage" {
            return Err(zbus::fdo::Error::Failed("no feed could be read".into()));
        }
        self.0
            .lock()
            .unwrap()
            .push(format!("{about}|{most}|{online}"));
        let all = if about == "chess" {
            serde_json::json!([])
        } else {
            serde_json::json!([
                {"title": "Snow in Albany", "url": "https://one.example/1", "about": "",
                 "source": "One", "date": 5},
                {"title": "Who is it?", "url": "https://two.example/2", "about": "",
                 "source": "Two", "date": 0}])
        };
        Ok(serde_json::json!({"fetched": 9, "headlines": all}).to_string())
    }
}

/// The news is the headlines of the person's feeds, with no model; about
/// something they do not have, the web is searched as before.
#[tokio::test]
async fn the_news_comes_from_the_persons_feeds() {
    let Some(bus) = PrivateBus::start() else {
        return;
    };
    let srv = FakeHttp::start(|req: &common::Seen, _| match req.path.as_str() {
        "/v1/jev" => {
            let mut said = jev_reply(&[("open_ended", 0.9)], 0.9, 0.1);
            said["answers"]["needs_web"]["noul"] = 0.95.into();
            Reply::ok(said)
        }
        "/v1/search" => Reply::ok(serde_json::json!({"items": [
            {"title": "Chess today", "url": "https://chess.example/", "description": "A draw."}]})),
        _ => Reply::stamped(chat_text("It was a draw."), "device"),
    })
    .await;
    let asked = Arc::default();
    let service = bus.connect().await.unwrap();
    service
        .object_server()
        .at("/org/sableos/News", Feeds(Arc::clone(&asked)))
        .await
        .unwrap();
    service.request_name("org.sableos.News").await.unwrap();
    let session = bus.connect().await.unwrap();
    let d = common::phone_model_daemon_on(&srv.base, &Arc::new(Log::default()), Some(session));

    let r = d.pipeline.ask("What's in the news?", false).await;
    assert_eq!((r.route.as_str(), r.via.as_str()), ("handler", "feeds"));
    let card = serde_json::to_value(&r.cards[0]).unwrap();
    assert_eq!(card["kind"], "news");
    assert_eq!(card["text"], "One: Snow in Albany.\nTwo: Who is it?");
    assert_eq!(card["items"][0]["url"], "https://one.example/1");
    assert_eq!(card["items"][0]["at"], 5);
    assert!(srv.seen("/v1/jev").is_empty(), "no router, no model");

    let r = d.pipeline.ask("news about chess", false).await;
    assert_eq!(r.headline(), "It was a draw.");
    assert_eq!(srv.seen("/v1/search").len(), 1);
    assert_eq!(*asked.lock().unwrap(), ["|5|true", "chess|5|true"]);

    // Spoken questions may not leave the phone unless switched on: the
    // feeds learn nothing of one, so they are read either way.
    d.live.lock().unwrap().consent.voice_cloud = false;
    let r = d
        .pipeline
        .ask("Give me today's news headlines.", true)
        .await;
    assert_eq!(r.via, "feeds", "{:?}", r.cards);
    let r = d.pipeline.ask("news about chess", true).await;
    assert!(r.headline().starts_with("There is nothing about chess"));
    assert_eq!(srv.seen("/v1/search").len(), 1, "no search");
    let r = d.pipeline.ask("news about outage", false).await;
    assert!(r.headline().starts_with("I couldn't read your news feeds"));
    assert!(asked.lock().unwrap().contains(&"chess|5|true".to_owned()));
}
