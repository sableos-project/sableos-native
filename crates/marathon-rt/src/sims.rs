//! The phone's SIMs: which slot a modem of `ModemManager` is, the SIM the
//! person chose for calls, texts and mobile data, and the rules by which one
//! is taken and its service told (`sable/docs/SIMS.md`). The shell writes the
//! choice; marathon-telephonyd reads it for texts. Neither has rules of its own.

use std::collections::HashMap;
use std::fmt::Write as _;
use std::path::{Path, PathBuf};

use zbus::OwnedVariant as OwnedValue;

/// A modem's slot from its `Device`: one modem with two SIMs is two of
/// `ModemManager`'s, the second one's device named after the first's.
pub fn slot(device: &str) -> i32 {
    if device.ends_with("-sim2") {
        2
    } else {
        1
    }
}

/// The SIM to use where the one in `wanted` is: that one if it is among the
/// `usable`, those in the phone and switched on, else the only other. 0, to
/// ask, stays so while there are two to choose from.
pub fn settle(wanted: i32, usable: &[i32]) -> i32 {
    match usable {
        [] => wanted,
        [only] => *only,
        _ if wanted == 0 || usable.contains(&wanted) => wanted,
        [first, ..] => *first,
    }
}

/// How calls and texts of a SIM go now, as all that shows it is told: "off",
/// "mobile" by its own network, "wifi" or "sim" over the internet, or not:
/// "connecting" or "failed" to sign in there, or "none". `way` is the way over
/// the internet and `way_state` how that goes, as sable-wificalling has them.
pub fn service<'a>(off: bool, registered: bool, way: &'a str, way_state: &'a str) -> &'a str {
    match way_state {
        _ if off => "off",
        "on" => way,
        _ if registered => "mobile",
        "connecting" | "failed" => way_state,
        _ => "none",
    }
}

/// The SIM slot for each use; 0 for calls or texts is to ask every time.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Choice {
    pub calls: i32,
    pub texts: i32,
    pub data: i32,
    /// The slot of the SIM that is switched off, 0 with both on. Never the
    /// one for mobile data.
    pub off: i32,
    /// 1 to move mobile data to the other SIM while its own has no service.
    pub failover: i32,
}

impl Default for Choice {
    fn default() -> Self {
        Self {
            calls: 1,
            texts: 1,
            data: 1,
            off: 0,
            failover: 0,
        }
    }
}

fn file() -> PathBuf {
    crate::dirs::state().join("marathon/sims")
}

impl Choice {
    fn parse(text: &str) -> Self {
        let mut choice = Self::default();
        for line in text.lines() {
            if let Some((kind, slot)) = line.split_once('=') {
                if let Ok(slot) = slot.trim().parse() {
                    choice.set(kind.trim(), slot);
                }
            }
        }
        choice
    }

    /// Sets the SIM for "calls", "texts" or "data", or the one that is "off";
    /// whether that changed it. Choosing the off one for data switches it on.
    pub fn set(&mut self, kind: &str, slot: i32) -> bool {
        let (field, least) = match kind {
            "calls" => (&mut self.calls, 0),
            "texts" => (&mut self.texts, 0),
            "data" => (&mut self.data, 1),
            "off" if slot != self.data => (&mut self.off, 0),
            "failover" if (0..=1).contains(&slot) => (&mut self.failover, 0),
            _ => return false,
        };
        let changed = (least..=2).contains(&slot) && *field != slot;
        if changed {
            *field = slot;
            if self.off == self.data {
                self.off = 0;
            }
        }
        changed
    }

    /// The first SIM for everything until the person chose.
    pub fn load() -> Self {
        Self::parse(&std::fs::read_to_string(file()).unwrap_or_default())
    }

    /// The SIM for a text to someone, 0 to ask: that of the `last` message
    /// with them, whose number they know, else the one for texts.
    pub fn for_text(self, last: Option<i32>) -> i32 {
        last.unwrap_or(self.texts)
    }

    pub fn save(self) -> std::io::Result<()> {
        keep(
            &file(),
            &format!(
                "calls={}\ntexts={}\ndata={}\noff={}\nfailover={}\n",
                self.calls, self.texts, self.data, self.off, self.failover
            ),
        )
    }
}

/// Writes a small file whole or not at all, if it says something else.
pub fn keep(path: &Path, text: &str) -> std::io::Result<()> {
    if std::fs::read_to_string(path).is_ok_and(|now| now == text) {
        return Ok(());
    }
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let new = path.with_extension("new");
    std::fs::write(&new, text)?;
    std::fs::rename(new, path)
}

/// What tells a SIM's carrier: the MCC+MNC, and for a carrier on another's
/// network the group, the name or the subscriber's number.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Card {
    pub operator: String,
    pub imsi: String,
    /// In hexadecimal, as Android's carrier list has it.
    pub group: String,
    pub name: String,
}

impl Card {
    /// From the properties of `ModemManager`'s SIM.
    pub fn read(properties: &HashMap<String, OwnedValue>) -> Self {
        let text = |key: &str| {
            properties
                .get(key)
                .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
                .unwrap_or_default()
        };
        let mut card = Self {
            operator: text("OperatorIdentifier"),
            imsi: text("Imsi"),
            group: String::new(),
            name: text("OperatorName"),
        };
        let group = properties
            .get("Gid1")
            .and_then(|v| Vec::<u8>::try_from(v.try_clone().ok()?).ok());
        for byte in group.unwrap_or_default() {
            // Writing to a String cannot fail.
            write!(card.group, "{byte:02x}").ok();
        }
        card
    }

    /// Whether a row for a carrier on another's network is for this SIM, by
    /// Android's rules: a group by how it starts, a name as it is, a
    /// subscriber's number by its first digits with x for any.
    pub fn is_for(&self, kind: &str, wanted: &str) -> bool {
        if wanted.is_empty() {
            return false;
        }
        match kind.to_ascii_lowercase().as_str() {
            "gid" => self.group.starts_with(&wanted.to_ascii_lowercase()),
            "spn" => self.name.eq_ignore_ascii_case(wanted),
            "imsi" => {
                self.imsi.len() >= wanted.len()
                    && (wanted.bytes().zip(self.imsi.bytes()))
                        .all(|(w, digit)| w.eq_ignore_ascii_case(&b'x') || w == digit)
            }
            _ => false,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{service, settle, slot, Card, Choice};

    #[test]
    fn a_sim_that_is_off_or_out_gives_way_to_the_only_other() {
        assert_eq!(settle(2, &[1, 2]), 2);
        assert_eq!(settle(2, &[1]), 1);
        assert_eq!(settle(1, &[2]), 2);
        assert_eq!(settle(0, &[1, 2]), 0);
        assert_eq!(settle(0, &[2]), 2);
        assert_eq!(settle(2, &[]), 2);
    }

    #[test]
    fn a_sims_service_is_one_word() {
        assert_eq!(service(true, true, "wifi", "on"), "off");
        assert_eq!(service(false, true, "", ""), "mobile");
        assert_eq!(service(false, false, "wifi", "on"), "wifi");
        // Roaming, its calls go over the internet all the same.
        assert_eq!(service(false, true, "sim", "on"), "sim");
        assert_eq!(service(false, true, "wifi", "connecting"), "mobile");
        assert_eq!(service(false, false, "wifi", "connecting"), "connecting");
        assert_eq!(service(false, false, "wifi", "failed"), "failed");
        assert_eq!(service(false, false, "", ""), "none");
    }

    #[test]
    fn the_sim_for_data_is_never_off() {
        let mut choice = Choice::default();
        assert!(!choice.set("off", 1));
        assert!(choice.set("off", 2));
        assert_eq!(Choice::parse("data=1\noff=2\n").off, 2);
        assert!(choice.set("data", 2));
        assert_eq!((choice.data, choice.off), (2, 0));
    }

    #[test]
    fn a_card_is_told_by_its_group_name_or_number() {
        let card = Card {
            operator: "310240".to_owned(),
            imsi: "310240123".to_owned(),
            group: "4276ffff".to_owned(),
            name: "Fi".to_owned(),
        };
        assert!(card.is_for("GID", "4276"));
        assert!(card.is_for("spn", "FI"));
        assert!(card.is_for("imsi", "310240x2"));
        assert!(!card.is_for("gid", "4277"));
        assert!(!card.is_for("gid", ""));
        assert!(!card.is_for("", "4276"));
    }

    #[test]
    fn a_device_names_its_slot() {
        assert_eq!(slot("mtk-ccci"), 1);
        assert_eq!(slot("mtk-ccci-sim2"), 2);
        assert_eq!(slot("/sys/devices/platform/soc"), 1);
    }

    #[test]
    fn a_choice_is_read_back_and_nonsense_left_out() {
        let choice = Choice::parse("calls=2\nfax=2\ntexts=7\ndata = 2\n");
        assert_eq!((choice.calls, choice.texts, choice.data), (2, 1, 2));
        // An earlier version kept since when, too.
        let choice = Choice::parse("texts=2\ntexts_since=50\n");
        assert_eq!(choice.for_text(None), 2);
        assert_eq!(choice.for_text(Some(1)), 1);
        let mut choice = Choice::default();
        assert!(choice.set("texts", 2));
        assert!(!choice.set("texts", 2));
        assert!(!choice.set("texts", 3));
        assert!(!choice.set("fax", 2));
        assert!(choice.set("texts", 0));
        assert!(!choice.set("data", 0));
    }
}
