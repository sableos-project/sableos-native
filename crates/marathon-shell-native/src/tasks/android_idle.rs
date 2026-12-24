//! Android ends once none of its apps is in use.
//!
//! Android keeps a gigabyte or more in memory for as long as it runs. Unless
//! the owner keeps it running (Settings, Android apps), it is stopped ten
//! minutes after its last window went and its last sound ended; the next
//! Android app opened starts it again.

use std::path::Path;
use std::time::{Duration, Instant};

use async_io::Timer;
use marathon_rt::{dirs, io, log};
use zbus::fdo;

use super::{dbus, launch, Qt, Tasks};
use crate::systemd::SystemdManagerProxy;

/// Android's session, a unit of the user's systemd.
const UNIT: &str = "deckard-session.service";
/// Its media sessions, as `deckard-bridge` shows them.
const PLAYERS: &str = "org.mpris.MediaPlayer2.deckard_";
/// Owned while Android Auto drives a car's screen (`sabled`'s `car`).
const CAR: &str = "org.sableos.Car";
const UNUSED: Duration = Duration::from_mins(10);
const EVERY: Duration = Duration::from_mins(2);

/// How long Android has gone unused.
#[derive(Default)]
struct Idle {
    since: Option<Instant>,
}

impl Idle {
    /// Whether to stop Android, which is `used` or not at `now`.
    fn over(&mut self, used: bool, now: Instant) -> bool {
        if used {
            self.since = None;
            return false;
        }
        now.duration_since(*self.since.get_or_insert(now)) >= UNUSED
    }
}

/// Whether the owner keeps Android running, from `deckard-bridge`'s settings:
/// what Settings calls its starting at login.
fn kept(settings: &Path) -> bool {
    std::fs::read(settings)
        .ok()
        .and_then(|bytes| serde_json::from_slice::<serde_json::Value>(&bytes).ok())
        .and_then(|settings| settings.get("startAtLogin")?.as_bool())
        .unwrap_or(false)
}

/// Whether an Android app plays music or a video, or is on a car's screen.
async fn playing(bus: &zbus::Connection) -> zbus::Result<bool> {
    let names = fdo::DBusProxy::new(bus).await?.list_names().await?;
    if names.iter().any(|name| name.as_str() == CAR) {
        return Ok(true);
    }
    for name in names.iter().filter(|name| name.starts_with(PLAYERS)) {
        let player = zbus::Proxy::new(
            bus,
            name.as_str(),
            "/org/mpris/MediaPlayer2",
            "org.mpris.MediaPlayer2.Player",
        )
        .await?;
        if player
            .get_property::<String>("PlaybackStatus")
            .await
            .is_ok_and(|status| status == "Playing")
        {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Stops Android whenever it has gone unused long enough.
pub(super) fn watch(qt: Qt) {
    io::spawn(async move {
        let settings = dirs::state().join("deckard/settings.json");
        let mut idle = Idle::default();
        loop {
            Timer::after(EVERY).await;
            if dbus::android_session_owned().await != Some(true) || kept(&settings) {
                idle = Idle::default();
                continue;
            }
            let Ok(open) = crate::ipc::on_gui(&qt, |obj| obj.android_in_use()).await else {
                continue;
            };
            let Ok(bus) = io::session_bus().await else {
                continue;
            };
            let used = open || playing(&bus).await.unwrap_or(true);
            if !idle.over(used, Instant::now()) {
                continue;
            }
            idle = Idle::default();
            let stopped = async {
                SystemdManagerProxy::new(&bus)
                    .await?
                    .stop_unit(UNIT, "replace")
                    .await
            };
            if let Err(e) = stopped.await {
                log::warn("android", format_args!("cannot stop {UNIT}: {e}"));
            }
        }
    });
}

impl Tasks {
    /// An Android app is open or on its way.
    fn android_in_use(&self) -> bool {
        self.android_starting
            || self
                .tasks
                .iter()
                .any(|task| launch::is_android_app_id(&task.app_id))
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn android_ends_ten_minutes_after_its_last_use() {
        let mut idle = Idle::default();
        let start = Instant::now();
        assert!(!idle.over(false, start));
        assert!(!idle.over(false, start + UNUSED / 2));
        assert!(!idle.over(true, start + UNUSED));
        assert!(!idle.over(false, start + UNUSED));
        assert!(!idle.over(false, start + (UNUSED * 2).saturating_sub(EVERY)));
        assert!(idle.over(false, start + UNUSED * 2));
    }

    #[test]
    fn only_a_kept_android_runs_on() {
        let settings = std::env::temp_dir().join(format!("sable-idle-{}", std::process::id()));
        assert!(!kept(&settings));
        std::fs::write(&settings, r#"{"startAtLogin":true}"#).unwrap();
        assert!(kept(&settings));
        std::fs::write(&settings, r#"{"startAtLogin":false}"#).unwrap();
        assert!(!kept(&settings));
        std::fs::remove_file(&settings).unwrap();
    }
}
