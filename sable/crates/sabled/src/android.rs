//! Android apps under Vault's rules, inside Android.
//!
//! The shell keeps the rules (`app_rules.rs`) and keeps apps from opening;
//! what an Android app does unopened only Android and its network can stop.
//! This runs as root, started when the rules change and when Android starts,
//! and leaves once they are in force:
//!
//! - offline: the app's user id sends nothing, by a table in the network
//!   namespace that Android runs in.
//! - frozen, or paused by Focus or Student mode: Android suspends the app.
//! - asleep: Android does not run it in the background, and it is stopped.

use std::collections::{BTreeMap, BTreeSet};
use std::io::Write;
use std::path::Path;
use std::process::{Command, Stdio};
use std::time::{Duration, SystemTime};

use serde::{Deserialize, Serialize};

use crate::Fault;

/// The phone's owner is its only user; Deckard's own service names it too.
const RULES: &str = "/home/user/.config/marathon/app-rules.json";
/// Touched as Android starts.
const STARTED: &str = "/run/user/1000/sable-android-started";
const APPLIED: &str = "/var/lib/sable/android.json";
/// What the shell puts before an Android app's package.
const ANDROID: &str = "deckard.";
const STARTS_WITHIN: Duration = Duration::from_mins(3);
const LOOK_EVERY: Duration = Duration::from_secs(1);

/// The shell's rules, as far as they concern Android.
#[derive(Default, Deserialize)]
#[serde(default)]
struct Rules {
    offline: BTreeSet<String>,
    frozen: BTreeSet<String>,
    paused: BTreeSet<String>,
    asleep: BTreeSet<String>,
}

/// Packages by what is kept from them.
#[derive(Debug, Default, Deserialize, PartialEq, Eq, Serialize)]
#[serde(default)]
struct Wanted {
    offline: BTreeSet<String>,
    suspended: BTreeSet<String>,
    asleep: BTreeSet<String>,
}

fn is_package(name: &str) -> bool {
    name.starts_with(|c: char| c.is_ascii_alphabetic())
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '.')
}

impl From<&Rules> for Wanted {
    fn from(rules: &Rules) -> Self {
        let packages = |ids: &BTreeSet<String>| {
            ids.iter()
                .filter_map(|id| id.strip_prefix(ANDROID))
                .filter(|name| is_package(name))
                .map(str::to_owned)
                .collect::<BTreeSet<_>>()
        };
        Self {
            offline: packages(&rules.offline),
            suspended: &packages(&rules.frozen) | &packages(&rules.paused),
            asleep: packages(&rules.asleep),
        }
    }
}

/// No rules at all is a phone where Vault was never used; rules that cannot
/// be read are not taken for none.
fn wanted(path: &Path) -> Result<Wanted, Fault> {
    match std::fs::read(path) {
        Ok(bytes) => Ok(Wanted::from(&serde_json::from_slice::<Rules>(&bytes)?)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Wanted::default()),
        Err(e) => Err(e.into()),
    }
}

/// User ids by package, from Android's `packages.list`.
fn user_ids(list: &str) -> BTreeMap<&str, u32> {
    list.lines()
        .filter_map(|line| {
            let mut words = line.split(' ');
            Some((words.next()?, words.next()?.parse().ok()?))
        })
        .collect()
}

/// The table that keeps `ids` off every network but the phone itself.
fn table(ids: &BTreeSet<u32>) -> String {
    // Named first, so that there is one to delete.
    let old = "table inet sable\ndelete table inet sable\n";
    if ids.is_empty() {
        return old.to_owned();
    }
    let ids: Vec<String> = ids.iter().map(u32::to_string).collect();
    let ids = ids.join(", ");
    format!(
        "{old}table inet sable {{
    chain offline {{
        type filter hook output priority 0; policy accept;
        oifname != \"lo\" meta skuid {{ {ids} }} drop
    }}
}}
"
    )
}

/// Each command, for Android, that turns what was `applied` into `wanted`.
/// Everything wanted is said again: a new Android remembers nothing.
fn commands(wanted: &Wanted, applied: &Wanted) -> Vec<Vec<String>> {
    let mut all = Vec::new();
    let mut say = |words: &[&str], package: &str, rest: &[&str]| {
        all.push(
            [words, &[package], rest]
                .concat()
                .into_iter()
                .map(str::to_owned)
                .collect(),
        );
    };
    let suspend = ["/system/bin/pm", "suspend", "--user", "0"];
    let resume = ["/system/bin/pm", "unsuspend", "--user", "0"];
    let background = ["/system/bin/cmd", "appops", "set", "--user", "0"];
    for package in &applied.suspended - &wanted.suspended {
        say(&resume, &package, &[]);
    }
    for package in &wanted.suspended {
        say(&suspend, package, &[]);
    }
    for package in &applied.asleep - &wanted.asleep {
        say(&background, &package, &["RUN_ANY_IN_BACKGROUND", "allow"]);
    }
    for package in &wanted.asleep {
        say(&background, package, &["RUN_ANY_IN_BACKGROUND", "ignore"]);
    }
    for package in &wanted.asleep - &applied.asleep {
        say(
            &["/system/bin/am", "force-stop", "--user", "0"],
            &package,
            &[],
        );
    }
    all
}

/// What `program` prints, or why it failed.
fn output(program: &str, args: &[&str]) -> Result<String, Fault> {
    let done = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .output()?;
    if done.status.success() {
        return Ok(String::from_utf8_lossy(&done.stdout).into_owned());
    }
    let said = String::from_utf8_lossy(&done.stderr);
    Err(format!("{program}: {}, {}", done.status, said.trim()).into())
}

fn in_android(words: &[&str]) -> Result<String, Fault> {
    let mut args = vec!["20", "lxc-attach", "-P", "/var/lib/deckard/lxc"];
    args.extend(["-n", "deckard", "--clear-env", "--"]);
    args.extend(words);
    output("timeout", &args)
}

/// Android's first process, while it runs.
fn android() -> Option<u32> {
    let args = ["-P", "/var/lib/deckard/lxc", "-n", "deckard", "-pH"];
    output("lxc-info", &args).ok()?.trim().parse().ok()
}

fn just_started() -> bool {
    std::fs::metadata(STARTED)
        .and_then(|file| file.modified())
        .is_ok_and(|at| {
            SystemTime::now()
                .duration_since(at)
                .map_or(true, |since| since < STARTS_WITHIN)
        })
}

/// Keeps the offline apps off Android's network.
fn keep_offline(pid: u32, packages: &BTreeSet<String>) -> Result<(), Fault> {
    let ids = if packages.is_empty() {
        BTreeSet::new()
    } else {
        let list = format!("/proc/{pid}/root/data/system/packages.list");
        let list = std::fs::read_to_string(list)?;
        let ids = user_ids(&list);
        packages
            .iter()
            .filter_map(|name| ids.get(name.as_str()).copied())
            .collect()
    };
    let pid = pid.to_string();
    let mut nft = Command::new("nsenter")
        .args(["-t", &pid, "-n", "nft", "-f", "-"])
        .stdin(Stdio::piped())
        .spawn()?;
    if let Some(mut to) = nft.stdin.take() {
        to.write_all(table(&ids).as_bytes())?;
    }
    let status = nft.wait()?;
    if status.success() {
        Ok(())
    } else {
        Err(format!("nft: {status}").into())
    }
}

/// Puts the rules in force in the Android that runs, or is starting.
pub fn guard() -> Result<(), Fault> {
    let mut offline = None;
    loop {
        let wanted = wanted(Path::new(RULES))?;
        let Some(pid) = android() else {
            if !just_started() {
                return Ok(());
            }
            std::thread::sleep(LOOK_EVERY);
            continue;
        };
        // The network first: it needs only Android's files, not Android up.
        if offline.as_ref() != Some(&(pid, wanted.offline.clone())) {
            match keep_offline(pid, &wanted.offline) {
                Ok(()) => offline = Some((pid, wanted.offline.clone())),
                // Android's data is not there yet.
                Err(_) if just_started() => {}
                Err(e) => return Err(e),
            }
        }
        let up = in_android(&["/system/bin/getprop", "sys.boot_completed"])
            .is_ok_and(|said| said.trim() == "1");
        if offline.is_none() || !up {
            if !just_started() {
                return Err("Android did not finish starting".into());
            }
            std::thread::sleep(LOOK_EVERY);
            continue;
        }
        let applied: Wanted = std::fs::read(APPLIED)
            .ok()
            .and_then(|bytes| serde_json::from_slice(&bytes).ok())
            .unwrap_or_default();
        for words in commands(&wanted, &applied) {
            let words: Vec<&str> = words.iter().map(String::as_str).collect();
            // One app that is gone must not keep the rest from their rules.
            if let Err(e) = in_android(&words) {
                marathon_rt::log::warn("android", format_args!("{}: {e}", words.join(" ")));
            }
        }
        std::fs::create_dir_all("/var/lib/sable")?;
        std::fs::write(APPLIED, serde_json::to_vec(&wanted)?)?;
        // Changed meanwhile: systemd does not start this again for that.
        if self::wanted(Path::new(RULES))? == wanted {
            return Ok(());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn set(names: &[&str]) -> BTreeSet<String> {
        names.iter().map(|&name| name.to_owned()).collect()
    }

    #[test]
    fn only_android_packages_are_ruled() -> Result<(), Fault> {
        let rules: Rules = serde_json::from_str(
            r#"{"private":["notes"],"offline":["radio","deckard.org.a"],"frozen":["deckard.org.b"],
                "paused":["deckard.org.c","maps"],"asleep":["deckard.org.d","deckard.; reboot","deckard.--user"]}"#,
        )?;
        let wanted = Wanted::from(&rules);
        assert_eq!(wanted.offline, set(&["org.a"]));
        assert_eq!(wanted.suspended, set(&["org.b", "org.c"]));
        assert_eq!(wanted.asleep, set(&["org.d"]));
        Ok(())
    }

    #[test]
    fn unreadable_rules_are_not_none() -> Result<(), Fault> {
        let dir = tempfile::tempdir()?;
        let path = dir.path().join("rules.json");
        assert_eq!(wanted(&path)?, Wanted::default());
        std::fs::write(&path, "{")?;
        assert!(wanted(&path).is_err());
        Ok(())
    }

    #[test]
    fn undoes_what_is_no_longer_wanted() {
        let applied = Wanted {
            suspended: set(&["org.a", "org.b"]),
            asleep: set(&["org.c", "org.d"]),
            ..Wanted::default()
        };
        let wanted = Wanted {
            suspended: set(&["org.b"]),
            asleep: set(&["org.d", "org.e"]),
            ..Wanted::default()
        };
        let said: Vec<String> = commands(&wanted, &applied)
            .iter()
            .map(|words| words.join(" "))
            .collect();
        assert_eq!(
            said,
            [
                "/system/bin/pm unsuspend --user 0 org.a",
                "/system/bin/pm suspend --user 0 org.b",
                "/system/bin/cmd appops set --user 0 org.c RUN_ANY_IN_BACKGROUND allow",
                "/system/bin/cmd appops set --user 0 org.d RUN_ANY_IN_BACKGROUND ignore",
                "/system/bin/cmd appops set --user 0 org.e RUN_ANY_IN_BACKGROUND ignore",
                "/system/bin/am force-stop --user 0 org.e",
            ]
        );
    }

    #[test]
    fn the_table_names_user_ids() {
        let list = "org.a 10123 0 /data/user/0/org.a default:targetSdkVersion=33 none 0\nbad\n\
                    org.b 10200 0 /data/user/0/org.b default none 0\n";
        let ids = user_ids(list);
        assert_eq!(ids.get("org.a"), Some(&10123));
        assert_eq!(ids.len(), 2);
        let table = table(&ids.into_values().collect());
        assert!(table.contains("meta skuid { 10123, 10200 } drop"));
        assert!(!super::table(&BTreeSet::new()).contains("chain"));
    }
}
