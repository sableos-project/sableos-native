//! What the services share: serving one interface until it falls idle, the
//! files they keep, and timers that wake the phone.

use std::path::PathBuf;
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
    let bus = marathon_rt::io::session_bus().await?;
    bus.object_server()
        .at(format!("/org/sableos/{name}"), iface)
        .await?;
    bus.request_name(format!("org.sableos.{name}")).await?;
    used();
    loop {
        Timer::after(IDLE / 3).await;
        let up = STARTED.get_or_init(Instant::now).elapsed().as_secs();
        if up.saturating_sub(LAST_USE.load(Ordering::Relaxed)) >= IDLE.as_secs() {
            // Calls after this start it again.
            bus.release_name(format!("org.sableos.{name}")).await?;
            return Ok(());
        }
    }
}

/// SableOS's own files in the owner's data folder.
pub fn data(file: &str) -> PathBuf {
    marathon_rt::dirs::data().join("sable").join(file)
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
