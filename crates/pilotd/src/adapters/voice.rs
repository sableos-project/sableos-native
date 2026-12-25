// SPDX-FileCopyrightText: 2026 Patrick Quinn
// SPDX-License-Identifier: Apache-2.0

//! The speech processes (shoal/pilot/voice): `pilot-voice` on the session
//! bus (`org.shipwright.Pilot.Voice`, D-Bus activated through
//! `shoal-pilot-voice.service`) and `pilot-tts` on its Unix socket
//! (`$XDG_RUNTIME_DIR/shoal-pilot/tts.sock`, socket activated). Stopping
//! the voice unit through the systemd user manager closes the microphone
//! when the privacy switch engages (spec section 8.3).

use std::io::Write as _;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;
use std::time::Duration;

use async_trait::async_trait;

use super::{AdapterError, Speech, VoiceControl};

pub const VOICE_UNIT: &str = "shoal-pilot-voice.service";
pub const VOICE_BUS_NAME: &str = "org.shipwright.Pilot.Voice";
pub const VOICE_PATH: &str = "/org/shipwright/Pilot/Voice";
pub const VOICE_INTERFACE: &str = "org.shipwright.Pilot.Voice1";

pub struct SystemdVoice {
    pub session: zbus::Connection,
    pub unit: String,
    /// The key held to talk was let go.
    pub released: AtomicBool,
}

#[async_trait]
impl VoiceControl for SystemdVoice {
    async fn listen(&self) -> Result<String, AdapterError> {
        self.listen_reporting(&|_, _| {}).await
    }

    async fn listen_reporting(
        &self,
        report: &(dyn Fn(&str, f64) + Send + Sync),
    ) -> Result<String, AdapterError> {
        self.hear("Listen", report).await
    }

    async fn listen_held(
        &self,
        report: &(dyn Fn(&str, f64) + Send + Sync),
    ) -> Result<String, AdapterError> {
        self.hear("ListenHeld", report).await
    }

    async fn expect(&self, names: &[String]) -> Result<(), AdapterError> {
        let p =
            zbus::Proxy::new(&self.session, VOICE_BUS_NAME, VOICE_PATH, VOICE_INTERFACE).await?;
        Ok(p.call::<_, _, ()>("Expect", &(names,)).await?)
    }

    fn hold(&self) {
        self.released.store(false, Ordering::SeqCst);
    }

    async fn finish(&self) -> Result<(), AdapterError> {
        self.released.store(true, Ordering::SeqCst);
        self.running("Finish").await
    }

    async fn download(&self) -> Result<(), AdapterError> {
        let p =
            zbus::Proxy::new(&self.session, VOICE_BUS_NAME, VOICE_PATH, VOICE_INTERFACE).await?;
        Ok(p.call::<_, _, ()>("Download", &()).await?)
    }

    async fn model(&self) -> String {
        match zbus::Proxy::new(&self.session, VOICE_BUS_NAME, VOICE_PATH, VOICE_INTERFACE).await {
            Ok(p) => p.get_property("Model").await.unwrap_or_default(),
            Err(_) => String::new(),
        }
    }

    async fn stop(&self) -> Result<(), AdapterError> {
        let stopped = self
            .session
            .call_method(
                Some("org.freedesktop.systemd1"),
                "/org/freedesktop/systemd1",
                Some("org.freedesktop.systemd1.Manager"),
                "StopUnit",
                &(self.unit.as_str(), "replace"),
            )
            .await;
        match stopped {
            Ok(_) => Ok(()),
            // The unit is not loaded, so pilot-voice is not running.
            Err(zbus::Error::MethodError(name, _, _))
                if name.as_str() == "org.freedesktop.systemd1.NoSuchUnit" =>
            {
                Ok(())
            }
            // No systemd user manager on this bus: the bus itself starts
            // pilot-voice. Cancel a running one (which closes the
            // microphone); one that is not running has nothing to stop,
            // and must not be activated by asking it.
            Err(zbus::Error::FDO(error))
                if matches!(*error, zbus::fdo::Error::ServiceUnknown(_)) =>
            {
                self.cancel_running().await
            }
            Err(e) => Err(e.into()),
        }
    }

    /// pilot-voice can be started (its D-Bus service is installed) or runs.
    async fn available(&self) -> bool {
        let Ok(bus) = zbus::fdo::DBusProxy::new(&self.session).await else {
            return false;
        };
        if bus
            .list_activatable_names()
            .await
            .is_ok_and(|names| names.iter().any(|n| n.as_str() == VOICE_BUS_NAME))
        {
            return true;
        }
        match zbus::names::BusName::try_from(VOICE_BUS_NAME) {
            Ok(name) => bus.name_has_owner(name).await.unwrap_or(false),
            Err(_) => false,
        }
    }
}

/// Why nothing was heard, in pilot-voice's own words: what it says first
/// (`NoModel`, `NoCpu`) decides what the person is told, so the D-Bus error's
/// name does not stay in front of it.
fn not_heard(e: zbus::Error) -> AdapterError {
    use zbus::DBusError as _;
    match e {
        zbus::Error::MethodError(_, Some(msg), _) => AdapterError::Failed(msg),
        zbus::Error::FDO(error) => match *error {
            zbus::fdo::Error::ServiceUnknown(_) => {
                AdapterError::Unavailable("voice recognition (pilot-voice)".into())
            }
            ref other => AdapterError::Failed(
                other
                    .description()
                    .map_or_else(|| other.to_string(), str::to_owned),
            ),
        },
        other => AdapterError::Failed(other.to_string()),
    }
}

impl SystemdVoice {
    /// One `method` of pilot-voice's, `Listen` or `ListenHeld`.
    async fn hear<'s>(
        &self,
        method: &str,
        report: &(dyn Fn(&'s str, f64) + Send + Sync),
    ) -> Result<String, AdapterError> {
        use futures_util::StreamExt as _;
        let p =
            zbus::Proxy::new(&self.session, VOICE_BUS_NAME, VOICE_PATH, VOICE_INTERFACE).await?;
        // pilot-voice's Level signal and State changes while it works.
        let mut levels = p.receive_signal("Level").await?;
        let mut states = p.receive_property_changed::<String>("State").await;
        report("listening", 0.0);
        let call = p.call::<_, _, String>(method, &());
        tokio::pin!(call);
        // A key let go while pilot-voice was still starting: `Finish` had
        // nobody to go to, and the microphone would have stayed open. It is
        // told again until it no longer listens.
        let held = method == "ListenHeld";
        let mut reading = false;
        let mut again = tokio::time::interval(Duration::from_millis(100));
        again.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
        let answered = loop {
            tokio::select! {
                r = &mut call => break r,
                _ = again.tick(), if held && !reading => {
                    if self.released.load(Ordering::SeqCst) {
                        self.running("Finish").await.ok();
                    }
                }
                Some(m) = levels.next() => {
                    if let Ok(l) = m.body().deserialize::<f64>() {
                        report("level", l);
                    }
                }
                Some(c) = states.next() => {
                    if let Ok(s) = c.get().await {
                        if s == "transcribing" {
                            reading = true;
                            report("transcribing", 0.0);
                        }
                    }
                }
            }
        };
        let json: String = answered.map_err(not_heard)?;
        let v: serde_json::Value =
            serde_json::from_str(&json).map_err(|e| AdapterError::Failed(e.to_string()))?;
        Ok(v.get("text")
            .and_then(serde_json::Value::as_str)
            .unwrap_or("")
            .to_owned())
    }

    async fn cancel_running(&self) -> Result<(), AdapterError> {
        self.running("Cancel").await
    }

    /// Calls `method` of a running pilot-voice; one that is not running has
    /// nothing to end and is not started for it.
    async fn running(&self, method: &str) -> Result<(), AdapterError> {
        let bus = zbus::fdo::DBusProxy::new(&self.session).await?;
        let name = zbus::names::BusName::try_from(VOICE_BUS_NAME)
            .map_err(|e| AdapterError::Failed(e.to_string()))?;
        if !bus.name_has_owner(name).await? {
            return Ok(());
        }
        let p =
            zbus::Proxy::new(&self.session, VOICE_BUS_NAME, VOICE_PATH, VOICE_INTERFACE).await?;
        p.call_method(method, &()).await?;
        Ok(())
    }
}

/// `pilot-tts` over its socket. Each request is one JSON line written from
/// a short-lived thread, so a slow or missing speaker never delays a turn.
pub struct TtsSocket {
    pub path: PathBuf,
    /// Utterances sent and not yet answered. A stop with none in flight is
    /// not sent: connecting would socket-activate `pilot-tts` (and load a
    /// voice) only to tell it to stop saying nothing.
    speaking: Arc<AtomicUsize>,
}

impl TtsSocket {
    pub fn new(path: PathBuf) -> TtsSocket {
        TtsSocket {
            path,
            speaking: Arc::default(),
        }
    }

    pub fn default_path() -> Option<PathBuf> {
        std::env::var_os("XDG_RUNTIME_DIR")
            .filter(|v| !v.is_empty())
            .map(|d| PathBuf::from(d).join("shoal-pilot/tts.sock"))
    }

    /// Whether an utterance is in flight.
    pub fn speaking(&self) -> bool {
        self.speaking.load(Ordering::SeqCst) > 0
    }

    fn send(&self, line: String, utterance: bool) {
        let path = self.path.clone();
        let speaking = utterance.then(|| {
            self.speaking.fetch_add(1, Ordering::SeqCst);
            Arc::clone(&self.speaking)
        });
        std::thread::Builder::new()
            .name("pilot-tts-client".into())
            .spawn(move || {
                match std::os::unix::net::UnixStream::connect(&path) {
                    Ok(mut s) => {
                        s.set_write_timeout(Some(Duration::from_secs(2))).ok();
                        if let Err(e) = writeln!(s, "{line}") {
                            log::debug!("pilot-tts: {e}");
                        }
                        // Wait for the reply so the speaker is not cut off
                        // by the connection closing.
                        s.set_read_timeout(Some(Duration::from_secs(60))).ok();
                        let mut buf = [0u8; 256];
                        std::io::Read::read(&mut s, &mut buf).ok();
                    }
                    Err(e) => log::debug!("pilot-tts not reachable: {e}"),
                }
                if let Some(speaking) = speaking {
                    speaking.fetch_sub(1, Ordering::SeqCst);
                }
            })
            .ok();
    }
}

impl Speech for TtsSocket {
    fn say(&self, text: &str) {
        self.send(serde_json::json!({ "text": text }).to_string(), true);
    }

    fn stop(&self) {
        if !self.speaking() {
            return;
        }
        self.send(serde_json::json!({ "stop": true }).to_string(), false);
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use std::io::{BufRead as _, BufReader};

    /// The reason comes first, where the daemon looks for it.
    #[test]
    fn a_failure_is_in_pilot_voices_words() {
        let error = zbus::Error::FDO(Box::new(zbus::fdo::Error::Failed("NoModel: none".into())));
        assert!(matches!(not_heard(error), AdapterError::Failed(why) if why == "NoModel: none"));
    }

    #[test]
    fn a_missing_service_is_unavailable() {
        let gone = zbus::Error::FDO(Box::new(zbus::fdo::Error::ServiceUnknown("gone".into())));
        assert!(matches!(not_heard(gone), AdapterError::Unavailable(_)));
    }

    #[test]
    fn tts_socket_sends_json_lines() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("tts.sock");
        let listener = std::os::unix::net::UnixListener::bind(&path).unwrap();
        let tts = TtsSocket::new(path);
        tts.say("Timer set.");
        let (stream, _) = listener.accept().unwrap();
        let mut w = stream.try_clone().unwrap();
        let mut line = String::new();
        BufReader::new(stream).read_line(&mut line).unwrap();
        assert_eq!(line.trim(), r#"{"text":"Timer set."}"#);
        assert!(tts.speaking());
        // A stop while it speaks gets through.
        tts.stop();
        let (stop, _) = listener.accept().unwrap();
        let mut line = String::new();
        BufReader::new(stop).read_line(&mut line).unwrap();
        assert_eq!(line.trim(), r#"{"stop":true}"#);
        writeln!(w, r#"{{"ok":true}}"#).unwrap();
        for _ in 0..200 {
            if !tts.speaking() {
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        assert!(!tts.speaking());
    }

    #[test]
    fn a_stop_with_nothing_spoken_never_connects() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("tts.sock");
        let listener = std::os::unix::net::UnixListener::bind(&path).unwrap();
        listener.set_nonblocking(true).unwrap();
        let tts = TtsSocket::new(path);
        tts.stop();
        std::thread::sleep(Duration::from_millis(200));
        // A connection here is what would socket-activate pilot-tts.
        assert!(listener.accept().is_err(), "stop connected to the socket");
    }
}
