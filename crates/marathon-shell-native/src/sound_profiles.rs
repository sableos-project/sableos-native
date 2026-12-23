//! What each sound profile lets through. A profile is about calls and
//! alerts: music, alarms and the volume keep their own levels in all of them.

use std::sync::atomic::{AtomicUsize, Ordering};

/// The profiles, as `audio/audioProfile` keeps them. The first four are
/// Marathon's.
pub const NAMES: [&str; 6] = ["silent", "vibrate", "normal", "loud", "calls", "bedside"];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[allow(clippy::struct_excessive_bools, reason = "one switch per effect")]
pub struct Plan {
    pub calls_ring: bool,
    pub alerts_sound: bool,
    pub calls_buzz: bool,
    pub alerts_buzz: bool,
    /// An alert may turn the screen on.
    pub alerts_light: bool,
    /// Rings and sounds at full level, whatever the settings say.
    pub full: bool,
}

pub fn plan(profile: &str) -> Plan {
    let normal = Plan {
        calls_ring: true,
        alerts_sound: true,
        calls_buzz: true,
        alerts_buzz: true,
        alerts_light: true,
        full: false,
    };
    match profile {
        "loud" => Plan {
            full: true,
            ..normal
        },
        "vibrate" => Plan {
            calls_ring: false,
            alerts_sound: false,
            ..normal
        },
        "calls" => Plan {
            alerts_sound: false,
            alerts_buzz: false,
            ..normal
        },
        "silent" | "bedside" => Plan {
            calls_ring: false,
            alerts_sound: false,
            calls_buzz: false,
            alerts_buzz: false,
            alerts_light: false,
            full: false,
        },
        // One this version does not know must not lose a call.
        _ => normal,
    }
}

/// The one in use, as its place in `NAMES`.
static CURRENT: AtomicUsize = AtomicUsize::new(2);

pub fn set_current(profile: &str) {
    let place = NAMES.iter().position(|n| *n == profile).unwrap_or(2);
    CURRENT.store(place, Ordering::Relaxed);
}

pub fn current() -> Plan {
    plan(NAMES[CURRENT.load(Ordering::Relaxed)])
}

impl Plan {
    pub fn level(self, set: f64) -> f64 {
        if self.full {
            1.0
        } else {
            set
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{current, plan, set_current, NAMES};

    #[test]
    fn each_profile_lets_through_what_it_says() {
        let through = |name| {
            let p = plan(name);
            (p.calls_ring, p.alerts_sound, p.calls_buzz, p.alerts_buzz)
        };
        assert_eq!(through("normal"), (true, true, true, true));
        assert_eq!(through("loud"), (true, true, true, true));
        assert_eq!(through("vibrate"), (false, false, true, true));
        assert_eq!(through("calls"), (true, false, true, false));
        assert_eq!(through("silent"), (false, false, false, false));
        assert_eq!(through("bedside"), (false, false, false, false));
        assert_eq!(through("party"), through("normal"));
    }

    #[test]
    fn the_current_one_is_normal_until_a_known_one_is_set() {
        assert_eq!(current(), plan("normal"));
        for name in NAMES {
            set_current(name);
            assert_eq!(current(), plan(name), "{name}");
        }
        set_current("party");
        assert_eq!(current(), plan("normal"));
    }

    #[test]
    fn only_loud_overrides_the_level() {
        assert!((plan("loud").level(0.4) - 1.0).abs() < f64::EPSILON);
        assert!((plan("normal").level(0.4) - 0.4).abs() < f64::EPSILON);
    }
}
