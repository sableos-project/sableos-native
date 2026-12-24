//! What the services share: serving one interface until it falls idle, the
//! files they keep, and timers that wake the phone.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

use async_io::Timer;
use serde::de::DeserializeOwned;
use serde::Serialize;
use zbus::object_server::Interface;
use zbus::{fdo, Connection};

use crate::Fault;

/// With no call for this long, a service with nothing to do leaves.
const IDLE: Duration = Duration::from_secs(180);

static STARTED: OnceLock<Instant> = OnceLock::new();
static LAST_USE: AtomicU64 = AtomicU64::new(0);

/// A call came in, or work goes on: the service stays.
pub fn used() {
    let now = STARTED.get_or_init(Instant::now).elapsed().as_secs();
    LAST_USE.store(now, Ordering::Relaxed);
}

/// Serves `iface` as `org.sableos.<name>` until nothing uses it.
pub async fn serve<I: Interface>(name: &str, iface: I) -> Result<(), Fault> {
    let (bus_name, path) = (
        format!("org.sableos.{name}"),
        format!("/org/sableos/{name}"),
    );
    serve_as(&bus_name, &path, iface).await
}

/// The same under a name that is not `SableOS`'s.
pub async fn serve_as<I: Interface>(name: &str, path: &str, iface: I) -> Result<(), Fault> {
    let bus = marathon_rt::io::session_bus().await?;
    bus.object_server().at(path, iface).await?;
    bus.request_name(name).await?;
    used();
    loop {
        Timer::after(IDLE / 3).await;
        let up = STARTED.get_or_init(Instant::now).elapsed().as_secs();
        if up.saturating_sub(LAST_USE.load(Ordering::Relaxed)) >= IDLE.as_secs() {
            // Calls after this start it again.
            bus.release_name(name).await?;
            return Ok(());
        }
    }
}

/// SableOS's own files in the owner's data folder.
pub fn data(file: &str) -> PathBuf {
    marathon_rt::dirs::data().join("sable").join(file)
}

/// One of the owner's own folders, as `xdg-user-dirs` keeps them:
/// `DOCUMENTS` and its usual name.
pub fn folder(key: &str, usual: &str) -> PathBuf {
    let home = marathon_rt::dirs::home();
    std::fs::read_to_string(marathon_rt::dirs::config().join("user-dirs.dirs"))
        .ok()
        .and_then(|list| listed(&list, key, &home))
        .unwrap_or_else(|| home.join(usual))
}

/// `key`'s folder in the text of `user-dirs.dirs`; `$HOME` alone says that
/// there is none.
fn listed(list: &str, key: &str, home: &Path) -> Option<PathBuf> {
    let value = list.lines().find_map(|line| {
        line.trim()
            .strip_prefix("XDG_")?
            .strip_prefix(key)?
            .strip_prefix("_DIR=\"")?
            .strip_suffix('"')
    })?;
    match value.strip_prefix("$HOME") {
        Some(rest) => {
            let rest = rest.trim_matches('/');
            (!rest.is_empty()).then(|| home.join(rest))
        }
        None => Some(PathBuf::from(value)).filter(|p| p.is_absolute()),
    }
}

/// Files a search ends at.
const MOST_FILES: usize = 5000;

/// The `wanted` files in `folder` and `depth` folders down.
pub fn find(folder: &Path, depth: usize, wanted: fn(&Path) -> bool, found: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(folder) else {
        return;
    };
    for entry in entries.flatten() {
        if found.len() >= MOST_FILES {
            return;
        }
        // Not through links, which could lead round in a circle.
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        let path = entry.path();
        if entry.file_name().to_string_lossy().starts_with('.') {
            continue;
        }
        if kind.is_dir() && depth > 0 {
            find(&path, depth - 1, wanted, found);
        } else if kind.is_file() && wanted(&path) {
            found.push(path);
        }
    }
}

/// The JSON in `file`, or the default when it is missing or not readable.
/// One that no longer parses is kept beside it rather than written over.
pub fn load<T: DeserializeOwned + Default>(file: &str) -> T {
    let path = data(file);
    let Ok(bytes) = std::fs::read(&path) else {
        return T::default();
    };
    serde_json::from_slice(&bytes).unwrap_or_else(|e| {
        marathon_rt::log::warn("sabled", format_args!("{file}: {e}"));
        std::fs::rename(&path, path.with_extension("json.broken")).ok();
        T::default()
    })
}

pub fn save<T: Serialize>(file: &str, value: &T) -> Result<(), Fault> {
    Ok(marathon_rt::fs::write_private(
        &data(file),
        &serde_json::to_vec_pretty(value)?,
    )?)
}

/// `error` as a method's answer.
pub fn failed(error: impl std::fmt::Display) -> fdo::Error {
    fdo::Error::Failed(error.to_string())
}

/// Runs `sabled <job>` at `at`, in seconds since the epoch, waking the phone
/// for it (`marathon-wake-*`, `docs/BACKGROUND_WORK.md`); 0 for never.
pub async fn wake_for(job: &str, at: i64) -> Result<(), Fault> {
    let stem = format!("marathon-wake-sable-{job}-");
    let timers = async_command(&[
        "systemctl",
        "--user",
        "list-units",
        "--plain",
        "--no-legend",
        "--type=timer",
        &format!("{stem}*"),
    ])
    .await?;
    let wanted = (at > 0).then(|| format!("{stem}{at}.timer"));
    let mut set = false;
    for unit in timers.lines().filter_map(|l| l.split_whitespace().next()) {
        if wanted.as_deref() == Some(unit) {
            set = true;
        } else {
            async_command(&["systemctl", "--user", "stop", unit]).await?;
        }
    }
    if set || at <= 0 {
        return Ok(());
    }
    let exe = std::env::current_exe()?;
    async_command(&[
        "systemd-run",
        "--user",
        "--quiet",
        "--collect",
        &format!("--unit={stem}{at}"),
        &format!("--on-calendar=@{at}"),
        "--timer-property=AccuracySec=1s",
        "--timer-property=RemainAfterElapse=no",
        &exe.to_string_lossy(),
        job,
    ])
    .await
    .map(drop)
}

/// What a command prints, once it has succeeded.
pub async fn async_command(argv: &[&str]) -> Result<String, Fault> {
    let argv: Vec<String> = argv.iter().map(|a| (*a).to_owned()).collect();
    let (program, rest) = argv.split_first().ok_or("no command")?;
    let mut command = std::process::Command::new(program);
    command.args(rest).stdin(std::process::Stdio::null());
    let out = blocking::unblock(move || command.output()).await?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        Err(format!(
            "{}: {}",
            argv.join(" "),
            String::from_utf8_lossy(&out.stderr).trim()
        )
        .into())
    }
}

/// Another service's string property.
pub async fn property(
    bus: &Connection,
    service: &str,
    path: &str,
    iface: &str,
    name: &str,
) -> Result<String, Fault> {
    let reply = bus
        .call_method(
            Some(service),
            path,
            Some("org.freedesktop.DBus.Properties"),
            "Get",
            &(iface, name),
        )
        .await?;
    let value: zbus::OwnedVariant = reply.body().deserialize()?;
    Ok(String::try_from(value)?)
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// The data folder is one for the whole process: one test at a time.
    pub fn data() -> std::sync::MutexGuard<'static, ()> {
        static DATA: std::sync::Mutex<()> = std::sync::Mutex::new(());
        DATA.lock()
            .unwrap_or_else(std::sync::PoisonError::into_inner)
    }

    #[test]
    fn reads_the_owners_folders() {
        let list = "# made by xdg-user-dirs\nXDG_DOCUMENTS_DIR=\"$HOME/Papers\"\n\
                    XDG_DOWNLOAD_DIR=\"/run/media/card\"\nXDG_MUSIC_DIR=\"$HOME/\"\n";
        let home = Path::new("/home/user");
        let folder = |key| listed(list, key, home);
        assert_eq!(folder("DOCUMENTS"), Some("/home/user/Papers".into()));
        assert_eq!(folder("DOWNLOAD"), Some("/run/media/card".into()));
        assert_eq!(folder("MUSIC"), None);
        assert_eq!(folder("VIDEOS"), None);
    }
}
