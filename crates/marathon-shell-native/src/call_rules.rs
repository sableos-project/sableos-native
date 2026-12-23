//! Which callers ring: the numbers the owner blocked, number ranges, and
//! what happens to callers who hide their number or are in no contact.
//!
//! The Phone app writes the rules; `MarathonShell.qml` hands them over with
//! `Modem.setCallRules`. `Modem` asks before a call rings, so a blocked one
//! never reaches the screen, the ringtone or an app.

use std::sync::{Mutex, MutexGuard, PoisonError};

use marathon_rt::daemon::same_number;
use serde::Deserialize;

/// After an emergency call the emergency service may call back, from any
/// number or none: only numbers blocked one by one stay blocked.
const EMERGENCY_PAUSE_MS: i64 = 24 * 60 * 60 * 1000;

#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Verdict {
    #[default]
    Ring,
    /// Shown, without sound or vibration; logged as missed.
    Quiet,
    /// Ended before it rings; logged as blocked.
    Block,
}

/// As the Phone app stores them. A field it leaves out blocks nothing.
#[derive(Debug, Default, Deserialize)]
#[serde(default)]
struct Rules {
    /// Blocked one by one.
    numbers: Vec<String>,
    /// Blocked by how they start, such as `+1 800`.
    starts: Vec<String>,
    /// Callers who withhold their number.
    hidden: Verdict,
    /// Callers in no contact.
    unknown: Verdict,
}

#[derive(Default)]
struct State {
    rules: Rules,
    /// Every contact's numbers, or `None` until the address book is read:
    /// until then nobody counts as unknown.
    contacts: Option<Vec<String>>,
    emergency_ms: Option<i64>,
}

static STATE: Mutex<State> = Mutex::new(State {
    rules: Rules {
        numbers: Vec::new(),
        starts: Vec::new(),
        hidden: Verdict::Ring,
        unknown: Verdict::Ring,
    },
    contacts: None,
    emergency_ms: None,
});

fn state() -> MutexGuard<'static, State> {
    STATE.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Takes the rules; ones that cannot be read leave the last in place.
pub fn set(json: &str) -> Result<(), serde_json::Error> {
    let rules = if json.trim().is_empty() {
        Rules::default()
    } else {
        serde_json::from_str(json)?
    };
    state().rules = rules;
    Ok(())
}

pub fn set_contacts(numbers: Vec<String>) {
    state().contacts = Some(numbers);
}

pub fn emergency_called(now_ms: i64) {
    state().emergency_ms = Some(now_ms);
}

pub fn verdict(number: &str, now_ms: i64) -> Verdict {
    state().verdict(number, now_ms)
}

/// Whether a caller without a number is worth waiting for: the network may
/// name one moments after the call, and the rules treat the two differently.
pub fn hidden_matters() -> bool {
    state().rules.hidden != Verdict::Ring
}

/// Whether the owner blocked this number or its range, for its texts.
pub fn sender_blocked(number: &str) -> bool {
    let state = state();
    state.rules.names(number) || state.rules.covers(number)
}

impl State {
    fn verdict(&self, number: &str, now_ms: i64) -> Verdict {
        if self.rules.names(number) {
            return Verdict::Block;
        }
        if self
            .emergency_ms
            .is_some_and(|at| (0..EMERGENCY_PAUSE_MS).contains(&(now_ms - at)))
        {
            return Verdict::Ring;
        }
        if !number.chars().any(|c| c.is_ascii_digit()) {
            return self.rules.hidden;
        }
        let known = self
            .contacts
            .as_ref()
            .is_none_or(|c| c.iter().any(|n| same_number(n, number)));
        // A contact rings even from a blocked range.
        if known && self.contacts.is_some() {
            Verdict::Ring
        } else if self.rules.covers(number) {
            Verdict::Block
        } else if known {
            Verdict::Ring
        } else {
            self.rules.unknown
        }
    }
}

impl Rules {
    fn names(&self, number: &str) -> bool {
        self.numbers.iter().any(|n| same_number(n, number))
    }

    fn covers(&self, number: &str) -> bool {
        let number = plain(number);
        self.starts.iter().any(|start| {
            let start = plain(start);
            !start.is_empty() && number.starts_with(&start)
        })
    }
}

/// A number's digits without what a North American one may or may not
/// carry, so `+1 800 555 0100`, `1 800 555 0100` and `800 555 0100` start
/// alike. Any other country's keep their `+`, and match only one with it.
fn plain(number: &str) -> String {
    let digits: String = number.chars().filter(char::is_ascii_digit).collect();
    let international = number.trim_start().starts_with('+');
    // No area code there starts with 1.
    match digits.strip_prefix('1') {
        Some(rest) if !rest.is_empty() => rest.to_owned(),
        _ if international => format!("+{digits}"),
        _ => digits,
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    const NOW: i64 = 1_800_000_000_000;

    fn with(json: &str) -> State {
        State {
            rules: serde_json::from_str(json).unwrap(),
            contacts: Some(vec![
                "+1 800 555 0199".to_owned(),
                "212 555 0142".to_owned(),
            ]),
            emergency_ms: None,
        }
    }

    #[test]
    fn a_blocked_number_is_blocked_however_it_is_written() {
        let state = with(r#"{"numbers": ["(415) 555-0142"]}"#);
        assert_eq!(state.verdict("+14155550142", NOW), Verdict::Block);
        assert_eq!(state.verdict("+14155550143", NOW), Verdict::Ring);
        assert_eq!(state.verdict("", NOW), Verdict::Ring);
    }

    #[test]
    fn a_range_blocks_all_but_contacts() {
        let state = with(r#"{"starts": ["+1 800", "+44"]}"#);
        for number in ["+18005550100", "18005550100", "8005550100", "+442079460001"] {
            assert_eq!(state.verdict(number, NOW), Verdict::Block, "{number}");
        }
        // Area code 440, without a country code, is not +44.
        for number in ["4405550100", "+12125550100", "+18005550199"] {
            assert_eq!(state.verdict(number, NOW), Verdict::Ring, "{number}");
        }
    }

    #[test]
    fn hidden_and_unknown_callers_have_their_own_rule() {
        let state = with(r#"{"hidden": "block", "unknown": "quiet"}"#);
        assert_eq!(state.verdict("", NOW), Verdict::Block);
        assert_eq!(state.verdict("Anonymous", NOW), Verdict::Block);
        assert_eq!(state.verdict("+19175550100", NOW), Verdict::Quiet);
        assert_eq!(state.verdict("+12125550142", NOW), Verdict::Ring);
    }

    #[test]
    fn nobody_is_unknown_before_the_contacts_are_read() {
        let mut state = with(r#"{"unknown": "block", "starts": ["900"]}"#);
        state.contacts = None;
        assert_eq!(state.verdict("+19175550100", NOW), Verdict::Ring);
        assert_eq!(state.verdict("+19005550100", NOW), Verdict::Block);
    }

    #[test]
    fn an_emergency_call_lets_everyone_not_blocked_by_number_through() {
        let mut state = with(
            r#"{"numbers": ["4155550142"], "starts": ["917"], "hidden": "block", "unknown": "block"}"#,
        );
        state.emergency_ms = Some(NOW);
        let later = NOW + 60_000;
        assert_eq!(state.verdict("", later), Verdict::Ring);
        assert_eq!(state.verdict("+19175550100", later), Verdict::Ring);
        assert_eq!(state.verdict("+14155550142", later), Verdict::Block);
        assert_eq!(state.verdict("", NOW + EMERGENCY_PAUSE_MS), Verdict::Block);
    }

    #[test]
    fn rules_that_cannot_be_read_change_nothing() {
        set(r#"{"numbers": ["4155550142"]}"#).unwrap();
        assert!(set("{").is_err());
        assert!(sender_blocked("+14155550142"));
        assert!(!sender_blocked("TMobile"));
        set("").unwrap();
        assert!(!sender_blocked("+14155550142"));
    }
}
