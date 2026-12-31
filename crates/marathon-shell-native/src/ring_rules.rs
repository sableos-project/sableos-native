//! What a call rings with: the ringtone and vibration of a person, of the
//! favourites, of callers in no contact and of everyone, each with either
//! SIM or with one.
//!
//! Phone and Contacts set the rules through `Telephony1`; the shell asks
//! `Modem` when a call rings. A SIM's own ringtone is kept by `cards`.

use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard, PoisonError};

use marathon_rt::daemon::same_number;
use marathon_rt::sims;
use serde::{Deserialize, Serialize};

use crate::log;

/// Whom a rule is for.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Group {
    /// The contact with one of the rule's numbers.
    #[default]
    Person,
    Favourites,
    /// Callers in no contact, and hidden ones.
    Unknown,
    All,
}

impl Group {
    pub fn named(name: &str) -> Option<Self> {
        Some(match name {
            "person" => Self::Person,
            "favourites" => Self::Favourites,
            "unknown" => Self::Unknown,
            "all" => Self::All,
            _ => return None,
        })
    }
}

#[derive(Clone, Debug, Default, Deserialize, PartialEq, Eq, Serialize)]
#[serde(default)]
pub struct Rule {
    pub group: Group,
    /// All of a person's numbers when it was made.
    pub numbers: Vec<String>,
    /// The ICCID of the SIM it is for, "" for either.
    pub sim: String,
    /// A sound's address, "" to leave it to the next rule.
    pub tone: String,
    /// One of `VIBRATIONS`, "" to leave it to the next rule.
    pub vibration: String,
}

impl Rule {
    fn same_whom(&self, other: &Self) -> bool {
        self.group == other.group
            && self.sim == other.sim
            && (self.group != Group::Person || share(&self.numbers, &other.numbers))
    }
}

/// Vibrate, pause, … in ms, over and over while it rings. The first is the
/// one without a rule.
pub const VIBRATIONS: [(&str, &[i32]); 6] = [
    ("long", &[1000, 500]),
    ("single", &[400, 1200]),
    ("double", &[180, 120, 180, 1100]),
    ("quick", &[120, 280]),
    ("heartbeat", &[90, 140, 220, 900]),
    ("none", &[]),
];
/// Longer than networks let a phone ring.
const RINGS_MS: i32 = 90_000;

/// A contact as far as ringing goes.
pub struct Person {
    pub numbers: Vec<String>,
    pub favourite: bool,
}

struct State {
    /// `None` until the file is read.
    rules: Option<Vec<Rule>>,
    /// `None` until the address book is: until then nobody is unknown.
    people: Option<Vec<Person>>,
}

static STATE: Mutex<State> = Mutex::new(State {
    rules: None,
    people: None,
});

fn state() -> MutexGuard<'static, State> {
    STATE.lock().unwrap_or_else(PoisonError::into_inner)
}

fn file() -> PathBuf {
    marathon_rt::dirs::data().join("marathon/ring-rules.json")
}

fn kept(state: &mut State) -> &mut Vec<Rule> {
    state.rules.get_or_insert_with(|| {
        std::fs::read_to_string(file())
            .ok()
            .and_then(|text| {
                serde_json::from_str(&text)
                    .inspect_err(|e| log::warn("ringing", format_args!("the rules: {e}")))
                    .ok()
            })
            .unwrap_or_default()
    })
}

pub fn rules() -> Vec<Rule> {
    kept(&mut state()).clone()
}

pub fn set_people(people: Vec<Person>) {
    state().people = Some(people);
}

/// Keeps `rule` in place of the one there was for the same callers and SIM;
/// with neither ringtone nor vibration there is none.
pub fn keep(rule: Rule) -> std::io::Result<()> {
    let mut state = state();
    let rules = kept(&mut state);
    change(rules, rule);
    let text = serde_json::to_string(rules)?;
    sims::keep(&file(), &text)
}

fn change(rules: &mut Vec<Rule>, rule: Rule) {
    rules.retain(|r| !r.same_whom(&rule));
    if !(rule.tone.is_empty() && rule.vibration.is_empty()) {
        rules.push(rule);
    }
}

/// The ringtone and the vibration's name for a call from `number` to the SIM
/// with this ICCID, each "" for the phone's. `there` tells whether a sound
/// still is.
pub fn pick(number: &str, sim: &str, there: impl Fn(&str) -> bool) -> (String, String) {
    let mut state = state();
    kept(&mut state);
    choose(
        state.rules.as_deref().unwrap_or_default(),
        state.people.as_deref(),
        number,
        sim,
        there,
    )
}

/// How long to vibrate and pause for a vibration's name; nothing for none.
pub fn vibration(name: &str) -> &'static [i32] {
    VIBRATIONS
        .iter()
        .find(|(n, _)| *n == name)
        .unwrap_or(&VIBRATIONS[0])
        .1
}

/// `pattern` for as long as a call rings.
pub fn ringing(pattern: &[i32]) -> Vec<i32> {
    let once: i32 = pattern.iter().sum();
    if once <= 0 {
        return Vec::new();
    }
    let times = usize::try_from(RINGS_MS / once).unwrap_or_default();
    pattern.repeat(times)
}

fn share(some: &[String], others: &[String]) -> bool {
    some.iter()
        .any(|a| others.iter().any(|b| same_number(a, b)))
}

fn choose(
    rules: &[Rule],
    people: Option<&[Person]>,
    number: &str,
    sim: &str,
    there: impl Fn(&str) -> bool,
) -> (String, String) {
    let person = people
        .unwrap_or_default()
        .iter()
        .find(|p| p.numbers.iter().any(|n| same_number(n, number)));
    let number = [number.to_owned()];
    let numbers = person.map_or(&number[..], |p| &p.numbers);
    let applies = |group| match group {
        Group::Favourites => person.is_some_and(|p| p.favourite),
        Group::Unknown => people.is_some() && person.is_none(),
        // Whether it is this person comes with their numbers.
        Group::Person | Group::All => true,
    };
    // Who calls counts before which SIM, but for the favourites' rule for a
    // SIM, which goes before a person's for either.
    let order = [
        (Group::Person, sim),
        (Group::Favourites, sim),
        (Group::Person, ""),
        (Group::Favourites, ""),
        (Group::Unknown, sim),
        (Group::Unknown, ""),
        (Group::All, sim),
        (Group::All, ""),
    ];
    let found: Vec<&Rule> = order
        .iter()
        .filter(|(group, _)| applies(*group))
        .filter_map(|(group, sim)| {
            rules.iter().find(|r| {
                r.group == *group
                    && r.sim == *sim
                    && (*group != Group::Person || share(&r.numbers, numbers))
            })
        })
        .collect();
    let first = |value: fn(&Rule) -> &str, good: &dyn Fn(&str) -> bool| {
        found
            .iter()
            .map(|r| value(r))
            .find(|v| !v.is_empty() && good(v))
            .unwrap_or_default()
            .to_owned()
    };
    (
        first(|r| &r.tone, &there),
        first(|r| &r.vibration, &|_| true),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    const MOM: &str = "+1 212 555 0142";

    fn rule(group: Group, sim: &str, tone: &str, vibration: &str) -> Rule {
        Rule {
            group,
            numbers: if group == Group::Person {
                vec![MOM.to_owned()]
            } else {
                Vec::new()
            },
            sim: sim.to_owned(),
            tone: tone.to_owned(),
            vibration: vibration.to_owned(),
        }
    }

    fn people() -> Vec<Person> {
        vec![
            Person {
                numbers: vec!["(212) 555-0142".to_owned(), "646 555 0100".to_owned()],
                favourite: true,
            },
            Person {
                numbers: vec!["917 555 0111".to_owned()],
                favourite: false,
            },
        ]
    }

    fn tone(rules: &[Rule], number: &str, sim: &str) -> String {
        choose(rules, Some(&people()), number, sim, |_| true).0
    }

    #[test]
    fn the_nearest_rule_rings() {
        let mut rules = vec![
            rule(Group::All, "", "all", ""),
            rule(Group::All, "work", "all-work", ""),
            rule(Group::Unknown, "", "unknown", ""),
            rule(Group::Unknown, "work", "unknown-work", ""),
            rule(Group::Favourites, "", "favourites", ""),
            rule(Group::Person, "", "mom", ""),
            rule(Group::Favourites, "work", "favourites-work", ""),
            rule(Group::Person, "work", "mom-work", ""),
        ];
        // By any of their numbers, not only the one the rule was made with.
        assert_eq!(tone(&rules, "+16465550100", "work"), "mom-work");
        assert_eq!(tone(&rules, "+16465550100", "home"), "mom");
        rules.pop();
        assert_eq!(tone(&rules, "2125550142", "work"), "favourites-work");
        assert_eq!(tone(&rules, "9175550111", "work"), "all-work");
        assert_eq!(tone(&rules, "9175550111", "home"), "all");
        assert_eq!(tone(&rules, "3475550199", "work"), "unknown-work");
        assert_eq!(tone(&rules, "", "home"), "unknown");
        assert_eq!(tone(&[], "", "home"), "");
    }

    #[test]
    fn ringtone_and_vibration_are_found_each_by_itself() {
        let rules = [
            rule(Group::Person, "work", "gone", "double"),
            rule(Group::Person, "", "mom", "single"),
        ];
        let there = |tone: &str| tone != "gone";
        assert_eq!(
            choose(&rules, Some(&people()), MOM, "work", there),
            ("mom".to_owned(), "double".to_owned())
        );
    }

    #[test]
    fn nobody_is_unknown_before_the_contacts_are_read() {
        let rules = [
            rule(Group::Unknown, "", "unknown", ""),
            rule(Group::Person, "", "mom", ""),
        ];
        assert_eq!(choose(&rules, None, "3475550199", "", |_| true).0, "");
        assert_eq!(choose(&rules, None, MOM, "", |_| true).0, "mom");
    }

    #[test]
    fn one_rule_for_the_same_callers_and_sim() {
        let mut rules = Vec::new();
        change(&mut rules, rule(Group::Person, "", "a", ""));
        change(&mut rules, rule(Group::Person, "work", "b", ""));
        change(&mut rules, rule(Group::Person, "", "c", ""));
        assert_eq!(rules.len(), 2);
        change(&mut rules, rule(Group::Person, "", "", ""));
        assert_eq!(rules, [rule(Group::Person, "work", "b", "")]);
    }

    #[test]
    fn it_vibrates_as_long_as_it_rings() {
        let long = ringing(vibration(""));
        assert_eq!(&long[..4], [1000, 500, 1000, 500]);
        assert_eq!(long.iter().sum::<i32>(), RINGS_MS);
        assert_eq!(ringing(vibration("none")), Vec::<i32>::new());
    }
}
