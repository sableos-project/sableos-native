//! `org.sableos.Sound`: where sound plays, and the equalizer.
//!
//! The equalizer is a filter of `PipeWire`'s in a process of its own,
//! `sable-equalizer.service`, which `WirePlumber` puts before whichever
//! output is in use. While it is off there is no filter at all, so music
//! reaches the headphones untouched.

use serde::{Deserialize, Serialize};
use zbus::{fdo, interface, Connection};

use crate::service::{self, failed};
use crate::Fault;

const FILE: &str = "equalizer.json";
const CONF: &str = "equalizer.conf";
const UNIT: &str = "sable-equalizer.service";
const NODE: &str = "effect_input.sable_eq";
/// The middles of the ten bands, in Hz.
const BANDS: [f64; 10] = [
    31.0, 62.0, 125.0, 250.0, 500.0, 1000.0, 2000.0, 4000.0, 8000.0, 16000.0,
];
/// The most a band is raised or lowered, in dB.
const MOST: f64 = 12.0;
/// An octave's width.
const Q: f64 = 1.41;

const AUDIO: &str = "org.marathonos.Audio";
const AUDIO_PATH: &str = "/org/marathonos/Audio";
const AUDIO_IFACE: &str = "org.marathonos.Audio1";

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Equalizer {
    on: bool,
    /// The name of a preset in the Media app, "" for the owner's own.
    preset: String,
    /// In dB, by band.
    gains: Vec<f64>,
}

impl Equalizer {
    fn new(on: bool, preset: String, gains: &[f64]) -> Result<Self, Fault> {
        if gains.len() != BANDS.len() || gains.iter().any(|g| !g.is_finite()) {
            return Err("an equalizer has ten bands".into());
        }
        Ok(Self {
            on,
            preset,
            gains: gains.iter().map(|g| g.clamp(-MOST, MOST)).collect(),
        })
    }

    fn bands(&self) -> Vec<f64> {
        let mut gains = self.gains.clone();
        gains.resize(BANDS.len(), 0.0);
        gains
    }

    fn runs(&self) -> bool {
        self.on && self.bands().iter().any(|g| g.abs() > 0.05)
    }

    /// The configuration of the `pipewire` process that filters. All of it is
    /// lowered by what the highest band is raised, so that nothing clips.
    fn conf(&self) -> String {
        let gains = self.bands();
        let raised = gains.iter().copied().fold(0.0_f64, f64::max);
        let mut filters = vec![format!(
            "{{ type = bq_highshelf freq = 0 gain = {:.1} q = 1.0 }}",
            -raised
        )];
        filters.extend(
            BANDS
                .iter()
                .zip(&gains)
                .enumerate()
                .map(|(i, (freq, gain))| {
                    let kind = match i {
                        0 => "bq_lowshelf",
                        9 => "bq_highshelf",
                        _ => "bq_peaking",
                    };
                    format!("{{ type = {kind} freq = {freq:.0} gain = {gain:.1} q = {Q} }}")
                }),
        );
        let filters = filters.join("\n              ");
        format!(
            r#"# Written by sabled from the Media app's equalizer.
context.properties = {{ log.level = 0 }}
context.spa-libs = {{
  audio.convert.* = audioconvert/libspa-audioconvert
  support.* = support/libspa-support
}}
context.modules = [
  {{ name = libpipewire-module-rt flags = [ ifexists nofail ] }}
  {{ name = libpipewire-module-protocol-native }}
  {{ name = libpipewire-module-client-node }}
  {{ name = libpipewire-module-adapter }}
  {{ name = libpipewire-module-filter-chain
    args = {{
      node.description = "Equalizer"
      media.name = "Equalizer"
      filter.graph = {{
        nodes = [
          {{ type = builtin name = eq label = param_eq
            config = {{ filters = [
              {filters}
            ] }}
          }}
        ]
      }}
      audio.channels = 2
      audio.position = [ FL FR ]
      capture.props = {{
        node.name = "{NODE}"
        media.class = Audio/Sink
        priority.session = 0
        filter.smart = true
        filter.smart.name = "sable-eq"
      }}
      playback.props = {{
        node.name = "effect_output.sable_eq"
        node.passive = true
      }}
    }}
  }}
]
"#
        )
    }

    /// Starts the filter anew, or ends it.
    async fn apply(&self) -> Result<(), Fault> {
        let verb = if self.runs() {
            let conf = self.conf();
            blocking::unblock(move || {
                marathon_rt::fs::write_private(&service::data(CONF), conf.as_bytes())
            })
            .await?;
            "restart"
        } else {
            "stop"
        };
        service::async_command(&["systemctl", "--user", verb, UNIT])
            .await
            .map(drop)
    }
}

/// `WirePlumber`'s settings for LDAC at its highest rate, which it does not
/// choose by itself: 990 kbit/s, and gaps where the radio cannot keep up.
const LDAC: &str = r#"# Written by sabled from the Media app's sound page.
monitor.bluez.rules = [
  {
    matches = [ { device.name = "~bluez_card.*" } ]
    actions = { update-props = { bluez5.a2dp.ldac.quality = "hq" } }
  }
]
"#;

fn ldac_file() -> std::path::PathBuf {
    marathon_rt::dirs::config().join("wireplumber/wireplumber.conf.d/80-sable-ldac.conf")
}

/// After sign-in: the equalizer as it was.
pub async fn arm() -> Result<(), Fault> {
    let equalizer = blocking::unblock(|| service::load::<Equalizer>(FILE)).await;
    if equalizer.runs() {
        equalizer.apply().await?;
    }
    Ok(())
}

#[derive(Serialize)]
struct Output {
    id: String,
    name: String,
    kind: &'static str,
    used: bool,
}

/// What kind of output a sink is, by its name in `PipeWire`.
fn kind(name: &str, wired: bool) -> &'static str {
    if name.starts_with("bluez_") {
        "bluetooth"
    } else if name.contains(".usb-") {
        "usb"
    } else if wired || name.to_ascii_lowercase().contains("headphone") {
        "headphones"
    } else {
        "speaker"
    }
}

async fn audio<T>(bus: &Connection, property: &str) -> Result<T, Fault>
where
    T: TryFrom<zbus::OwnedVariant>,
    T::Error: std::error::Error + Send + Sync + 'static,
{
    let reply = bus
        .call_method(
            Some(AUDIO),
            AUDIO_PATH,
            Some("org.freedesktop.DBus.Properties"),
            "Get",
            &(AUDIO_IFACE, property),
        )
        .await?;
    let value: zbus::OwnedVariant = reply.body().deserialize()?;
    Ok(T::try_from(value)?)
}

struct Sound;

#[interface(name = "org.sableos.Sound1")]
impl Sound {
    /// All that sound can play through, as a JSON list. `kind` is
    /// "speaker", "headphones", "usb" or "bluetooth".
    async fn outputs(&self) -> fdo::Result<String> {
        service::used();
        let bus = marathon_rt::io::session_bus().await?;
        let sinks: Vec<(String, String)> = audio(&bus, "Sinks").await.map_err(failed)?;
        let current: String = audio(&bus, "DefaultSink").await.map_err(failed)?;
        let output: String = audio(&bus, "Output").await.map_err(failed)?;
        let outputs: Vec<Output> = sinks
            .into_iter()
            .filter(|(id, _)| id != NODE)
            .map(|(id, name)| {
                let used = id == current;
                Output {
                    kind: kind(&id, used && output == "wired"),
                    id,
                    name,
                    used,
                }
            })
            .collect();
        serde_json::to_string(&outputs).map_err(failed)
    }

    /// Plays through the output with this id from now on, for as long as it
    /// is there.
    async fn use_output(&self, id: String) -> fdo::Result<()> {
        service::used();
        let bus = marathon_rt::io::session_bus().await?;
        bus.call_method(
            Some(AUDIO),
            AUDIO_PATH,
            Some(AUDIO_IFACE),
            "SetDefaultSink",
            &(id,),
        )
        .await?;
        Ok(())
    }

    /// Whether LDAC headphones get its highest rate, whatever the signal.
    async fn best_ldac(&self) -> bool {
        service::used();
        blocking::unblock(|| ldac_file().exists()).await
    }

    /// Changes that. Bluetooth headphones drop out for a moment.
    async fn set_best_ldac(&self, on: bool) -> fdo::Result<()> {
        service::used();
        blocking::unblock(move || {
            let file = ldac_file();
            if on {
                marathon_rt::fs::write_private(&file, LDAC.as_bytes())
            } else if file.exists() {
                std::fs::remove_file(file)
            } else {
                Ok(())
            }
        })
        .await
        .map_err(failed)?;
        service::async_command(&["systemctl", "--user", "restart", "wireplumber.service"])
            .await
            .map(drop)
            .map_err(failed)
    }

    /// Whether the equalizer is on, its preset and its ten bands in dB, as
    /// JSON.
    async fn equalizer(&self) -> fdo::Result<String> {
        service::used();
        let mut equalizer = blocking::unblock(|| service::load::<Equalizer>(FILE)).await;
        equalizer.gains = equalizer.bands();
        serde_json::to_string(&equalizer).map_err(failed)
    }

    /// Sets the equalizer, for everything the phone plays.
    async fn set_equalizer(&self, on: bool, preset: String, gains: Vec<f64>) -> fdo::Result<()> {
        service::used();
        let equalizer = Equalizer::new(on, preset, &gains).map_err(failed)?;
        let kept = equalizer.clone();
        blocking::unblock(move || service::save(FILE, &kept))
            .await
            .map_err(failed)?;
        equalizer.apply().await.map_err(failed)
    }
}

pub async fn serve() -> Result<(), Fault> {
    service::serve("Sound", Sound).await
}

#[cfg(test)]
mod tests {
    use super::*;

    fn with(band: usize, gain: f64) -> Equalizer {
        let mut gains = vec![0.0; 10];
        gains[band] = gain;
        Equalizer {
            on: true,
            preset: String::new(),
            gains,
        }
    }

    #[test]
    fn a_flat_equalizer_is_no_filter() {
        assert!(!with(3, 0.0).runs());
        assert!(!Equalizer::default().runs());
        assert!(with(3, -2.0).runs());
        let off = Equalizer {
            on: false,
            ..with(3, 5.0)
        };
        assert!(!off.runs());
    }

    #[test]
    fn what_is_raised_is_taken_off_the_whole() {
        let conf = with(1, 6.0).conf();
        assert!(conf.contains("type = bq_highshelf freq = 0 gain = -6.0"));
        assert!(conf.contains("type = bq_peaking freq = 62 gain = 6.0"));
        assert!(with(1, -6.0).conf().contains("freq = 0 gain = -0.0"));
    }

    #[test]
    fn bands_stay_within_reason() {
        let loud = Equalizer::new(true, String::new(), &[40.0; 10]);
        assert!(loud.is_ok_and(|e| e.bands() == [MOST; 10]));
        assert!(Equalizer::new(true, String::new(), &[1.0]).is_err());
        assert!(Equalizer::new(true, String::new(), &[f64::NAN; 10]).is_err());
    }

    #[test]
    fn outputs_are_told_apart_by_name() {
        assert_eq!(kind("bluez_output.AA_BB.1", false), "bluetooth");
        assert_eq!(kind("alsa_output.usb-Some_DAC.analog-stereo", true), "usb");
        assert_eq!(
            kind("alsa_output.platform-sound.HiFi__sink", true),
            "headphones"
        );
        assert_eq!(
            kind("alsa_output.platform-sound.HiFi__sink", false),
            "speaker"
        );
    }
}
