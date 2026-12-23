//! `org.sableos.Work`: the Work space, a second set of some apps whose data
//! and files are in an encrypted folder with a PIN of its own.
//!
//! gocryptfs keeps the folder. While Work is on it is mounted, by a process
//! of this service; pausing Work closes its apps and takes it away. The
//! apps are copies the shell knows as `work-<id>`, and the shell starts one
//! only while the folder is there (`app_rules.rs`, `sandbox.rs`).

use std::fs;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::time::{Duration, Instant};

use async_io::Timer;
use async_lock::Mutex;
use futures_lite::StreamExt as _;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use zbus::fdo;

use crate::service::{self, failed};
use crate::Fault;

/// The apps that keep everything in their own folders, so that a copy is
/// apart from the first. Mail, Calendar and Contacts are not: one service
/// holds the accounts of all of them.
const OFFERED: [(&str, &str); 3] = [
    ("shipwright-pacific", "Browser"),
    ("files", "Files"),
    ("notes", "Notes"),
];
const SETTINGS: &str = "work/settings.json";
const LEAST_PIN: usize = 6;
/// gocryptfs's exit code for a wrong password.
const WRONG_PASSWORD: i32 = 12;
/// Wrong PINs before each further one waits, and how long.
const TRIES: u32 = 5;
const WAIT: Duration = Duration::from_secs(60);

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(default)]
struct Settings {
    /// When Work pauses by itself: "never", "lock" or an hour, "18".
    pause: String,
    /// Work sees the owner's Downloads, to read.
    personal: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            pause: "never".into(),
            personal: false,
        }
    }
}

fn valid_pause(pause: &str) -> bool {
    pause == "never" || pause == "lock" || pause.parse::<i8>().is_ok_and(|h| (0..24).contains(&h))
}

struct Space {
    dir: PathBuf,
    /// gocryptfs, while Work is on.
    mount: Option<Child>,
    opened: Option<jiff::Zoned>,
    wrong: u32,
    wait_until: Option<Instant>,
}

impl Space {
    fn new() -> Self {
        Self {
            dir: service::data("work"),
            mount: None,
            opened: None,
            wrong: 0,
            wait_until: None,
        }
    }

    fn locked(&self) -> PathBuf {
        self.dir.join("locked")
    }

    fn open_dir(&self) -> PathBuf {
        self.dir.join("open")
    }

    fn made(&self) -> bool {
        self.locked().join("gocryptfs.conf").is_file()
    }

    fn on(&self) -> bool {
        self.open_dir().join("apps").is_dir()
    }

    /// `gocryptfs` with `pin` on its standard input.
    fn gocryptfs(args: &[&str], pin: &str) -> std::io::Result<Child> {
        let mut child = Command::new("gocryptfs")
            .args(["-q", "-nosyslog"])
            .args(args)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::inherit())
            .spawn()?;
        if let Some(mut stdin) = child.stdin.take() {
            writeln!(stdin, "{pin}")?;
        }
        Ok(child)
    }

    fn make(&mut self, pin: &str) -> Result<(), Fault> {
        if self.made() {
            return Err("There is a Work space already".into());
        }
        fs::create_dir_all(self.locked())?;
        let locked = self.locked();
        let made = Self::gocryptfs(&["-init", &locked.to_string_lossy()], pin)?.wait()?;
        if !made.success() {
            return Err(format!("gocryptfs: {made}").into());
        }
        Ok(())
    }

    /// Whether `pin` opened it.
    fn open(&mut self, pin: &str) -> Result<bool, Fault> {
        if self.on() {
            return Ok(true);
        }
        self.unmount();
        let (locked, open) = (self.locked(), self.open_dir());
        fs::create_dir_all(&open)?;
        let mut child = Self::gocryptfs(
            &["-fg", &locked.to_string_lossy(), &open.to_string_lossy()],
            pin,
        )?;
        let began = Instant::now();
        while !mounted(&open) {
            if let Some(status) = child.try_wait()? {
                return if status.code() == Some(WRONG_PASSWORD) {
                    Ok(false)
                } else {
                    Err(format!("gocryptfs: {status}").into())
                };
            }
            if began.elapsed() > Duration::from_secs(20) {
                child.kill().ok();
                child.wait().ok();
                return Err("gocryptfs did not open the Work space".into());
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        fs::create_dir_all(open.join("files/Downloads"))?;
        fs::create_dir_all(open.join("apps"))?;
        self.mount = Some(child);
        self.opened = Some(jiff::Zoned::now());
        Ok(true)
    }

    /// Whether `old` was the PIN, and `new` is it now.
    fn change_pin(&self, old: &str, new: &str) -> Result<bool, Fault> {
        let locked = self.locked();
        // One line each on standard input: the old PIN, then the new.
        let status = Self::gocryptfs(
            &["-passwd", &locked.to_string_lossy()],
            &format!("{old}\n{new}"),
        )?
        .wait()?;
        match status.code() {
            Some(0) => Ok(true),
            Some(WRONG_PASSWORD) => Ok(false),
            _ => Err(format!("gocryptfs: {status}").into()),
        }
    }

    /// Takes the folder away, also from an app that still holds a file in it.
    fn unmount(&mut self) {
        let open = self.open_dir();
        for option in ["-u", "-uz"] {
            if !mounted(&open) {
                break;
            }
            Command::new("fusermount3")
                .args([option, "-q"])
                .arg(&open)
                .status()
                .ok();
        }
        if let Some(mut child) = self.mount.take() {
            let began = Instant::now();
            while child.try_wait().is_ok_and(|s| s.is_none()) {
                if began.elapsed() > Duration::from_secs(3) {
                    child.kill().ok();
                }
                std::thread::sleep(Duration::from_millis(20));
            }
        }
        self.opened = None;
    }

    /// How long until another PIN may be tried.
    fn wait(&self) -> Option<u64> {
        self.wait_until
            .and_then(|until| until.checked_duration_since(Instant::now()))
            .map(|left| left.as_secs() + 1)
    }

    fn missed(&mut self) {
        self.wrong += 1;
        if self.wrong >= TRIES {
            self.wait_until = Some(Instant::now() + WAIT);
        }
    }

    /// Whether its hour to pause came since it was opened.
    fn due(&self, pause: &str, now: &jiff::Zoned) -> bool {
        let Some(opened) = &self.opened else {
            return false;
        };
        let Ok(hour) = pause.parse::<i8>() else {
            return false;
        };
        let at = |day: &jiff::Zoned| day.with().time(jiff::civil::time(hour, 0, 0, 0)).build();
        at(now).is_ok_and(|at| *opened < at && at <= *now)
            || now
                .yesterday()
                .and_then(|y| at(&y))
                .is_ok_and(|at| *opened < at)
    }
}

fn mounted(dir: &Path) -> bool {
    let dir = dir.to_string_lossy().replace(' ', "\\040");
    fs::read_to_string("/proc/self/mounts").is_ok_and(|mounts| {
        mounts
            .lines()
            .any(|l| l.split(' ').nth(1) == Some(dir.as_str()))
    })
}

fn copy_dir(from: &Path, to: &Path) -> std::io::Result<()> {
    fs::create_dir_all(to)?;
    for entry in fs::read_dir(from)? {
        let entry = entry?;
        let target = to.join(entry.file_name());
        if entry.path().is_dir() {
            copy_dir(&entry.path(), &target)?;
        } else {
            fs::copy(entry.path(), &target)?;
        }
    }
    Ok(())
}

/// The manifest of `name`'s copy: an app of its own that opens nothing for
/// other apps and owns none of the first one's names.
fn work_manifest(mut manifest: Value, id: &str, name: &str) -> Value {
    manifest["id"] = json!(id);
    manifest["name"] = json!(format!("Work {name}"));
    manifest["protected"] = json!(false);
    manifest["handlesUriSchemes"] = json!([]);
    manifest["defaultFor"] = json!([]);
    manifest["deepLinks"] = json!({});
    if let Some(manifest) = manifest.as_object_mut() {
        manifest.remove("dbus");
        manifest.remove("shareMethods");
    }
    if let Some(words) = manifest["searchKeywords"].as_array_mut() {
        words.push(json!("work"));
    }
    manifest
}

/// The system's apps, and where the shell looks for installed ones: an app's
/// `files` and the `receipt.json` of what it may do (`marathon_apps::paths`).
fn system_app(id: &str) -> PathBuf {
    Path::new("/usr/share/marathon-apps").join(id)
}

fn install_dir(id: &str) -> PathBuf {
    marathon_rt::dirs::data().join("marathon/apps").join(id)
}

fn offered(id: &str) -> bool {
    system_app(id).join("manifest.json").is_file()
}

/// What a copy was made from: the app's version and the image's.
fn made_from(manifest: &Value) -> String {
    let image = fs::read_to_string("/etc/os-release").unwrap_or_default();
    let image = image.lines().find_map(|l| l.strip_prefix("IMAGE_VERSION="));
    format!("{} {}", manifest["version"], image.unwrap_or_default())
}

/// Installs a copy of `original`, or makes an outdated one again.
fn install(original: &str, name: &str) -> Result<(), Fault> {
    let app = system_app(original);
    let manifest: Value = serde_json::from_slice(&fs::read(app.join("manifest.json"))?)?;
    let id = format!("work-{original}");
    let from = made_from(&manifest);
    let receipt: Value = fs::read(install_dir(&id).join("receipt.json"))
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
        .unwrap_or_default();
    if receipt["madeFrom"] == json!(from) {
        return Ok(());
    }
    let staged = install_dir(&format!(".{id}"));
    if staged.exists() {
        fs::remove_dir_all(&staged)?;
    }
    copy_dir(&app, &staged.join("files"))?;
    let receipt = json!({
        "id": id, "version": manifest["version"], "signer": "",
        "permissions": manifest["permissions"], "madeFrom": from,
    });
    fs::write(
        staged.join("files/manifest.json"),
        serde_json::to_vec_pretty(&work_manifest(manifest, &id, name))?,
    )?;
    fs::write(
        staged.join("receipt.json"),
        serde_json::to_vec_pretty(&receipt)?,
    )?;
    remove(original)?;
    fs::rename(&staged, install_dir(&id))?;
    Ok(())
}

fn installed(original: &str) -> bool {
    install_dir(&format!("work-{original}"))
        .join("receipt.json")
        .is_file()
}

fn remove(original: &str) -> Result<(), Fault> {
    let dir = install_dir(&format!("work-{original}"));
    if dir.exists() {
        fs::remove_dir_all(dir)?;
    }
    Ok(())
}

/// The copies made again after an update of the phone, when the owner signs
/// in.
pub async fn refresh() -> Result<(), Fault> {
    blocking::unblock(|| {
        for (original, name) in OFFERED {
            if installed(original) {
                install(original, name)?;
            }
        }
        Ok(())
    })
    .await
}

async fn close_apps() {
    let Ok(bus) = marathon_rt::io::session_bus().await else {
        return;
    };
    let mut asked = false;
    for (original, _) in OFFERED {
        if installed(original) {
            asked |= bus
                .call_method(
                    Some("org.marathonos.Shell"),
                    "/org/marathonos/Shell/Navigation",
                    Some("org.marathonos.Shell.Navigation1"),
                    "CloseApp",
                    &(format!("work-{original}"),),
                )
                .await
                .is_ok();
        }
    }
    if asked {
        // Time to save and leave, before the folder goes.
        Timer::after(Duration::from_secs(1)).await;
    }
}

#[derive(Clone)]
struct Work {
    space: Arc<Mutex<Space>>,
}

impl Work {
    async fn pause_now(&self) {
        let mut space = self.space.lock().await;
        if space.mount.is_none() && !space.on() {
            return;
        }
        close_apps().await;
        let space = &mut *space;
        // Short, and nothing else is to happen meanwhile.
        space.unmount();
    }

    async fn show_personal(&self, on: bool) {
        let space = self.space.lock().await;
        if !space.on() {
            return;
        }
        // The shell puts Downloads there when it starts a Work app.
        let dir = space.open_dir().join("files/Downloads/Personal");
        if on {
            fs::create_dir_all(dir).ok();
        } else {
            fs::remove_dir(dir).ok();
        }
    }
}

fn refuse_pin(pin: &str) -> Option<&'static str> {
    (pin.chars().count() < LEAST_PIN || pin.contains('\n')).then_some("Use six digits or more")
}

#[zbus::interface(name = "org.sableos.Work1")]
impl Work {
    async fn state(&self) -> fdo::Result<String> {
        service::used();
        let settings: Settings = service::load(SETTINGS);
        let space = self.space.lock().await;
        let list: Vec<Value> = OFFERED
            .iter()
            .filter(|(id, _)| offered(id))
            .map(|(id, name)| json!({"id": id, "name": name, "in": installed(id)}))
            .collect();
        Ok(json!({
            "made": space.made(), "on": space.on(), "apps": list,
            "pause": settings.pause, "personal": settings.personal,
        })
        .to_string())
    }

    /// Makes the space with `pin`, opens it and puts every app offered in it:
    /// "" or why not.
    async fn make(&self, pin: String) -> fdo::Result<String> {
        service::used();
        if let Some(why) = refuse_pin(&pin) {
            return Ok(why.into());
        }
        let space = Arc::clone(&self.space);
        blocking::unblock(move || -> Result<(), Fault> {
            let mut space = space.lock_blocking();
            space.make(&pin)?;
            space.open(&pin)?;
            for (id, name) in OFFERED {
                if offered(id) {
                    install(id, name)?;
                }
            }
            Ok(())
        })
        .await
        .map_err(failed)?;
        Ok(String::new())
    }

    /// Turns Work on: "" or why not.
    async fn open(&self, pin: String) -> fdo::Result<String> {
        service::used();
        let space = Arc::clone(&self.space);
        let why = blocking::unblock(move || -> Result<String, Fault> {
            let mut space = space.lock_blocking();
            if let Some(seconds) = space.wait() {
                return Ok(format!("Too many tries. Wait {seconds} seconds."));
            }
            if space.open(&pin)? {
                space.wrong = 0;
                space.wait_until = None;
                return Ok(String::new());
            }
            space.missed();
            Ok("That is not the Work PIN".into())
        })
        .await
        .map_err(failed)?;
        if why.is_empty() {
            let settings: Settings = service::load(SETTINGS);
            self.show_personal(settings.personal).await;
        }
        Ok(why)
    }

    /// Closes the Work apps and locks their data.
    async fn pause(&self) {
        service::used();
        self.pause_now().await;
    }

    async fn change_pin(&self, old: String, new: String) -> fdo::Result<String> {
        service::used();
        if let Some(why) = refuse_pin(&new) {
            return Ok(why.into());
        }
        let space = Arc::clone(&self.space);
        blocking::unblock(move || -> Result<String, Fault> {
            let mut space = space.lock_blocking();
            if let Some(seconds) = space.wait() {
                return Ok(format!("Too many tries. Wait {seconds} seconds."));
            }
            if space.change_pin(&old, &new)? {
                return Ok(String::new());
            }
            space.missed();
            Ok("That is not the Work PIN".into())
        })
        .await
        .map_err(failed)
    }

    /// Puts an app in Work or takes its copy out; its data stays.
    async fn set_app(&self, id: String, on: bool) -> fdo::Result<()> {
        service::used();
        let (id, name) = OFFERED
            .into_iter()
            .find(|(offered, _)| *offered == id)
            .ok_or_else(|| fdo::Error::InvalidArgs(format!("Not {id:?}")))?;
        blocking::unblock(move || if on { install(id, name) } else { remove(id) })
            .await
            .map_err(failed)
    }

    async fn set_pause(&self, pause: String) -> fdo::Result<()> {
        service::used();
        if !valid_pause(&pause) {
            return Err(fdo::Error::InvalidArgs(format!("Not {pause:?}")));
        }
        let _one_at_a_time = self.space.lock().await;
        let mut settings: Settings = service::load(SETTINGS);
        settings.pause = pause;
        service::save(SETTINGS, &settings).map_err(failed)
    }

    async fn set_personal(&self, on: bool) -> fdo::Result<()> {
        service::used();
        let mut settings: Settings = service::load(SETTINGS);
        settings.personal = on;
        service::save(SETTINGS, &settings).map_err(failed)?;
        self.show_personal(on).await;
        Ok(())
    }

    /// Deletes the Work space: its apps, their data and its files.
    async fn remove(&self) -> fdo::Result<()> {
        service::used();
        self.pause_now().await;
        let space = Arc::clone(&self.space);
        blocking::unblock(move || -> Result<(), Fault> {
            let space = space.lock_blocking();
            if mounted(&space.open_dir()) {
                return Err("Work is still in use".into());
            }
            for (id, _) in OFFERED {
                remove(id)?;
            }
            fs::remove_dir_all(&space.dir)?;
            Ok(())
        })
        .await
        .map_err(failed)
    }
}

/// Pauses Work at its hour, and keeps the service while Work is on.
async fn watch_clock(work: Work) {
    loop {
        Timer::after(Duration::from_secs(20)).await;
        let settings: Settings = service::load(SETTINGS);
        let (on, due) = {
            let space = work.space.lock().await;
            (space.on(), space.due(&settings.pause, &jiff::Zoned::now()))
        };
        if on {
            service::used();
        }
        if due {
            work.pause_now().await;
        }
    }
}

/// Pauses Work as the phone locks, when that is the owner's choice.
async fn watch_lock(work: Work) -> Result<(), Fault> {
    let bus = marathon_rt::io::session_bus().await?;
    let rule = zbus::MatchRule::builder()
        .msg_type(zbus::message::Type::Signal)
        .sender("org.marathonos.Shell")
        .interface("org.marathonos.Shell.Vault1")
        .member("PhoneLocked")
        .build()?;
    let mut locks = zbus::MessageStream::for_match_rule(rule, &bus, None).await?;
    while locks.next().await.is_some() {
        let settings: Settings = service::load(SETTINGS);
        if settings.pause == "lock" {
            work.pause_now().await;
        }
    }
    Ok(())
}

pub async fn serve() -> Result<(), Fault> {
    let work = Work {
        space: Arc::new(Mutex::new(Space::new())),
    };
    // One left behind by a crash: nobody has its key any more.
    work.space.lock().await.unmount();
    marathon_rt::io::spawn(watch_clock(work.clone()));
    let locks = work.clone();
    marathon_rt::io::spawn(async move {
        if let Err(e) = watch_lock(locks).await {
            marathon_rt::log::warn("sabled", format_args!("the phone's lock: {e}"));
        }
    });
    service::serve("Work", work).await
}

#[cfg(test)]
mod tests {
    #![allow(clippy::unwrap_used, reason = "tests")]

    use super::*;

    fn space(dir: &Path) -> Space {
        Space {
            dir: dir.to_owned(),
            ..Space::new()
        }
    }

    #[test]
    fn opens_with_its_pin_only() {
        let root = tempfile::tempdir().unwrap();
        let mut space = space(root.path());
        if Command::new("gocryptfs").arg("-version").output().is_err()
            || !Path::new("/dev/fuse").exists()
        {
            return;
        }
        space.make("314159").unwrap();
        assert!(space.made() && !space.on());
        assert!(!space.open("271828").unwrap());
        assert!(space.open("314159").unwrap());
        assert!(space.on());
        let secret = space.open_dir().join("files/plan.txt");
        fs::write(&secret, "the plan").unwrap();
        space.unmount();
        assert!(!space.on() && !secret.exists());
        // Neither the name nor the words are to be found in what is kept.
        let kept = Command::new("grep")
            .args(["-r", "plan"])
            .arg(space.locked())
            .output()
            .unwrap();
        assert_eq!(String::from_utf8_lossy(&kept.stdout), "");
        assert!(space.open("314159").unwrap());
        assert_eq!(fs::read_to_string(&secret).unwrap(), "the plan");
        space.unmount();
        assert!(!space.change_pin("271828", "161803").unwrap());
        assert!(space.change_pin("314159", "161803").unwrap());
        assert!(!space.open("314159").unwrap());
        assert!(space.open("161803").unwrap());
        assert_eq!(fs::read_to_string(&secret).unwrap(), "the plan");
        space.unmount();
    }

    #[test]
    fn pauses_at_its_hour() {
        let root = tempfile::tempdir().unwrap();
        let mut space = space(root.path());
        let at = |t: &str| {
            format!("{t}[America/New_York]")
                .parse::<jiff::Zoned>()
                .unwrap()
        };
        space.opened = Some(at("2026-12-23T09:00"));
        assert!(!space.due("18", &at("2026-12-23T17:59")));
        assert!(space.due("18", &at("2026-12-23T18:00")));
        assert!(!space.due("lock", &at("2026-12-23T18:00")));
        // Opened in the evening: until the next one.
        space.opened = Some(at("2026-12-23T19:00"));
        assert!(!space.due("18", &at("2026-12-24T00:10")));
        assert!(space.due("18", &at("2026-12-24T18:01")));
        // The phone was off at the hour.
        assert!(space.due("18", &at("2026-12-25T08:00")));
    }

    #[test]
    fn wrong_pins_wait() {
        let root = tempfile::tempdir().unwrap();
        let mut space = space(root.path());
        for _ in 1..TRIES {
            space.missed();
        }
        assert_eq!(space.wait(), None);
        space.missed();
        assert_eq!(space.wait(), Some(WAIT.as_secs()));
    }

    #[test]
    fn a_copy_takes_nothing_from_the_first() {
        let manifest = work_manifest(
            json!({"id": "notes", "name": "Notes", "protected": true, "defaultFor": ["notes"],
                "dbus": {"own": ["org.x"]}, "shareMethods": [{}], "handlesUriSchemes": ["note"],
                "deepLinks": {"new": {}}, "searchKeywords": ["memo"], "permissions": ["storage"]}),
            "work-notes",
            "Notes",
        );
        assert_eq!(
            manifest,
            json!({"id": "work-notes", "name": "Work Notes", "protected": false,
                "defaultFor": [], "handlesUriSchemes": [], "deepLinks": {},
                "searchKeywords": ["memo", "work"], "permissions": ["storage"]})
        );
    }

    #[test]
    fn a_pin_is_six_digits_or_more() {
        assert!(refuse_pin("12345").is_some());
        assert!(refuse_pin("123456").is_none());
        assert!(valid_pause("18") && valid_pause("lock") && !valid_pause("24"));
    }
}
