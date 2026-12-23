//! What each sound profile lets through, and the volume and tones of those
//! that sound. A profile is about calls and alerts: music, alarms and the
//! volume keep their own levels in all of them.

use std::collections::BTreeMap;
use std::sync::atomic::{AtomicUsize, Ordering};

use serde::{Deserialize, Serialize};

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
}

pub fn plan(profile: &str) -> Plan {
    let normal = Plan {
        calls_ring: true,
        alerts_sound: true,
        calls_buzz: true,
        alerts_buzz: true,
        alerts_light: true,
    };
    match profile {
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

/// How a profile sounds: the settings' ringtone and alert, and their levels.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Sounds {
    pub ringtone: String,
    pub ringtone_volume: f64,
    pub alert: String,
    pub alert_volume: f64,
}

/// The sounds of the profiles not in use. The settings hold those of the one
/// that is, so whatever changes them changes that profile's.
#[derive(Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Kept {
    /// The one the settings' sounds are of; "" for Normal.
    of: String,
    sounds: BTreeMap<String, Sounds>,
}

impl Kept {
    /// Where the settings keep this.
    pub const KEY: &'static str = "sable/profileSounds";

    pub fn read(json: &str) -> Self {
        serde_json::from_str(json).unwrap_or_default()
    }

    /// `profile` comes into use after `now`: the sounds the settings take, if
    /// others. A profile that makes none leaves them as they are.
    pub fn switch(&mut self, profile: &str, now: Sounds) -> Option<Sounds> {
        let of = if self.of.is_empty() {
            "normal"
        } else {
            &self.of
        };
        if of == profile || !["normal", "loud", "calls"].contains(&profile) {
            return None;
        }
        let before = std::mem::replace(&mut self.of, profile.to_owned());
        let before = if before.is_empty() {
            "normal".into()
        } else {
            before
        };
        self.sounds.insert(before, now.clone());
        let new = self.sounds.remove(profile).unwrap_or_else(|| {
            // Until the owner sets them: Normal's, and Loud as loud as can be.
            let mut new = self.sounds.get("normal").cloned().unwrap_or(now);
            if profile == "loud" {
                (new.ringtone_volume, new.alert_volume) = (1.0, 1.0);
            }
            new
        });
        Some(new)
    }
}

#[cfg(test)]
mod tests {
    use super::{current, plan, set_current, Kept, Sounds, NAMES};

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

    fn sounds(tone: &str, level: f64) -> Sounds {
        Sounds {
            ringtone: tone.into(),
            ringtone_volume: level,
            alert: "ping".into(),
            alert_volume: level,
        }
    }

    #[test]
    fn each_profile_keeps_its_own_sounds() {
        let mut kept = Kept::default();
        // Loud starts as Normal's tones at full level.
        assert_eq!(
            kept.switch("loud", sounds("bells", 0.5)),
            Some(sounds("bells", 1.0))
        );
        // Changed while in use, then through a profile without sounds.
        assert_eq!(kept.switch("silent", sounds("horn", 0.9)), None);
        assert_eq!(
            kept.switch("normal", sounds("horn", 0.9)),
            Some(sounds("bells", 0.5))
        );
        assert_eq!(kept.switch("normal", sounds("bells", 0.5)), None);
        assert_eq!(
            kept.switch("calls", sounds("bells", 0.4)),
            Some(sounds("bells", 0.4))
        );
        let json = serde_json::to_string(&kept).unwrap_or_default();
        assert_eq!(
            Kept::read(&json).switch("loud", sounds("bells", 0.2)),
            Some(sounds("horn", 0.9))
        );
        assert_eq!(Kept::read("nonsense"), Kept::default());
    }
}
