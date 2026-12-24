//! App security: what an Android app can do, and what changed in it since it
//! was last looked at.
//!
//! Android's files are root's. The app asks this service (`apps`), which
//! names the package in a file in the owner's runtime folder; systemd starts
//! `android-app` as root for that file, and its answer is left in
//! `/var/lib/sable`. It only reads, and only what is about the package.

use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use async_io::Timer;
use serde::{Deserialize, Serialize};
use zbus::{fdo, interface};

use crate::service::{self, failed};
use crate::{android, apk, Fault};

/// The phone's owner is its only user.
const ASKED: &str = "/run/user/1000/sable-android-app";
const ANSWER: &str = "/var/lib/sable/android-app.json";
/// What each app was when it was last looked at.
const SEEN: &str = "/var/lib/sable/android-seen";
/// Under the time that the app's own call waits.
const LONGEST: Duration = Duration::from_secs(22);
const MOST_CHANGES: usize = 40;

/// One look at an app.
#[derive(Debug, Default, Clone, Deserialize, Serialize)]
#[serde(default)]
struct Look {
    version: String,
    target: u32,
    signer: String,
    permissions: BTreeSet<String>,
    exposed: BTreeSet<String>,
    powers: BTreeSet<String>,
    trackers: BTreeSet<String>,
}

/// Something that differs from the look before.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize, Serialize)]
struct Change {
    /// Seconds since the epoch.
    at: i64,
    kind: String,
    what: String,
}

#[derive(Default, Deserialize, Serialize)]
#[serde(default)]
struct Seen {
    look: Look,
    /// The newest first.
    changes: Vec<Change>,
}

#[derive(Default, Deserialize, Serialize)]
#[serde(default)]
struct Answer {
    /// The request that it answers.
    to: String,
    error: String,
    #[serde(flatten)]
    look: Look,
    /// The package that installed it; empty for none.
    installer: String,
    signer_name: String,
    granted: BTreeSet<String>,
    native: BTreeSet<String>,
    /// How many tracker libraries are looked for.
    known_trackers: usize,
    /// Never looked at before.
    first: bool,
    changes: Vec<Change>,
}

/// What Android's own record of a package says.
#[derive(Debug, Default, PartialEq, Eq)]
struct Record {
    version: String,
    target: u32,
    granted: BTreeSet<String>,
}

fn record(dump: &str) -> Record {
    let mut record = Record::default();
    for line in dump.lines().map(str::trim) {
        if let Some(version) = line.strip_prefix("versionName=") {
            if record.version.is_empty() {
                version.clone_into(&mut record.version);
            }
        } else if let Some((_, target)) = line.split_once("targetSdk=") {
            if record.target == 0 {
                record.target = target
                    .split(' ')
                    .next()
                    .and_then(|n| n.parse().ok())
                    .unwrap_or_default();
            }
        } else if let Some((name, rest)) = line.split_once(": granted=") {
            if rest.starts_with("true") {
                record.granted.insert(name.to_owned());
            }
        }
    }
    record
}

/// Where `package` is and what installed it, from
/// `package:/data/app/a==/base.apk=org.a  installer=org.store`.
fn listed(list: &str, package: &str) -> Option<(PathBuf, String)> {
    list.lines().find_map(|line| {
        let (file, installer) = line
            .strip_prefix("package:")?
            .split_once("  installer=")
            .unwrap_or((line.strip_prefix("package:")?, ""));
        let (path, name) = file.trim().rsplit_once('=')?;
        let installer = installer.split(' ').next().unwrap_or_default();
        (name == package).then(|| {
            (
                PathBuf::from(path),
                installer.replace("null", "").trim().to_owned(),
            )
        })
    })
}

/// An app's files, its base first.
fn files(base: &Path) -> Result<Vec<PathBuf>, Fault> {
    let mut rest = Vec::new();
    for entry in std::fs::read_dir(base.parent().ok_or("no folder")?)? {
        let path = entry?.path();
        if path != base && path.extension().is_some_and(|e| e == "apk") {
            rest.push(path);
        }
    }
    rest.sort();
    rest.insert(0, base.to_owned());
    Ok(rest)
}

/// What is not in `now` as it was in `before`.
fn changes(before: &Look, now: &Look, at: i64) -> Vec<Change> {
    let mut all = Vec::new();
    let mut say = |kind: &str, what: &str| {
        all.push(Change {
            at,
            kind: kind.to_owned(),
            what: what.to_owned(),
        });
    };
    if !before.signer.is_empty() && before.signer != now.signer {
        say("signer", "");
    }
    for (kind, old, new) in [
        ("power", &before.powers, &now.powers),
        ("tracker", &before.trackers, &now.trackers),
        ("permission", &before.permissions, &now.permissions),
        ("exposed", &before.exposed, &now.exposed),
    ] {
        for what in new - old {
            say(kind, &what);
        }
        for what in old - new {
            say(&format!("no-{kind}"), &what);
        }
    }
    if now.target < before.target {
        say("target", &now.target.to_string());
    }
    if before.version != now.version {
        say("version", &now.version);
    }
    all
}

/// Puts `look` where the last one was; whether there was none, and what
/// changed since the first.
fn keep(folder: &Path, package: &str, look: &Look, at: i64) -> Result<(bool, Vec<Change>), Fault> {
    let path = folder.join(format!("{package}.json"));
    let old: Option<Seen> = match std::fs::read(&path) {
        Ok(bytes) => serde_json::from_slice(&bytes).ok(),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
        Err(e) => return Err(e.into()),
    };
    let first = old.is_none();
    let mut all = Vec::new();
    if let Some(old) = old {
        all = changes(&old.look, look, at);
        all.extend(old.changes);
        all.truncate(MOST_CHANGES);
    }
    std::fs::create_dir_all(folder)?;
    let seen = Seen {
        look: look.clone(),
        changes: all.clone(),
    };
    marathon_rt::fs::write_private(&path, &serde_json::to_vec(&seen)?)?;
    Ok((first, all))
}

fn look(package: &str) -> Result<Answer, Fault> {
    if !android::is_package(package) {
        return Err("no such app".into());
    }
    let pid = android::pid().ok_or("asleep")?;
    let list = android::run(&[
        "/system/bin/pm",
        "list",
        "packages",
        "-f",
        "-i",
        "--user",
        "0",
        package,
    ])?;
    let (base, installer) = listed(&list, package).ok_or("no such app")?;
    let root = PathBuf::from(format!("/proc/{pid}/root"));
    let base = root.join(base.strip_prefix("/")?);
    let read = apk::read(&files(&base)?)?;
    let dump = android::run(&["/system/bin/dumpsys", "package", package])?;
    let record = record(&dump);
    let (signer, signer_name) = read.signer.map_or_default(|s| (s.digest, s.name));
    let look = Look {
        version: record.version,
        target: record.target,
        signer,
        permissions: read.permissions,
        exposed: read.exposed,
        powers: read.powers,
        trackers: read.trackers,
    };
    let now = jiff::Timestamp::now().as_second();
    let (first, changes) = keep(Path::new(SEEN), package, &look, now)?;
    Ok(Answer {
        granted: record
            .granted
            .intersection(&look.permissions)
            .cloned()
            .collect(),
        look,
        installer,
        signer_name,
        native: read.native,
        known_trackers: apk::TRACKERS.len(),
        first,
        changes,
        ..Answer::default()
    })
}

/// Root's part: answers what was asked, until nothing new is.
pub fn answer() -> Result<(), Fault> {
    let mut last = String::new();
    loop {
        let asked = std::fs::read_to_string(ASKED)?;
        if asked == last {
            return Ok(());
        }
        let (to, package) = asked.trim().split_once(' ').ok_or("nothing asked")?;
        let mut answer = look(package).unwrap_or_else(|e| Answer {
            error: e.to_string(),
            ..Answer::default()
        });
        to.clone_into(&mut answer.to);
        let new = format!("{ANSWER}.new");
        std::fs::write(&new, serde_json::to_vec(&answer)?)?;
        std::fs::rename(&new, ANSWER)?;
        last = asked;
    }
}

struct Apps {
    /// One at a time: there is one file to ask in.
    asking: async_lock::Mutex<()>,
}

#[interface(name = "org.sableos.Apps1")]
impl Apps {
    /// All that is known of an app, named as the shell names it.
    async fn look(&self, id: String) -> fdo::Result<String> {
        service::used();
        let package = id.strip_prefix("deckard.").unwrap_or(&id).to_owned();
        if !android::is_package(&package) {
            return Err(failed("no such app"));
        }
        let _one = self.asking.lock().await;
        let to = jiff::Timestamp::now().as_nanosecond().to_string();
        std::fs::write(ASKED, format!("{to} {package}")).map_err(failed)?;
        let start = Instant::now();
        while start.elapsed() < LONGEST {
            Timer::after(Duration::from_millis(150)).await;
            let Ok(text) = std::fs::read_to_string(ANSWER) else {
                continue;
            };
            let said: BTreeMap<String, serde_json::Value> =
                serde_json::from_str(&text).map_err(failed)?;
            if said.get("to").and_then(|t| t.as_str()) == Some(&to) {
                return Ok(text);
            }
        }
        Err(failed("no answer"))
    }
}

pub async fn serve() -> Result<(), Fault> {
    let asking = async_lock::Mutex::new(());
    service::serve("Apps", Apps { asking }).await
}

#[cfg(test)]
mod tests {
    use super::*;

    fn set(names: &[&str]) -> BTreeSet<String> {
        names.iter().map(|&n| n.to_owned()).collect()
    }

    #[test]
    fn finds_the_package_among_those_like_it() {
        let list = "package:/data/app/~~a==/org.a.b-c==/base.apk=org.a.b  installer=null\n\
                    package:/data/app/~~d==/org.a-e==/base.apk=org.a  installer=com.aurora.store\n";
        assert_eq!(
            listed(list, "org.a"),
            Some((
                "/data/app/~~d==/org.a-e==/base.apk".into(),
                "com.aurora.store".into()
            ))
        );
        assert_eq!(listed(list, "org.a.b").map(|l| l.1), Some(String::new()));
        assert_eq!(listed(list, "org"), None);
    }

    /// `LOOK_APK=file cargo test -- --ignored --nocapture`: what is read
    /// from a real app.
    #[test]
    #[ignore = "needs an app"]
    fn reads_a_real_app() -> Result<(), Fault> {
        let apk = apk::read(&[std::env::var("LOOK_APK")?])?;
        assert!(apk.signer.is_some(), "{apk:#?}");
        marathon_rt::log::warn("apk", format_args!("{apk:#?}"));
        Ok(())
    }

    #[test]
    fn reads_androids_record() {
        let dump = "Packages:\n  Package [org.a] (1f):\n    versionCode=12 minSdk=24 targetSdk=34\n    \
                    versionName=1.2\n    install permissions:\n      android.permission.INTERNET: granted=true\n    \
                    User 0: installed=true\n      runtime permissions:\n        \
                    android.permission.CAMERA: granted=false, flags=[ USER_SET ]\n        \
                    android.permission.READ_CONTACTS: granted=true, flags=[ ]\n\
                    Hidden system packages:\n    versionName=1.0\n";
        assert_eq!(
            record(dump),
            Record {
                version: "1.2".into(),
                target: 34,
                granted: set(&[
                    "android.permission.INTERNET",
                    "android.permission.READ_CONTACTS"
                ]),
            }
        );
    }

    #[test]
    fn tells_what_changed_since_the_last_look() -> Result<(), Fault> {
        let folder = tempfile::tempdir()?;
        let old = Look {
            version: "1".into(),
            target: 34,
            signer: "aa".into(),
            permissions: set(&["p.A", "p.B"]),
            ..Look::default()
        };
        let new = Look {
            version: "2".into(),
            target: 33,
            signer: "bb".into(),
            permissions: set(&["p.B", "p.C"]),
            trackers: set(&["Adjust"]),
            ..Look::default()
        };
        assert_eq!(keep(folder.path(), "org.a", &old, 1)?, (true, vec![]));
        assert_eq!(keep(folder.path(), "org.a", &old, 2)?, (false, vec![]));
        let (_, told) = keep(folder.path(), "org.a", &new, 3)?;
        let told: Vec<(&str, &str)> = told
            .iter()
            .map(|c| (c.kind.as_str(), c.what.as_str()))
            .collect();
        assert_eq!(
            told,
            [
                ("signer", ""),
                ("tracker", "Adjust"),
                ("permission", "p.C"),
                ("no-permission", "p.A"),
                ("target", "33"),
                ("version", "2"),
            ]
        );
        assert_eq!(keep(folder.path(), "org.a", &new, 4)?.1.len(), 6, "kept");
        Ok(())
    }
}
