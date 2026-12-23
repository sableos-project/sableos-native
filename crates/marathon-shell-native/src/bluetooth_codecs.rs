//! The codecs a pair of Bluetooth headphones and the phone share, and the one
//! in use. `PipeWire` offers each as a profile of the headphones' card;
//! `WirePlumber` keeps the one chosen here for the next time they connect.

use std::io;
use std::process::{Command, Stdio};

use serde_json::Value;

/// One way to play to the headphones.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Codec {
    pub card: u32,
    pub index: i32,
    /// `SBC-XQ`, as `PipeWire` words it.
    pub label: String,
    pub current: bool,
}

/// The codec in a profile's description, "High Fidelity Playback (A2DP Sink,
/// codec SBC-XQ)".
fn label(description: &str) -> Option<&str> {
    let (_, rest) = description.rsplit_once("codec ")?;
    let label = rest.trim_end_matches(')').trim();
    (!label.is_empty()).then_some(label)
}

/// The codecs of the card at `address` in what `pw-dump` printed. Music
/// profiles only: a call's codec follows from the call.
fn find(dump: &Value, address: &str) -> Vec<Codec> {
    let card = dump.as_array().into_iter().flatten().find(|o| {
        o["type"] == "PipeWire:Interface:Device"
            && o["info"]["props"]["api.bluez5.address"]
                .as_str()
                .is_some_and(|a| a.eq_ignore_ascii_case(address))
    });
    let Some((card, id)) = card.and_then(|c| Some((c, u32::try_from(c["id"].as_u64()?).ok()?)))
    else {
        return Vec::new();
    };
    let params = &card["info"]["params"];
    let current = params["Profile"][0]["index"].as_i64();
    params["EnumProfile"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|p| {
            p["name"]
                .as_str()
                .is_some_and(|n| n.starts_with("a2dp-sink") || n.starts_with("bap-sink"))
                && p["available"] != "no"
        })
        .filter_map(|p| {
            let index = p["index"].as_i64()?;
            Some(Codec {
                card: id,
                index: i32::try_from(index).ok()?,
                label: label(p["description"].as_str()?)?.to_owned(),
                current: current == Some(index),
            })
        })
        .collect()
}

/// The codecs `address` can play with; none when it is not an audio device
/// or not connected.
pub(crate) fn list(address: &str) -> io::Result<Vec<Codec>> {
    let out = Command::new("pw-dump").stderr(Stdio::null()).output()?;
    let dump = serde_json::from_slice(&out.stdout)?;
    Ok(find(&dump, address))
}

/// Switches `address` to the codec called `label`.
pub(crate) fn choose(address: &str, label: &str) -> io::Result<()> {
    let codec = list(address)?
        .into_iter()
        .find(|c| c.label == label)
        .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "no such codec"))?;
    let status = Command::new("wpctl")
        .args([
            "set-profile",
            &codec.card.to_string(),
            &codec.index.to_string(),
        ])
        .stdout(Stdio::null())
        .status()?;
    if status.success() {
        Ok(())
    } else {
        Err(io::Error::other("wpctl did not change the codec"))
    }
}

#[cfg(test)]
mod tests {
    use super::{find, Codec};

    #[test]
    fn a_headphones_codecs_are_its_music_profiles() {
        let dump = serde_json::json!([
            { "id": 30, "type": "PipeWire:Interface:Node", "info": {} },
            { "id": 71, "type": "PipeWire:Interface:Device", "info": {
                "props": { "api.bluez5.address": "AA:BB:CC:DD:EE:FF" },
                "params": {
                    "EnumProfile": [
                        { "index": 0, "name": "off", "description": "Off", "available": "yes" },
                        { "index": 1, "name": "a2dp-sink-sbc", "available": "yes",
                          "description": "High Fidelity Playback (A2DP Sink, codec SBC)" },
                        { "index": 2, "name": "a2dp-sink-sbc_xq", "available": "yes",
                          "description": "High Fidelity Playback (A2DP Sink, codec SBC-XQ)" },
                        { "index": 3, "name": "a2dp-sink", "available": "yes",
                          "description": "High Fidelity Playback (A2DP Sink, codec AAC)" },
                        { "index": 256, "name": "headset-head-unit", "available": "yes",
                          "description": "Headset Head Unit (HSP/HFP, codec mSBC)" }
                    ],
                    "Profile": [{ "index": 2, "name": "a2dp-sink-sbc_xq" }]
                }
            } }
        ]);
        let codec = |index, label: &str, current| Codec {
            card: 71,
            index,
            label: label.to_owned(),
            current,
        };
        assert_eq!(
            find(&dump, "aa:bb:cc:dd:ee:ff"),
            [
                codec(1, "SBC", false),
                codec(2, "SBC-XQ", true),
                codec(3, "AAC", false)
            ]
        );
        assert!(find(&dump, "00:00:00:00:00:00").is_empty());
    }
}
