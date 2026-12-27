//! The compass: the IIO magnetometer, tilt-compensated by the accelerometer
//! and calibrated for the phone's own magnets. It reads only while an app
//! holds it (`Sensor1.StartCompass`) and the screen is on. The calibration
//! is learnt from the readings whenever the phone moves, kept in
//! `$XDG_STATE_HOME/marathon/compass.json`, and replaced once the field
//! stops fitting it, as when a magnet comes close. Where a magnet in the phone
//! swamps two of the axes, the gyroscope makes up for them (`turned`).

mod fit;
mod turned;

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock, PoisonError};
use std::time::{Duration, Instant};

use async_channel::Sender;
use async_io::Timer;
use futures_lite::{future, StreamExt};

use crate::io::{self, read};
use crate::{ipc, log, stored};
use fit::{Calibration, Learner, Range, Vector, UNITS};
use turned::{Frame, Magnet, Motion, North};

const PERIOD: Duration = Duration::from_millis(100);
const STATE: &str = "compass.json";
const MAGNET: &str = "compass-magnet.json";
/// How often the gyroscope is read while it is needed.
const SPIN: Duration = Duration::from_millis(10);
/// Gauss along x, from which an MMC5603's other axes no longer answer.
const SWAMPED: f64 = 5.0;
/// The calibrated field may miss its radius by this share, on average,
/// before the calibration is taken as stale.
const STALE: f64 = 0.15;
/// The weight of a new reading in that average, and in the heading's.
const SMOOTHING: f64 = 0.3;
const AVERAGING: f64 = 0.05;

static ASKS: OnceLock<Sender<Ask>> = OnceLock::new();

pub(crate) enum Ask {
    Hold(String),
    Release(String),
    Left(String),
    Screen(bool),
}

/// An IIO device's three axes of one kind, in the device frame.
struct Axes {
    files: [PathBuf; 3],
    offset: Vector,
    scale: Vector,
    matrix: [Vector; 3],
}

impl Axes {
    fn find(root: &Path, kind: &str) -> Option<Self> {
        let mut dirs: Vec<PathBuf> = std::fs::read_dir(root)
            .ok()?
            .flatten()
            .map(|e| e.path())
            .collect();
        dirs.sort();
        let dir = dirs
            .into_iter()
            .find(|d| d.join(format!("in_{kind}_x_raw")).exists())?;
        let matrix = [
            "mount_matrix",
            "in_mount_matrix",
            &format!("in_{kind}_mount_matrix"),
        ]
        .iter()
        .find_map(|name| matrix(&std::fs::read_to_string(dir.join(name)).ok()?))
        .unwrap_or([[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]);
        // One for all axes, or one for each.
        let each = |what: &str| -> Option<Vector> {
            let shared = read(dir.join(format!("in_{kind}_{what}")));
            let [x, y, z] = ["x", "y", "z"]
                .map(|a| shared.or_else(|| read(dir.join(format!("in_{kind}_{a}_{what}")))));
            Some([x?, y?, z?])
        };
        Some(Self {
            files: ["x", "y", "z"].map(|a| dir.join(format!("in_{kind}_{a}_raw"))),
            offset: each("offset").unwrap_or_default(),
            scale: each("scale")?,
            matrix,
        })
    }

    /// Each read starts a measurement and waits for it.
    fn read(&self) -> Option<Vector> {
        let mut raw = [0.0; 3];
        for (axis, value) in raw.iter_mut().enumerate() {
            *value = self.axis(axis)?;
        }
        Some(self.matrix.map(|row| (0..3).map(|i| row[i] * raw[i]).sum()))
    }

    /// The first axis on its own, as the sensor has it.
    fn first(&self) -> Option<f64> {
        self.axis(0)
    }

    fn axis(&self, axis: usize) -> Option<f64> {
        Some((read::<f64>(&self.files[axis])? + self.offset[axis]) * self.scale[axis])
    }

    fn is(&self, chip: &str) -> bool {
        self.files[0]
            .parent()
            .and_then(|dir| std::fs::read_to_string(dir.join("name")).ok())
            .is_some_and(|name| name.trim().starts_with(chip))
    }
}

/// An IIO `mount_matrix`: "a, b, c; d, e, f; g, h, i", rows first.
fn matrix(text: &str) -> Option<[Vector; 3]> {
    let rows: Vec<Vec<f64>> = text
        .trim()
        .split(';')
        .map(|row| row.split(',').map(|v| v.trim().parse().ok()).collect())
        .collect::<Option<_>>()?;
    let row = |i: usize| -> Option<Vector> { rows.get(i)?.as_slice().try_into().ok() };
    Some([row(0)?, row(1)?, row(2)?])
}

/// Starts the compass if the phone has a magnetometer and an accelerometer;
/// whether it runs.
pub(crate) fn start(root: &Path) -> bool {
    if available() {
        return true;
    }
    let (Some(field), Some(gravity)) = (Axes::find(root, "magn"), Axes::find(root, "accel")) else {
        return false;
    };
    let sensors = Sensors {
        may_swamp: field.is("mmc56"),
        spin: Axes::find(root, "anglvel"),
        field,
        gravity,
    };
    let (tx, rx) = async_channel::bounded(16);
    if ASKS.set(tx).is_err() {
        return true;
    }
    let (left, gone) = async_channel::bounded(16);
    io::each_session_bus(move |session| crate::location::follow_left(session, left.clone()));
    io::spawn(async move {
        let asks = rx.or(gone.map(Ask::Left));
        run(sensors, asks).await;
    });
    true
}

pub(crate) fn available() -> bool {
    ASKS.get().is_some()
}

pub(crate) async fn ask(ask: Ask) {
    if let Some(asks) = ASKS.get() {
        asks.send(ask).await.ok();
    }
}

pub(crate) fn screen(on: bool) {
    if let Some(asks) = ASKS.get() {
        asks.try_send(Ask::Screen(on)).ok();
    }
}

fn same(a: f64, b: f64) -> bool {
    (a - b).abs() < f64::EPSILON
}

struct Sensors {
    field: Axes,
    gravity: Axes,
    spin: Option<Axes>,
    may_swamp: bool,
}

/// Follows how the phone turns, on a thread of its own: a turn missed is a
/// turn lost. It ends when this is dropped.
struct Follower {
    motion: Arc<Mutex<Motion>>,
    done: Arc<AtomicBool>,
}

impl Follower {
    fn new(sensors: &Arc<Sensors>) -> Self {
        let motion = Arc::new(Mutex::new(Motion::default()));
        let done = Arc::new(AtomicBool::new(false));
        let (sensors, follows, stop) =
            (Arc::clone(sensors), Arc::clone(&motion), Arc::clone(&done));
        let thread = std::thread::Builder::new().name("compass".into());
        let started = thread.spawn(move || {
            let mut last = Instant::now();
            while !stop.load(Ordering::Relaxed) {
                std::thread::sleep(SPIN);
                let spin = sensors.spin.as_ref().and_then(Axes::read);
                let (Some(spin), Some(gravity)) = (spin, sensors.gravity.read()) else {
                    continue;
                };
                let now = Instant::now();
                // After a pause what was missed is not known.
                let seconds = (now - last).as_secs_f64().min(0.1);
                last = now;
                let mut motion = follows.lock().unwrap_or_else(PoisonError::into_inner);
                motion.step(seconds, spin, gravity);
            }
        });
        if let Err(e) = started {
            log::warn("compass", format_args!("{e}"));
        }
        Self { motion, done }
    }
}

impl Drop for Follower {
    fn drop(&mut self) {
        self.done.store(true, Ordering::Relaxed);
    }
}

/// What x reads, and how the phone lay while it did.
fn first_axis(sensors: &Sensors, motion: &Mutex<Motion>) -> Option<(f64, Frame)> {
    let frame = || {
        motion
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .frame()
    };
    let before = frame()?;
    let x = sensors.field.first()?;
    let after = frame()?;
    let half = |a: Vector, b: Vector| [0, 1, 2].map(|i| f64::midpoint(a[i], b[i]));
    Some((
        x,
        Frame {
            up: half(before.up, after.up),
            east: half(before.east, after.east),
            north: half(before.north, after.north),
        },
    ))
}

enum Event {
    Ask(Ask),
    Tick,
}

struct Reading {
    calibration: Option<Calibration>,
    /// One for each unit the driver may be giving; only the right one fits.
    learners: [Learner; UNITS.len()],
    range: Range,
    /// The calibrated field's average miss.
    miss: f64,
    /// The smoothed heading as a unit vector, east and north.
    smoothed: Option<(f64, f64)>,
    sent: Option<(i32, bool)>,
    /// The smoothed direction away from the ground, and what was sent of it.
    up: Option<Vector>,
    sent_up: Option<[i32; 3]>,
    /// For a swamped sensor: what follows the phone, and what it has learnt.
    follower: Option<Follower>,
    north: North,
    magnet: Option<Magnet>,
}

async fn run(sensors: Sensors, asks: impl futures_lite::Stream<Item = Ask>) {
    let mut asks = std::pin::pin!(asks);
    let mut holders: HashSet<String> = HashSet::new();
    let mut screen_on = true;
    let mut state = Reading {
        calibration: stored::load(STATE),
        learners: Default::default(),
        range: Range::default(),
        miss: 0.0,
        smoothed: None,
        sent: None,
        up: None,
        sent_up: None,
        follower: None,
        north: North::default(),
        magnet: stored::load(MAGNET),
    };
    let sensors = Arc::new(sensors);
    loop {
        let reading = !holders.is_empty() && screen_on;
        let event = if reading {
            future::or(async { asks.next().await.map(Event::Ask) }, async {
                Timer::after(PERIOD).await;
                Some(Event::Tick)
            })
            .await
        } else {
            asks.next().await.map(Event::Ask)
        };
        match event {
            None => return,
            Some(Event::Ask(Ask::Hold(name))) => {
                // A new holder hears the heading as it is.
                state.sent = None;
                state.sent_up = None;
                holders.insert(name);
            }
            Some(Event::Ask(Ask::Release(name) | Ask::Left(name))) => {
                holders.remove(&name);
            }
            Some(Event::Ask(Ask::Screen(on))) => screen_on = on,
            Some(Event::Tick) => {
                let read = Arc::clone(&sensors);
                if let Some(follower) = &state.follower {
                    let motion = Arc::clone(&follower.motion);
                    let sample = blocking::unblock(move || first_axis(&read, &motion));
                    if let Some((x, frame)) = sample.await {
                        state.turned(x, &frame);
                    }
                    continue;
                }
                let sample =
                    blocking::unblock(move || Some((read.field.read()?, read.gravity.read()?)));
                if let Some((raw, up)) = sample.await {
                    let swamped = sensors.may_swamp && raw[0].abs() > SWAMPED;
                    if swamped && sensors.spin.is_some() {
                        state.north = North::new(state.magnet);
                        state.follower = Some(Follower::new(&sensors));
                    } else {
                        state.take(raw, up);
                    }
                }
            }
        }
        if (holders.is_empty() || !screen_on) && reading {
            state.keep_magnet();
            state.follower = None;
            state.smoothed = None;
            state.sent = None;
            state.up = None;
            state.sent_up = None;
        }
    }
}

impl Reading {
    fn take(&mut self, raw: Vector, up: Vector) {
        self.level(up);
        for (learner, unit) in self.learners.iter_mut().zip(UNITS) {
            let reading = raw.map(|v| v * unit);
            if !learner.add(reading) {
                continue;
            }
            let current = self.calibration.filter(|c| same(c.unit, unit));
            let Some(mut better) = learner.fit(current.as_ref()) else {
                continue;
            };
            better.unit = unit;
            // Dips about 67° down in Ireland: a frame that dips up has the
            // magnetometer's mount matrix wrong.
            log::warn(
                "compass",
                format_args!(
                    "calibrated: {:.2} G, dipping {:.0}° down, offset {:?}",
                    better.radius,
                    fit::dip(up, better.apply(reading)),
                    better.centre
                ),
            );
            self.calibration = Some(better);
            self.miss = 0.0;
            if let Err(e) = stored::save(STATE, &better) {
                log::warn("compass", format_args!("{e}"));
            }
        }
        let Some(calibration) = self.calibration else {
            // Roughly, from one turn of the phone, until enough is known.
            self.range.add(raw);
            match self.range.field(raw).and_then(|f| fit::heading(up, f)) {
                Some(degrees) => self.show(degrees, false),
                None => self.send(-1.0, false),
            }
            return;
        };
        let raw = raw.map(|v| v * calibration.unit);
        let was_fresh = self.miss < STALE;
        self.miss += AVERAGING * (calibration.error(raw).abs() - self.miss);
        let fresh = self.miss < STALE;
        // The field changed under the old readings too.
        if was_fresh && !fresh {
            self.learners.iter_mut().for_each(Learner::clear);
        }
        let Some(degrees) = fit::heading(up, calibration.apply(raw)) else {
            return;
        };
        self.show(degrees, fresh);
    }

    /// The same for a swamped sensor, from its one axis and the turns.
    fn turned(&mut self, x: f64, frame: &Frame) {
        self.level(frame.up);
        if x.abs() < SWAMPED {
            // The magnet is gone, and the other axes are back.
            self.follower = None;
            return;
        }
        self.north.add(x, frame);
        match self.north.bearing(frame) {
            Some(bearing) => {
                if bearing.sure {
                    self.magnet = self.north.magnet();
                }
                self.show(bearing.degrees, bearing.sure);
            }
            None => self.send(-1.0, false),
        }
    }

    fn keep_magnet(&self) {
        if let (Some(_), Some(magnet)) = (&self.follower, &self.magnet) {
            if let Err(e) = stored::save(MAGNET, magnet) {
                log::warn("compass", format_args!("{e}"));
            }
        }
    }

    fn show(&mut self, degrees: f64, fresh: bool) {
        let (e, n) = degrees.to_radians().sin_cos();
        let (se, sn) = self.smoothed.map_or((e, n), |(se, sn)| {
            (se + SMOOTHING * (e - se), sn + SMOOTHING * (n - sn))
        });
        self.smoothed = Some((se, sn));
        self.send(se.atan2(sn).to_degrees().rem_euclid(360.0), fresh);
    }

    /// How the phone lies, for a dial that stays level: the direction away
    /// from the ground, of length 1, in hundredths.
    fn level(&mut self, up: Vector) {
        let length = up.iter().map(|v| v * v).sum::<f64>().sqrt();
        if length < f64::EPSILON {
            return;
        }
        let old = self.up.unwrap_or_else(|| up.map(|v| v / length));
        let new = [0, 1, 2].map(|i| old[i] + SMOOTHING * (up[i] / length - old[i]));
        self.up = Some(new);
        #[allow(clippy::cast_possible_truncation, reason = "at most 100")]
        let shown = new.map(|v| (v * 100.0).round() as i32);
        if self.sent_up != Some(shown) {
            self.sent_up = Some(shown);
            let [x, y, z] = shown.map(|v| f64::from(v) / 100.0);
            ipc::signal("Sensor", "UpChanged", (x, y, z));
        }
    }

    /// Only whole-degree changes go on the bus.
    fn send(&mut self, heading: f64, calibrated: bool) {
        #[allow(clippy::cast_possible_truncation, reason = "a heading in degrees")]
        let shown = (heading.round() as i32, calibrated);
        if self.sent != Some(shown) {
            self.sent = Some(shown);
            ipc::signal("Sensor", "HeadingChanged", (heading, calibrated));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{matrix, Axes};

    #[test]
    #[allow(clippy::unwrap_used, reason = "tests")]
    fn the_scale_may_be_for_all_axes_or_for_each() {
        let root = tempfile::tempdir().unwrap();
        let dir = root.path().join("iio:device0");
        std::fs::create_dir(&dir).unwrap();
        let file = |name: &str, text: &str| std::fs::write(dir.join(name), text).unwrap();
        for (axis, raw) in [("x", "-20\n"), ("y", "30\n"), ("z", "4\n")] {
            file(&format!("in_magn_{axis}_raw"), raw);
        }
        let field = || Axes::find(root.path(), "magn")?.read();
        assert_eq!(field(), None);
        file("in_magn_x_scale", "0.5\n");
        file("in_magn_y_scale", "0.25\n");
        file("in_magn_z_scale", "2\n");
        assert_eq!(field(), Some([-10.0, 7.5, 8.0]));
        file("in_magn_scale", "0.5\n");
        assert_eq!(field(), Some([-10.0, 15.0, 2.0]));
    }

    #[test]
    fn reads_an_iio_mount_matrix() {
        assert_eq!(
            matrix("0, -1, 0; 1, 0, 0; 0, 0, 1\n"),
            Some([[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]])
        );
        assert_eq!(matrix("1, 0; 0, 1"), None);
    }
}
