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
    use super::{given, normalise, with};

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
