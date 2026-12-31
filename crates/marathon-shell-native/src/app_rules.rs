//! What `SableOS` lets an app do beyond its permissions: Vault's private,
//! offline and frozen apps, and the Work space's own copies.
//!
//! A private app is on no list, card or notification, and starts only while
//! Vault is open: from the PIN there until the phone locks. A frozen one is
//! on no list and never starts. An offline one starts without the network.
//! The Vault app shows and changes these through `Vault1`; the shell keeps
//! them, because the shell is what starts apps.
//!
//! What an Android app does unopened, Android alone can stop: `sabled android`
//! puts these rules in force there, and "asleep", which keeps an app from
//! running in the background.
//!
//! Focus mode pauses the apps chosen for it, Student mode all but the allowed
//! ones at its times. A paused app is listed, does not start and stays silent.
//!
//! A Work app is a second copy of an app, `work-<id>`, that `sabled work`
//! installs. Its data and its folders are in the Work space, an encrypted
//! folder that `sabled work` opens with its own PIN.

use std::collections::BTreeSet;
use std::path::PathBuf;
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{LazyLock, Mutex, MutexGuard, OnceLock, PoisonError};
use std::time::Duration;

use async_io::Timer;
use cxx_qt_lib::QString;
use marathon_rt::io;
use serde::{Deserialize, Serialize};
use zbus::fdo;
use zbus::message::Header;

use crate::tasks::{qobject::Tasks, Qt};
use crate::{app_ids, apps, clock, ipc, log, security};

const VAULT: &str = "vault";
const SPACES: &str = "spaces";
const WORK: &str = "work-";
/// Of `CORE`, those that can ask for the PIN all the same.
const GUARDABLE: [&str; 2] = ["messages", "contacts"];
/// How late Student mode may begin or end.
const EVERY: Duration = Duration::from_secs(30);

/// The phone could not be used or set up without these.
const CORE: [&str; 7] = [
    VAULT, SPACES, "settings", "phone", "messages", "contacts", "clock",
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Rule {
    Private,
    Offline,
    Frozen,
    Asleep,
    /// Opens with the phone's PIN each time the phone was locked.
    Guarded,
}

impl Rule {
    fn named(name: &str) -> Option<Self> {
        match name {
            "private" => Some(Self::Private),
            "offline" => Some(Self::Offline),
            "frozen" => Some(Self::Frozen),
            "asleep" => Some(Self::Asleep),
            "guarded" => Some(Self::Guarded),
            _ => None,
        }
    }
}

/// Pauses `apps` while it is on.
#[derive(Clone, Debug, Default, Deserialize, PartialEq, Eq, Serialize)]
#[serde(default)]
struct Focus {
    on: bool,
    apps: BTreeSet<String>,
}

/// Pauses every app but `allowed` between two times of its days.
#[derive(Clone, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(default)]
struct Student {
    on: bool,
    /// Days of the week, Sunday 0.
    days: BTreeSet<i32>,
    /// Minutes after midnight; an end before the start is the next day's.
    from: i32,
    to: i32,
    allowed: BTreeSet<String>,
}

impl Default for Student {
    fn default() -> Self {
        Self {
            on: false,
            days: (1..=5).collect(),
            from: 8 * 60,
            to: 17 * 60,
            allowed: BTreeSet::new(),
        }
    }
}

impl Student {
    fn is_sound(&self) -> bool {
        self.days.iter().all(|day| (0..7).contains(day))
            && [self.from, self.to]
                .iter()
                .all(|at| (0..24 * 60).contains(at))
    }

    /// Whether it pauses apps at `minute` of `day`.
    fn at(&self, day: i32, minute: i32) -> bool {
        let today = self.days.contains(&day);
        let yesterday = self.days.contains(&((day + 6) % 7));
        self.on
            && if self.from < self.to {
                today && (self.from..self.to).contains(&minute)
            } else {
                (today && minute >= self.from) || (yesterday && minute < self.to)
            }
    }

    fn now(&self) -> bool {
        self.on
            && clock::local(clock::now())
                .is_some_and(|tm| self.at(tm.tm_wday, tm.tm_hour * 60 + tm.tm_min))
    }
}

#[derive(Debug, Default, Deserialize, Serialize)]
#[serde(default)]
struct Rules {
    private: BTreeSet<String>,
    offline: BTreeSet<String>,
    frozen: BTreeSet<String>,
    asleep: BTreeSet<String>,
    guarded: BTreeSet<String>,
    focus: Focus,
    student: Student,
    /// The apps Focus and Student mode pause now, for `sabled android`.
    paused: BTreeSet<String>,
}

impl Rules {
    fn list(&mut self, rule: Rule) -> &mut BTreeSet<String> {
        match rule {
            Rule::Private => &mut self.private,
            Rule::Offline => &mut self.offline,
            Rule::Frozen => &mut self.frozen,
            Rule::Asleep => &mut self.asleep,
            Rule::Guarded => &mut self.guarded,
        }
    }

    fn hidden(&self, id: &str) -> bool {
        self.private.contains(id) || self.frozen.contains(id)
    }

    /// Whether Focus, or Student mode where it is its `time`, pauses the app.
    fn pauses(&self, id: &str, time: bool) -> bool {
        let of = work_original(id).unwrap_or(id);
        !CORE.contains(&of)
            && ((self.focus.on && self.focus.apps.contains(id))
                || (time && !self.student.allowed.contains(id)))
    }

    fn refusal(&self, id: &str, open: bool, work: bool) -> Option<Refusal> {
        if self.frozen.contains(id) {
            Some(Refusal::Frozen)
        } else if self.private.contains(id) && !open {
            Some(Refusal::Private)
        } else if self.pauses(id, self.student.now()) {
            Some(Refusal::Paused)
        } else if id.starts_with(WORK) && !work {
            Some(Refusal::WorkOff)
        } else {
            None
        }
    }
}

/// Why an app does not start.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Frozen,
    Private,
    Paused,
    WorkOff,
}

impl Refusal {
    /// The app that can change it.
    pub fn opens(self) -> &'static str {
        match self {
            Self::WorkOff => SPACES,
            Self::Frozen | Self::Private | Self::Paused => VAULT,
        }
    }
}

static RULES: LazyLock<Mutex<Rules>> = LazyLock::new(|| Mutex::new(load()));
static OPEN: AtomicBool = AtomicBool::new(false);
/// The guarded apps the owner opened since the phone was last locked.
static SHOWN: Mutex<BTreeSet<String>> = Mutex::new(BTreeSet::new());
static QT: OnceLock<Qt> = OnceLock::new();

fn shown() -> MutexGuard<'static, BTreeSet<String>> {
    SHOWN.lock().unwrap_or_else(PoisonError::into_inner)
}

fn rules() -> MutexGuard<'static, Rules> {
    RULES.lock().unwrap_or_else(PoisonError::into_inner)
}

fn path() -> PathBuf {
    marathon_rt::dirs::config().join("marathon/app-rules.json")
}

fn load() -> Rules {
    let Ok(bytes) = std::fs::read(path()) else {
        return Rules::default();
    };
    serde_json::from_slice(&bytes).unwrap_or_else(|e| {
        log::warn("vault", format_args!("the app rules: {e}"));
        Rules::default()
    })
}

fn save(rules: &Rules) -> std::io::Result<()> {
    marathon_rt::fs::write_private(&path(), &serde_json::to_vec(rules)?)
}

/// On no list: private or frozen.
pub fn hidden(id: &str) -> bool {
    rules().hidden(id)
}

/// A private or guarded app, whose notifications may not say what they are
/// about.
pub fn private(id: &str) -> bool {
    let rules = rules();
    rules.private.contains(id) || rules.guarded.contains(id)
}

/// The guarded apps that still ask for the PIN.
pub fn shut() -> BTreeSet<String> {
    &rules().guarded - &shown()
}

/// The owner showed who they are: `id` stays open until the phone locks.
pub fn show(id: &str) {
    shown().insert(id.to_owned());
}

fn tell_shut() {
    if let Some(qt) = QT.get() {
        qt.queue(Tasks::publish_shut).ok();
    }
}

/// Paused by Focus or Student mode: its notifications wait in the Hub.
pub fn paused(id: &str) -> bool {
    let rules = rules();
    rules.pauses(id, rules.student.now())
}

pub fn offline(id: &str) -> bool {
    rules().offline.contains(id)
}

pub fn refusal(id: &str) -> Option<Refusal> {
    rules().refusal(id, OPEN.load(Ordering::Relaxed), work_is_on())
}

/// The app a Work app is a copy of.
pub fn work_original(id: &str) -> Option<&str> {
    id.strip_prefix(WORK)
}

/// The Work space while it is open: `apps/<id>` is an app's data, `files`
/// its Documents and the rest.
pub fn work_dir() -> PathBuf {
    marathon_rt::dirs::data().join("sable/work/open")
}

fn work_is_on() -> bool {
    work_dir().join("apps").is_dir()
}

/// The phone locked: Vault closes, and with it the private apps; the guarded
/// ones ask again.
pub fn locked() {
    ipc::signal("Vault", "PhoneLocked", ());
    shown().clear();
    tell_shut();
    if OPEN.load(Ordering::Relaxed) {
        close();
    }
}

fn close() {
    OPEN.store(false, Ordering::Relaxed);
    let private = rules().private.clone();
    if let Some(qt) = QT.get() {
        qt.queue(move |mut obj| {
            for id in &private {
                obj.as_mut().close_app(&QString::from(id), false);
            }
        })
        .ok();
    }
    ipc::signal("Vault", "Closed", ());
}

/// Brings `paused` up to now and closes the apps that are new in it.
fn pause(qt: &Qt) -> std::io::Result<()> {
    let closing: Vec<String> = {
        let mut rules = rules();
        let time = rules.student.now();
        let paused: BTreeSet<String> = apps::every()
            .into_iter()
            .map(|app| app.id)
            .filter(|id| rules.pauses(id, time))
            .collect();
        if paused == rules.paused {
            return Ok(());
        }
        let closing = &paused - &rules.paused;
        rules.paused = paused;
        save(&rules)?;
        closing.into_iter().collect()
    };
    qt.queue(move |mut obj| {
        for id in &closing {
            obj.as_mut().close_app(&QString::from(id), false);
        }
    })
    .ok();
    Ok(())
}

/// Keeps Student mode's times, and pauses apps installed meanwhile.
fn keep_time(qt: Qt) {
    io::spawn(async move {
        loop {
            Timer::after(EVERY).await;
            let on = {
                let rules = rules();
                rules.student.on || rules.focus.on || !rules.paused.is_empty()
            };
            if on {
                if let Err(e) = pause(&qt) {
                    log::warn("vault", format_args!("pausing apps: {e}"));
                }
            }
        }
    });
}

pub fn export(qt: Qt) {
    QT.set(qt.clone()).ok();
    keep_time(qt.clone());
    tell_shut();
    ipc::export("Vault", Vault1 { qt });
}

#[derive(Serialize)]
#[allow(
    clippy::struct_excessive_bools,
    reason = "independent rules, each a switch in Vault"
)]
struct Shown {
    id: String,
    name: String,
    icon: String,
    private: bool,
    frozen: bool,
    offline: bool,
    asleep: bool,
    guarded: bool,
    /// The phone needs it: it can ask for the PIN, and no more.
    needed: bool,
    /// Whether it could run in the background, and be put to sleep.
    sleeps: bool,
    paused: bool,
    /// Whether it uses the network at all, and the shell can keep it off.
    network: bool,
}

#[derive(Serialize)]
struct State {
    open: bool,
    /// A PIN opens it, not the password.
    pin: bool,
    /// Student mode pauses apps now.
    studying: bool,
    /// These only while open.
    focus: Focus,
    student: Student,
    apps: Vec<Shown>,
}

fn is_android(id: &str) -> bool {
    app_ids::android_package(id).is_some()
}

fn state() -> State {
    let open = OPEN.load(Ordering::Relaxed);
    let mut listed: Vec<Shown> = Vec::new();
    let mut modes = (Focus::default(), Student::default());
    let studying = rules().student.now();
    if open {
        let rules = rules();
        modes = (rules.focus.clone(), rules.student.clone());
        listed = apps::every()
            .into_iter()
            .filter(|a| !CORE.contains(&a.id.as_str()) || GUARDABLE.contains(&a.id.as_str()))
            .map(|a| Shown {
                guarded: rules.guarded.contains(&a.id),
                needed: CORE.contains(&a.id.as_str()),
                private: rules.private.contains(&a.id),
                frozen: rules.frozen.contains(&a.id),
                offline: rules.offline.contains(&a.id),
                asleep: rules.asleep.contains(&a.id),
                sleeps: is_android(&a.id),
                paused: rules.pauses(&a.id, studying),
                network: is_android(&a.id)
                    || (a.kind == "marathon" && a.permissions.iter().any(|p| p == "network")),
                id: a.id,
                name: a.name,
                icon: a.icon,
            })
            .collect();
        listed.sort_by_key(|a| a.name.to_lowercase());
    }
    State {
        open,
        pin: security::has_pin(),
        studying,
        focus: modes.0,
        student: modes.1,
        apps: listed,
    }
}

#[derive(Clone)]
struct Vault1 {
    qt: Qt,
}

/// The Vault app itself, or the tests.
async fn vault(h: &Header<'_>) -> fdo::Result<()> {
    let caller = ipc::caller(h).await.unwrap_or_default();
    if caller == VAULT || crate::gate::is_test_caller(&caller) {
        return Ok(());
    }
    Err(fdo::Error::AccessDenied("Only Vault may ask".into()))
}

async fn opened(h: &Header<'_>) -> fdo::Result<()> {
    vault(h).await?;
    if OPEN.load(Ordering::Relaxed) {
        return Ok(());
    }
    Err(fdo::Error::AccessDenied("Vault is closed".into()))
}

#[zbus::interface(name = "org.marathonos.Shell.Vault1")]
impl Vault1 {
    /// Whether Vault is open and, while it is, every app it can hold.
    async fn state(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<String> {
        vault(&h).await?;
        serde_json::to_string(&state()).map_err(|e| fdo::Error::Failed(e.to_string()))
    }

    /// Opens Vault with the phone's PIN, or its password while no PIN is
    /// set: "" or why not. A wrong one counts as one on the lock screen.
    async fn open(&self, pin: String, #[zbus(header)] h: Header<'_>) -> fdo::Result<String> {
        vault(&h).await?;
        let refusal = security::check(pin).await?;
        if refusal.is_empty() {
            OPEN.store(true, Ordering::Relaxed);
        }
        Ok(refusal)
    }

    /// Closes Vault and the private apps.
    async fn close(&self, #[zbus(header)] h: Header<'_>) -> fdo::Result<()> {
        vault(&h).await?;
        close();
        Ok(())
    }

    /// Makes `app_id` "private", "offline", "frozen", "asleep" or
    /// "guarded", or no longer.
    async fn set(
        &self,
        app_id: String,
        rule: String,
        on: bool,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        opened(&h).await?;
        let rule = Rule::named(&rule)
            .ok_or_else(|| fdo::Error::InvalidArgs(format!("No rule {rule:?}")))?;
        let guardable = rule == Rule::Guarded && GUARDABLE.contains(&app_id.as_str());
        if (CORE.contains(&app_id.as_str()) && !guardable) || apps::get(&app_id).is_none() {
            return Err(fdo::Error::InvalidArgs(format!("Not {app_id:?}")));
        }
        {
            let mut rules = rules();
            if on {
                rules.list(rule).insert(app_id.clone());
            } else {
                rules.list(rule).remove(&app_id);
            }
            save(&rules).map_err(|e| fdo::Error::Failed(e.to_string()))?;
        }
        apps::with(apps::qobject::Apps::rules_changed);
        if rule == Rule::Guarded {
            shown().remove(&app_id);
            tell_shut();
            return Ok(());
        }
        // What runs now started under the old rule.
        if on || rule == Rule::Offline {
            ipc::on_gui(&self.qt, move |obj| {
                obj.close_app(&QString::from(&app_id), false);
            })
            .await?;
        }
        Ok(())
    }

    /// Focus mode and Student mode, as `State` gives them.
    async fn set_modes(
        &self,
        focus: String,
        student: String,
        #[zbus(header)] h: Header<'_>,
    ) -> fdo::Result<()> {
        opened(&h).await?;
        let wrong = |e: serde_json::Error| fdo::Error::InvalidArgs(e.to_string());
        let focus: Focus = serde_json::from_str(&focus).map_err(wrong)?;
        let student: Student = serde_json::from_str(&student).map_err(wrong)?;
        if !student.is_sound() {
            return Err(fdo::Error::InvalidArgs("No such days or times".into()));
        }
        let failed = |e: std::io::Error| fdo::Error::Failed(e.to_string());
        {
            let mut rules = rules();
            rules.focus = focus;
            rules.student = student;
            save(&rules).map_err(failed)?;
        }
        pause(&self.qt).map_err(failed)
    }

    /// Starts a private app.
    async fn launch(&self, app_id: String, #[zbus(header)] h: Header<'_>) -> fdo::Result<bool> {
        opened(&h).await?;
        ipc::on_gui(&self.qt, move |obj: Pin<&mut Tasks>| obj.launch(&app_id)).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn who_starts() {
        let mut rules = Rules::default();
        rules.list(Rule::Private).insert("notes".into());
        rules.list(Rule::Frozen).insert("maps".into());
        rules.list(Rule::Offline).insert("radio".into());
        assert!(rules.hidden("notes") && rules.hidden("maps"));
        assert!(!rules.hidden("radio") && !rules.hidden("music"));
        assert_eq!(rules.refusal("notes", false, true), Some(Refusal::Private));
        assert_eq!(rules.refusal("notes", true, true), None);
        assert_eq!(rules.refusal("maps", true, true), Some(Refusal::Frozen));
        assert_eq!(rules.refusal("radio", false, false), None);
        assert_eq!(
            rules.refusal("work-notes", true, false),
            Some(Refusal::WorkOff)
        );
        assert_eq!(rules.refusal("work-notes", false, true), None);
        assert_eq!(Refusal::WorkOff.opens(), SPACES);
        assert_eq!(work_original("work-notes"), Some("notes"));
        assert_eq!(work_original("notes"), None);
    }

    #[test]
    fn focus_pauses_the_chosen_and_student_mode_the_rest() {
        let mut rules = Rules::default();
        rules.focus.apps.insert("games".into());
        assert!(!rules.pauses("games", false));
        rules.focus.on = true;
        assert!(rules.pauses("games", false) && !rules.pauses("reader", false));
        assert_eq!(rules.refusal("games", true, true), Some(Refusal::Paused));
        assert_eq!(Refusal::Paused.opens(), VAULT);
        rules.student.allowed.insert("reader".into());
        assert!(rules.pauses("deckard.org.a", true) && !rules.pauses("reader", true));
        // The phone still calls, and Vault still ends it.
        assert!(!rules.pauses("phone", true) && !rules.pauses("vault", true));
    }

    #[test]
    fn student_mode_keeps_its_times() {
        let mut student = Student::default();
        assert!(!student.at(1, 9 * 60));
        student.on = true;
        assert!(student.at(1, 8 * 60) && student.at(5, 16 * 60 + 59));
        assert!(!student.at(1, 17 * 60) && !student.at(0, 9 * 60));
        // Friday night ends on Saturday morning.
        (student.from, student.to) = (22 * 60, 6 * 60);
        assert!(student.at(5, 23 * 60) && student.at(6, 5 * 60));
        assert!(!student.at(6, 23 * 60) && !student.at(1, 5 * 60));
        student.days.insert(7);
        assert!(!student.is_sound());
    }

    #[test]
    fn guarded_apps_stay_in_sight() {
        assert_eq!(Rule::named("guarded"), Some(Rule::Guarded));
        let mut rules = Rules::default();
        rules.list(Rule::Guarded).insert("photos".into());
        assert!(!rules.hidden("photos"));
        assert_eq!(rules.refusal("photos", false, true), None);
        assert!(GUARDABLE.iter().all(|id| CORE.contains(id)));
    }

    #[test]
    fn rules_are_read_back() {
        let mut rules = Rules::default();
        rules.list(Rule::Private).insert("notes".into());
        let json = serde_json::to_string(&rules).unwrap_or_default();
        let read: Rules = serde_json::from_str(&json).unwrap_or_default();
        assert_eq!(read.private, rules.private);
        // A field a later version adds, or one missing, loses nothing.
        let read: Rules =
            serde_json::from_str(r#"{"frozen":["maps"],"new":1}"#).unwrap_or_default();
        assert!(read.frozen.contains("maps"));
    }
}
