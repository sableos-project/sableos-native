//! The status LED: while the screen is off, what came since the phone was
//! last unlocked, a missed call blue and anything else green; failing that a
//! low battery red, or charging amber, unless Settings (`led/<name>`) has
//! another colour for it. Otherwise it is off. Where the LED
//! controller breathes it (`hw_pattern`, on the pattern trigger udev sets)
//! the CPU sleeps through that; elsewhere it is steady.
//! udev/70-marathon-shell.rules lets the session write it.

use std::path::{Path, PathBuf};
use std::sync::{LazyLock, Mutex, MutexGuard, OnceLock, PoisonError};

use cxx_qt_lib::{QString, QVariant};

use crate::{clock, io, log, settings};

/// What an unread notification lights.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Kind {
    Notification,
    Email,
    Message,
    Call,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Show {
    Off,
    Call,
    Message,
    Email,
    Notification,
    LowBattery,
    Charging,
}

/// Rise, hold, fall and off, in ms: a breath every 4.2 s.
const BREATH: [u32; 4] = [1040, 40, 1040, 2100];
const BLINK: [u32; 4] = [130, 260, 260, 4200];
const SLOW: [u32; 4] = [1600, 510, 1600, 510];

/// Red, green and blue out of 255.
type Colour = [u32; 3];

/// The setting for each, and the colour it has without one: the second where
/// the phone has no red.
const CHOICES: [(Show, &str, [&str; 2]); 6] = [
    (Show::Call, "led/call", ["blue", "blue"]),
    (Show::Message, "led/message", ["green", "green"]),
    (Show::Email, "led/email", ["green", "green"]),
    (Show::Notification, "led/other", ["green", "green"]),
    (Show::LowBattery, "led/low", ["red", "cyan"]),
    (Show::Charging, "led/charging", ["yellow", "cyan"]),
];
/// The colours there are, for Settings to offer: unset without an LED.
const COLOURS: &str = "led/colours";
const ALL: &str = "red,yellow,green,cyan,blue,purple,white";
const NO_RED: &str = "green,cyan,blue";
/// Phones whose red status LED never lights, by their device tree.
const WITHOUT_RED: [&str; 1] = ["zinwa,q25"];

static HAS_RED: LazyLock<bool> = LazyLock::new(|| {
    std::fs::read("/proc/device-tree/compatible").map_or(true, |names| has_red(&names))
});

/// `compatible`: names, each ended by a NUL.
fn has_red(compatible: &[u8]) -> bool {
    !compatible
        .split(|b| *b == 0)
        .any(|name| WITHOUT_RED.iter().any(|w| w.as_bytes() == name))
}

/// Three LEDs that are only on or off still make each of these.
fn colour(name: &str) -> Option<Colour> {
    Some(match name {
        "off" => [0, 0, 0],
        "red" => [255, 0, 0],
        "yellow" => [255, 64, 0],
        "green" => [0, 255, 0],
        "cyan" => [0, 255, 255],
        "blue" => [0, 0, 255],
        "purple" => [255, 0, 255],
        "white" => [255, 255, 255],
        _ => return None,
    })
}

/// The colour for each of `CHOICES`, from what `chosen` gives for its key.
/// Without red, one that needs it is not taken.
fn colours(red: bool, chosen: impl Fn(&str) -> Option<String>) -> [Colour; CHOICES.len()] {
    CHOICES.map(|(_, key, default)| {
        chosen(key)
            .and_then(|name| colour(&name))
            .filter(|c| red || c[0] == 0)
            .or_else(|| colour(default[usize::from(!red)]))
            .unwrap_or_default()
    })
}

const fn breath(show: Show) -> [u32; 4] {
    match show {
        Show::LowBattery => BLINK,
        Show::Charging => SLOW,
        _ => BREATH,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Battery {
    Fine,
    Low,
    Charging,
}

struct State {
    screen_on: bool,
    unlocked: bool,
    /// Seconds: notifications from before then were seen.
    seen: i64,
    /// When each unread notification that lights it came, and its kind.
    unread: Vec<(i64, Kind)>,
    battery: Battery,
    colours: [Colour; CHOICES.len()],
    shown: Option<(Show, Colour)>,
}

impl State {
    fn new(now: i64) -> Self {
        Self {
            screen_on: true,
            unlocked: false,
            seen: now,
            unread: Vec::new(),
            battery: Battery::Fine,
            colours: colours(*HAS_RED, |_| None),
            shown: None,
        }
    }

    /// What came while the phone was unlocked was seen.
    const fn touch(&mut self, now: i64) {
        if self.unlocked {
            self.seen = now;
        }
    }

    fn colour(&self, show: Show) -> Colour {
        CHOICES
            .iter()
            .position(|(s, ..)| *s == show)
            .map_or_else(Colour::default, |i| self.colours[i])
    }

    /// What it shows; one with its colour off gives way to the next.
    fn show(&self) -> Show {
        if self.screen_on {
            return Show::Off;
        }
        let lit = |show: &Show| self.colour(*show) != Colour::default();
        let new = self.unread.iter().filter(|(at, _)| *at >= self.seen);
        let new = new.filter(|(_, kind)| lit(&Show::from(*kind)));
        if let Some(kind) = new.map(|(_, kind)| *kind).max() {
            return kind.into();
        }
        let battery = match self.battery {
            Battery::Low => Show::LowBattery,
            Battery::Charging => Show::Charging,
            Battery::Fine => Show::Off,
        };
        Some(battery).filter(lit).unwrap_or(Show::Off)
    }
}

impl From<Kind> for Show {
    fn from(kind: Kind) -> Self {
        match kind {
            Kind::Call => Self::Call,
            Kind::Message => Self::Message,
            Kind::Email => Self::Email,
            Kind::Notification => Self::Notification,
        }
    }
}

static STATE: LazyLock<Mutex<State>> = LazyLock::new(|| Mutex::new(State::new(clock::now())));
/// What the LED shows, once written.
static WRITTEN: Mutex<Option<(Show, Colour)>> = Mutex::new(None);
static LED: OnceLock<Option<Led>> = OnceLock::new();

fn state() -> MutexGuard<'static, State> {
    STATE.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Channel {
    dir: PathBuf,
    /// Red, green or blue; none for a single-colour LED.
    colour: Option<usize>,
    max: u32,
}

struct Led {
    channels: Vec<Channel>,
    breathes: bool,
}

/// The red, green and blue status LEDs; else one status LED, green first.
fn find(root: &Path) -> Option<Led> {
    let mut names: Vec<String> = std::fs::read_dir(root)
        .ok()?
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .filter(|n| n.ends_with(":status"))
        .collect();
    names.sort_by_key(|n| (!n.starts_with("green:"), n.clone()));
    let rgb = ["red:", "green:", "blue:"].map(|c| names.iter().find(|n| n.starts_with(c)));
    let picked: Vec<(&String, Option<usize>)> = if rgb.iter().all(Option::is_some) {
        rgb.into_iter().flatten().zip((0..3).map(Some)).collect()
    } else {
        vec![(names.first()?, None)]
    };
    let channels = picked
        .into_iter()
        .map(|(name, colour)| {
            let dir = root.join(name);
            let max = std::fs::read_to_string(dir.join("max_brightness"))
                .ok()?
                .trim()
                .parse()
                .ok()?;
            Some(Channel { dir, colour, max })
        })
        .collect::<Option<Vec<_>>>()?;
    let breathes = channels.iter().all(|c| c.dir.join("hw_pattern").exists());
    Some(Led { channels, breathes })
}

fn led() -> Option<&'static Led> {
    LED.get_or_init(|| find(Path::new("/sys/class/leds")))
        .as_ref()
}

/// Off is an empty pattern: brightness 0 would drop the trigger, and with it
/// `hw_pattern`'s access.
fn write(led: &Led, show: Show, rgb: Colour) -> std::io::Result<()> {
    let [rise, hold, fall, off] = breath(show);
    for channel in &led.channels {
        // Rounded up: a part of a colour is all of it on a plain on/off LED.
        let level = (channel
            .colour
            .map_or_else(|| rgb.into_iter().max().unwrap_or(0), |c| rgb[c])
            * channel.max)
            .div_ceil(255);
        if led.breathes {
            let pattern = if level == 0 {
                "\n".to_owned()
            } else {
                format!("0 {rise} {level} {hold} {level} {fall} 0 {off}\n")
            };
            std::fs::write(channel.dir.join("hw_pattern"), pattern)?;
        } else {
            std::fs::write(channel.dir.join("brightness"), format!("{level}\n"))?;
        }
    }
    Ok(())
}

fn apply(mut s: MutexGuard<'static, State>) {
    let show = s.show();
    let show = (show, s.colour(show));
    if s.shown == Some(show) {
        return;
    }
    s.shown = Some(show);
    drop(s);
    let Some(led) = led() else {
        return;
    };
    // The latest wins, whichever write runs first.
    io::spawn(async move {
        let r = blocking::unblock(move || {
            let mut written = WRITTEN.lock().unwrap_or_else(PoisonError::into_inner);
            let want = state().shown;
            if *written != want {
                if let Some((show, rgb)) = want {
                    write(led, show, rgb)?;
                }
                *written = want;
            }
            Ok::<_, std::io::Error>(())
        })
        .await;
        if let Err(e) = r {
            log::warn("status_led", e);
        }
    });
}

/// The unread notifications that light it.
pub fn notifications(unread: impl IntoIterator<Item = (i64, Kind)>) {
    let mut s = state();
    s.unread = unread.into_iter().collect();
    apply(s);
}

/// The screen went on or off.
pub fn screen(on: bool) {
    let mut s = state();
    s.touch(clock::now());
    s.screen_on = on;
    if on {
        return apply(s);
    }
    drop(s);
    // Lit once the colours are read, which may have changed.
    settings::with(|mut settings| {
        if led().is_some() {
            let there = QString::from(if *HAS_RED { ALL } else { NO_RED });
            let known = settings.get(&QString::from(COLOURS), &QVariant::default());
            if known.value::<QString>().as_ref() != Some(&there) {
                let there = QVariant::from(&there);
                settings.as_mut().set(&QString::from(COLOURS), &there);
            }
        }
        let mut s = state();
        s.colours = colours(*HAS_RED, |key| {
            let name = settings.get(&QString::from(key), &QVariant::default());
            name.value::<QString>().map(|n| n.to_string())
        });
        apply(s);
    });
}

/// The phone locked or unlocked.
pub fn locked(locked: bool) {
    let mut s = state();
    s.touch(clock::now());
    s.unlocked = !locked;
    s.touch(clock::now());
    apply(s);
}

pub fn battery(charging: bool, low: bool) {
    let mut s = state();
    s.battery = match (charging, low) {
        (true, _) => Battery::Charging,
        (false, true) => Battery::Low,
        (false, false) => Battery::Fine,
    };
    apply(s);
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::{colour, colours, find, has_red, Battery, Kind, Led, Show, State};

    fn write(led: &Led, show: Show) -> std::io::Result<()> {
        super::write(led, show, State::new(0).colour(show))
    }

    fn leds(names: &[&str], hw: bool) -> tempfile::TempDir {
        let root = tempfile::tempdir().unwrap();
        for name in names {
            let dir = root.path().join(name);
            std::fs::create_dir(&dir).unwrap();
            std::fs::write(dir.join("brightness"), "0").unwrap();
            std::fs::write(dir.join("max_brightness"), "255\n").unwrap();
            if hw {
                std::fs::write(dir.join("hw_pattern"), "").unwrap();
            }
        }
        root
    }

    fn read(root: &tempfile::TempDir, name: &str, file: &str) -> String {
        std::fs::read_to_string(root.path().join(name).join(file)).unwrap()
    }

    #[test]
    fn the_rgb_status_leds_breathe_a_missed_call_blue_and_charging_amber() {
        let root = leds(
            &["blue:status", "green:status", "red:status", "white:flash"],
            true,
        );
        let led = find(root.path()).unwrap();
        assert!(led.breathes);
        write(&led, Show::Call).unwrap();
        assert_eq!(
            read(&root, "blue:status", "hw_pattern"),
            "0 1040 255 40 255 1040 0 2100\n"
        );
        assert_eq!(read(&root, "red:status", "hw_pattern"), "\n");
        assert_eq!(read(&root, "green:status", "hw_pattern"), "\n");
        write(&led, Show::Charging).unwrap();
        assert_eq!(
            read(&root, "red:status", "hw_pattern"),
            "0 1600 255 510 255 1600 0 510\n"
        );
        assert_eq!(
            read(&root, "green:status", "hw_pattern"),
            "0 1600 64 510 64 1600 0 510\n"
        );
        assert_eq!(read(&root, "blue:status", "hw_pattern"), "\n");
    }

    #[test]
    fn without_a_hardware_pattern_it_is_steady() {
        let root = leds(&["blue:status", "green:status", "red:status"], false);
        let led = find(root.path()).unwrap();
        assert!(!led.breathes);
        write(&led, Show::Notification).unwrap();
        assert_eq!(read(&root, "green:status", "brightness"), "255\n");
        assert_eq!(read(&root, "red:status", "brightness"), "0\n");
        write(&led, Show::Off).unwrap();
        assert_eq!(read(&root, "green:status", "brightness"), "0\n");
    }

    #[test]
    fn one_status_led_shows_every_colour() {
        let root = leds(&["green:status", "white:flash"], false);
        let led = find(root.path()).unwrap();
        write(&led, Show::Call).unwrap();
        assert_eq!(read(&root, "green:status", "brightness"), "255\n");
        assert!(find(leds(&["white:flash"], false).path()).is_none());
    }

    #[test]
    fn it_lights_with_the_screen_off_for_what_came_since_the_phone_was_unlocked() {
        let mut s = State::new(100);
        s.screen_on = false;
        s.unread = vec![(50, Kind::Call)];
        assert_eq!(s.show(), Show::Off, "from before the shell started");
        s.unread.push((120, Kind::Notification));
        assert_eq!(s.show(), Show::Notification);
        s.unread.push((130, Kind::Call));
        assert_eq!(s.show(), Show::Call);

        // Woken on the lock screen and off again: still to see.
        s.touch(140);
        s.screen_on = true;
        assert_eq!(s.show(), Show::Off);
        s.touch(150);
        s.screen_on = false;
        assert_eq!(s.show(), Show::Call);

        s.unlocked = true;
        s.touch(160);
        assert_eq!(s.show(), Show::Off);
    }

    #[test]
    fn notifications_come_before_the_battery() {
        let mut s = State::new(0);
        s.screen_on = false;
        s.battery = Battery::Charging;
        assert_eq!(s.show(), Show::Charging);
        s.battery = Battery::Low;
        assert_eq!(s.show(), Show::LowBattery);
        s.unread = vec![(1, Kind::Notification)];
        assert_eq!(s.show(), Show::Notification);
    }

    #[test]
    fn leds_that_are_only_on_or_off_mix_the_colours() {
        let root = leds(&["blue:status", "green:status", "red:status"], false);
        for name in ["blue", "green", "red"] {
            let max = root.path().join(format!("{name}:status/max_brightness"));
            std::fs::write(max, "1\n").unwrap();
        }
        let led = find(root.path()).unwrap();
        for (name, lit) in [
            ("yellow", ["1\n", "1\n", "0\n"]),
            ("purple", ["1\n", "0\n", "1\n"]),
            ("white", ["1\n", "1\n", "1\n"]),
        ] {
            super::write(&led, Show::Call, colour(name).unwrap()).unwrap();
            let now =
                ["red", "green", "blue"].map(|c| read(&root, &format!("{c}:status"), "brightness"));
            assert_eq!(now, lit, "{name}");
        }
    }

    #[test]
    fn a_chosen_colour_is_used_and_one_that_is_off_gives_way() {
        let mut s = State::new(0);
        s.screen_on = false;
        s.unread = vec![(1, Kind::Call), (1, Kind::Email)];
        s.colours = colours(true, |key| match key {
            "led/call" => Some("off".into()),
            "led/email" => Some("purple".into()),
            "led/low" => Some("no such colour".into()),
            _ => None,
        });
        assert_eq!(s.show(), Show::Email);
        assert_eq!(s.colour(Show::Email), [255, 0, 255]);
        assert_eq!(s.colour(Show::LowBattery), [255, 0, 0]);
        s.unread = vec![(1, Kind::Call)];
        assert_eq!(s.show(), Show::Off);
    }

    #[test]
    fn a_phone_without_red_shows_cyan_for_the_battery() {
        assert!(!has_red(b"zinwa,q25\0mediatek,mt8781\0"));
        assert!(has_red(b"jolla,jp2601\0mediatek,mt6858\0"));
        let mut s = State::new(0);
        s.colours = colours(false, |key| (key == "led/call").then(|| "purple".into()));
        assert_eq!(s.colour(Show::Call), [0, 0, 255], "purple needs red");
        assert_eq!(s.colour(Show::LowBattery), [0, 255, 255]);
        assert_eq!(s.colour(Show::Charging), [0, 255, 255]);
    }
}
