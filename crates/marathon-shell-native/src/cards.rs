//! The phone's SIMs as Settings and the Phone app show them on a page of
//! their own: each one's number, its carrier's name and what identifies it
//! and its modem. These are private, so they are not in what the shell tells
//! of the network; only `Modem1` and `Telephony1` give them, to the phone's
//! own Settings and Phone.

use std::collections::{BTreeMap, HashMap};
use std::fmt::Write as _;
use std::path::PathBuf;

use marathon_rt::sims;
use zbus::fdo::{ObjectManagerProxy, PropertiesProxy};
use zbus::{OwnedObjectPath, OwnedVariant as OwnedValue};

use crate::ipc::{value, State};

const MM: &str = "org.freedesktop.ModemManager1";
const MODEM: &str = "org.freedesktop.ModemManager1.Modem";
const SIM: &str = "org.freedesktop.ModemManager1.Sim";

/// The numbers that the person gave, by SIM: a line of ICCID and number each.
fn file() -> PathBuf {
    marathon_rt::dirs::data().join("marathon/own-numbers")
}

/// A number as it is kept: its digits, after a `+` if it has one. None for
/// anything else, or fewer than 3 or more than 20 digits.
fn normalise(number: &str) -> Option<String> {
    let number = number.trim();
    let (plus, rest) = number
        .strip_prefix('+')
        .map_or(("", number), |rest| ("+", rest));
    let mut digits = String::new();
    for c in rest.chars() {
        match c {
            '0'..='9' => digits.push(c),
            ' ' | '-' | '(' | ')' | '.' => {}
            _ => return None,
        }
    }
    (3..=20)
        .contains(&digits.len())
        .then(|| format!("{plus}{digits}"))
}

fn given(text: &str) -> BTreeMap<String, String> {
    text.lines()
        .filter_map(|line| {
            let (sim, number) = line.split_once(' ')?;
            Some((sim.to_owned(), normalise(number)?))
        })
        .collect()
}

/// `text` with the number of a SIM changed, "" for none.
fn with(text: &str, sim: &str, number: &str) -> Option<String> {
    let mut numbers = given(text);
    if number.trim().is_empty() {
        numbers.remove(sim);
    } else {
        numbers.insert(sim.to_owned(), normalise(number)?);
    }
    let mut lines = String::new();
    for (sim, number) in &numbers {
        // Writing to a String cannot fail.
        writeln!(lines, "{sim} {number}").ok();
    }
    Some(lines)
}

/// The name and color the person gave each SIM: a line of ICCID, color and
/// name each.
fn labels_file() -> PathBuf {
    marathon_rt::dirs::data().join("marathon/sim-labels")
}

/// The sounds a SIM may have of its own.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tone {
    Ringtone,
    Text,
}

/// The sound of each SIM that has one of its own: a line of ICCID and the
/// sound's address each.
fn tones_file(of: Tone) -> PathBuf {
    marathon_rt::dirs::data().join(match of {
        Tone::Ringtone => "marathon/sim-tones",
        Tone::Text => "marathon/sim-text-tones",
    })
}

fn tones_in(text: &str) -> BTreeMap<String, String> {
    text.lines()
        .filter_map(|line| line.split_once(' '))
        .map(|(sim, tone)| (sim.to_owned(), tone.to_owned()))
        .collect()
}

/// What apps know a SIM by, the same in either slot; its own number is
/// nobody else's business.
pub fn known_as(iccid: &str) -> String {
    use sha2::{Digest, Sha256};
    if iccid.is_empty() {
        return String::new();
    }
    Sha256::digest(iccid.as_bytes())
        .iter()
        .take(6)
        .fold(String::new(), |hex, b| hex + &format!("{b:02x}"))
}

pub fn tones(of: Tone) -> BTreeMap<String, String> {
    tones_in(&std::fs::read_to_string(tones_file(of)).unwrap_or_default())
}

/// Keeps a sound of the SIM with this ICCID, "" for the phone's.
pub fn give_tone(iccid: &str, of: Tone, tone: &str) -> std::io::Result<()> {
    let mut tones = tones(of);
    if tone.is_empty() || tone.contains('\n') {
        tones.remove(iccid);
    } else {
        tones.insert(iccid.to_owned(), tone.to_owned());
    }
    let mut lines = String::new();
    for (sim, tone) in &tones {
        lines.extend([sim.as_str(), " ", tone, "\n"]);
    }
    sims::keep(&tones_file(of), &lines)
}

/// The network each SIM is kept to, for those that must not roam: a line of
/// ICCID and the network's number each.
fn homes_file() -> PathBuf {
    marathon_rt::dirs::data().join("marathon/sim-homes")
}

/// A network's number as `ModemManager` takes it: 5 or 6 digits.
pub fn is_network(number: &str) -> bool {
    matches!(number.len(), 5 | 6) && number.bytes().all(|b| b.is_ascii_digit())
}

fn homes_in(text: &str) -> BTreeMap<String, String> {
    let mut homes = tones_in(text);
    homes.retain(|_, home| is_network(home));
    homes
}

pub fn homes() -> BTreeMap<String, String> {
    homes_in(&std::fs::read_to_string(homes_file()).unwrap_or_default())
}

/// Keeps the SIM with this ICCID to a network, "" to let it roam.
pub fn give_home(iccid: &str, home: &str) -> std::io::Result<()> {
    let mut homes = homes();
    if home.is_empty() {
        homes.remove(iccid);
    } else {
        homes.insert(iccid.to_owned(), home.to_owned());
    }
    let mut lines = String::new();
    for (sim, home) in &homes {
        lines.extend([sim.as_str(), " ", home, "\n"]);
    }
    sims::keep(&homes_file(), &lines)
}

/// Whether each SIM may use mobile data while it roams: a line of ICCID and
/// "on" or "off" each.
fn roaming_file() -> PathBuf {
    marathon_rt::dirs::data().join("marathon/sim-data-roaming")
}

fn roaming_in(text: &str) -> BTreeMap<String, bool> {
    let mut sims = tones_in(text);
    sims.retain(|_, may| may == "on" || may == "off");
    sims.into_iter()
        .map(|(sim, may)| (sim, may == "on"))
        .collect()
}

/// None until it is kept for a SIM: the profile of mobile data had it then.
/// A SIM that is not in it may not.
pub fn roaming() -> Option<BTreeMap<String, bool>> {
    std::fs::read_to_string(roaming_file())
        .ok()
        .map(|text| roaming_in(&text))
}

/// Whether the SIM with this ICCID may, None if that is not kept by SIM.
pub fn may_roam(iccid: &str) -> Option<bool> {
    if iccid.is_empty() {
        return None;
    }
    Some(roaming()?.get(iccid).copied().unwrap_or_default())
}

pub fn give_roaming(iccid: &str, may: bool) -> std::io::Result<()> {
    let mut sims = roaming().unwrap_or_default();
    sims.insert(iccid.to_owned(), may);
    let mut lines = String::new();
    for (sim, may) in &sims {
        lines.extend([sim.as_str(), if *may { " on\n" } else { " off\n" }]);
    }
    sims::keep(&roaming_file(), &lines)
}

/// How a SIM without a network of its own may take calls and texts: over
/// Wi-Fi, and over the other SIM's mobile data.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Ways {
    pub wifi: bool,
    pub other: bool,
}

/// For sable-wificalling too, by ICCID (`sable/wificalling/decide.go`).
fn ways_file() -> PathBuf {
    marathon_rt::dirs::data().join("marathon/wifi-calling")
}

fn ways_in(text: &str) -> BTreeMap<String, Ways> {
    text.lines()
        .filter_map(|line| {
            let mut words = line.split_whitespace();
            let iccid = words.next()?;
            let mut ways = Ways::default();
            for word in words {
                ways.wifi |= word == "wifi";
                ways.other |= word == "sim";
            }
            (ways != Ways::default()).then(|| (iccid.to_owned(), ways))
        })
        .collect()
}

pub fn ways() -> BTreeMap<String, Ways> {
    ways_in(&std::fs::read_to_string(ways_file()).unwrap_or_default())
}

pub fn give_ways(iccid: &str, to: Ways) -> std::io::Result<()> {
    let mut ways = ways();
    ways.insert(iccid.to_owned(), to);
    let mut lines = String::new();
    for (sim, to) in ways.iter().filter(|(_, to)| **to != Ways::default()) {
        lines.push_str(sim);
        lines.push_str(if to.wifi { " wifi" } else { "" });
        lines.push_str(if to.other { " sim\n" } else { "\n" });
    }
    sims::keep(&ways_file(), &lines)
}

/// The longest name a SIM is given.
const NAME_LENGTH: usize = 24;
/// The colors there are to choose from; 0 stands for none chosen.
pub const COLORS: i32 = 6;

fn labels_in(text: &str) -> BTreeMap<String, (i32, String)> {
    text.lines()
        .filter_map(|line| {
            let (sim, rest) = line.split_once(' ')?;
            let (color, name) = rest.split_once(' ')?;
            Some((sim.to_owned(), (color.parse().ok()?, name.to_owned())))
        })
        .collect()
}

/// `text` with what a SIM is called changed: "" and 0 for nothing given.
fn labelled(text: &str, sim: &str, name: &str, color: i32) -> String {
    let mut labels = labels_in(text);
    let name: String = name.split_whitespace().collect::<Vec<_>>().join(" ");
    let name: String = name.chars().take(NAME_LENGTH).collect();
    let color = color.clamp(0, COLORS);
    if name.is_empty() && color == 0 {
        labels.remove(sim);
    } else {
        labels.insert(sim.to_owned(), (color, name));
    }
    let mut lines = String::new();
    for (sim, (color, name)) in &labels {
        // Writing to a String cannot fail.
        writeln!(lines, "{sim} {color} {name}").ok();
    }
    lines
}

/// The name and color of each SIM that has been given one, by ICCID.
pub fn labels() -> BTreeMap<String, (i32, String)> {
    labels_in(&std::fs::read_to_string(labels_file()).unwrap_or_default())
}

/// Keeps what the person calls the SIM with this ICCID.
pub fn give_label(iccid: &str, name: &str, color: i32) -> std::io::Result<()> {
    let now = std::fs::read_to_string(labels_file()).unwrap_or_default();
    sims::keep(&labels_file(), &labelled(&now, iccid, name, color))
}

struct Card {
    slot: i32,
    /// Of the modem: its IMEI.
    imei: String,
    /// Of the SIM: "" with none in the slot, or one that doesn't say.
    iccid: String,
    present: bool,
    /// The carrier's name as the SIM has it.
    carrier: String,
    /// The number the SIM has for itself, if any.
    number: String,
}

fn text(properties: &HashMap<String, OwnedValue>, key: &str) -> String {
    properties
        .get(key)
        .and_then(|v| String::try_from(v.try_clone().ok()?).ok())
        .unwrap_or_default()
}

async fn cards(bus: &zbus::Connection) -> zbus::Result<Vec<Card>> {
    let objects = ObjectManagerProxy::builder(bus)
        .destination(MM)
        .path("/org/freedesktop/ModemManager1")
        .build()
        .await?
        .get_managed_objects()
        .await?;
    let mut cards = Vec::new();
    for interfaces in objects.into_values() {
        let Some(modem) = interfaces
            .into_iter()
            .find_map(|(i, modem)| (i.as_str() == MODEM).then_some(modem))
        else {
            continue;
        };
        let sim = modem
            .get("Sim")
            .and_then(|v| OwnedObjectPath::try_from(v.try_clone().ok()?).ok())
            .filter(|sim| sim.as_str() != "/");
        let card = match &sim {
            Some(sim) => PropertiesProxy::builder(bus)
                .destination(MM)
                .path(sim)
                .build()
                .await?
                .get_all(SIM.try_into()?)
                .await
                .unwrap_or_default(),
            None => HashMap::new(),
        };
        let numbers = modem
            .get("OwnNumbers")
            .and_then(|v| Vec::<String>::try_from(v.try_clone().ok()?).ok())
            .unwrap_or_default();
        cards.push(Card {
            slot: sims::slot(&text(&modem, "Device")),
            imei: text(&modem, "EquipmentIdentifier"),
            iccid: text(&card, "SimIdentifier"),
            present: sim.is_some(),
            carrier: text(&card, "OperatorName"),
            number: numbers
                .into_iter()
                .find(|n| !n.is_empty())
                .unwrap_or_default(),
        });
    }
    cards.sort_by_key(|card| card.slot);
    Ok(cards)
}

/// Each slot's SIM, with the number the person gave for it, else its own:
/// a SIM can hold an old one.
pub async fn read(bus: &zbus::Connection) -> zbus::Result<Vec<State>> {
    let given = given(&std::fs::read_to_string(file()).unwrap_or_default());
    let state = |card: Card| {
        State::from([
            ("slot".to_owned(), value(card.slot)),
            ("present".to_owned(), value(card.present)),
            ("imei".to_owned(), value(card.imei)),
            (
                "number".to_owned(),
                value(given.get(&card.iccid).cloned().unwrap_or(card.number)),
            ),
            ("iccid".to_owned(), value(card.iccid)),
            ("carrier".to_owned(), value(card.carrier)),
        ])
    };
    Ok(cards(bus).await?.into_iter().map(state).collect())
}

/// Keeps the number the person gave for the SIM in `slot`, "" for the SIM's
/// own again.
pub async fn give_number(bus: &zbus::Connection, slot: i32, number: &str) -> Result<(), String> {
    let cards = cards(bus).await.map_err(|e| e.to_string())?;
    let card = cards
        .iter()
        .find(|card| card.slot == slot && !card.iccid.is_empty())
        .ok_or("no SIM")?;
    let now = std::fs::read_to_string(file()).unwrap_or_default();
    let new = with(&now, &card.iccid, number).ok_or("not a phone number")?;
    sims::keep(&file(), &new).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::{
        given, homes_in, known_as, labelled, labels_in, normalise, roaming_in, ways_in, with,
    };

    #[test]
    fn a_sim_is_known_by_neither_its_slot_nor_its_number() {
        assert_eq!(known_as(""), "");
        assert_eq!(known_as("8901").len(), 12);
        assert_ne!(known_as("8901"), known_as("8902"));
    }

    #[test]
    fn a_sims_other_ways_are_read() {
        let ways = ways_in("8901 wifi sim\n8902 sim\n8903\n\n");
        assert_eq!(ways.len(), 2);
        assert!(ways["8901"].wifi && ways["8901"].other);
        assert!(!ways["8902"].wifi && ways["8902"].other);
    }

    #[test]
    fn each_sim_has_its_own_data_roaming() {
        let sims = roaming_in("8901 on\n8902 off\n8903 maybe\n");
        assert_eq!(
            sims.into_iter().collect::<Vec<_>>(),
            [("8901".to_owned(), true), ("8902".to_owned(), false)]
        );
    }

    #[test]
    fn a_home_network_is_five_or_six_digits() {
        let homes = homes_in("8901 310260\n8902 home\n8903 26201\n8904 2620\n");
        assert_eq!(homes.keys().collect::<Vec<_>>(), ["8901", "8903"]);
    }

    #[test]
    fn a_sim_keeps_its_name_and_color() {
        let one = labelled("", "8901", "  My   work ", 2);
        assert_eq!(one, "8901 2 My work\n");
        let two = labelled(&one, "8902", "", 3);
        assert_eq!(
            labels_in(&two).get("8902").map(|(c, n)| (*c, n.as_str())),
            Some((3, ""))
        );
        assert_eq!(labelled(&two, "8901", "", 0), "8902 3 \n");
        assert_eq!(labelled("", "8901", &"x".repeat(40), 9).len(), 32);
    }

    #[test]
    fn a_number_is_kept_as_digits() {
        assert_eq!(
            normalise(" +1 (555) 010-0142 ").as_deref(),
            Some("+15550100142")
        );
        assert_eq!(normalise("12"), None);
        assert_eq!(normalise("call me"), None);
    }

    #[test]
    fn each_sim_has_its_own_number() {
        let one = with("", "8901", "555 0101").unwrap_or_default();
        let two = with(&one, "8902", "+15550102").unwrap_or_default();
        assert_eq!(two, "8901 5550101\n8902 +15550102\n");
        assert_eq!(given(&two).len(), 2);
        assert_eq!(with(&two, "8901", "").as_deref(), Some("8902 +15550102\n"));
        assert_eq!(with(&two, "8901", "x"), None);
    }
}
