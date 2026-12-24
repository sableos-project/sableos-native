//! North from one axis of the magnetometer, for a phone whose others are
//! swamped. A strong magnet beside an MMC5603 leaves its y and z answering
//! nothing, whatever the driver does, while x still reads the earth's field
//! on top of the magnet's.
//!
//! The gyroscope and gravity follow the phone as it turns, from a north that
//! is only guessed. What x reads is then the magnet's part, the same always,
//! and the earth's, which goes with how far x points along the guessed north
//! and east and up:
//!
//! ```text
//! x = offset + a (x · east) + c (x · north) + d (x · up)
//! ```
//!
//! Readings from a phone that has turned some way settle those four, and the
//! true north lies a east and c north of the guess.

use serde::{Deserialize, Serialize};

use super::fit::{cross, facing, normalised, Vector};

/// The accelerometer pulls the tilt right over about this many seconds.
const SETTLING: f64 = 0.8;
/// Slower than this, in radians a second, for a while is lying still: what
/// the gyroscope then reads is its own error.
const STILL: f64 = 0.03;
const STILL_AFTER: f64 = 0.7;

/// The phone's way up, and a level east and north that turn with it, all in
/// the device frame.
#[derive(Clone, Copy, Debug)]
pub struct Frame {
    pub up: Vector,
    pub east: Vector,
    pub north: Vector,
}

impl Frame {
    fn new(up: Vector) -> Option<Self> {
        let up = normalised(up)?;
        let aside = if up[1].abs() < 0.9 {
            [0.0, 1.0, 0.0]
        } else {
            [0.0, 0.0, -1.0]
        };
        let east = normalised(cross(aside, up))?;
        Some(Self {
            up,
            east,
            north: cross(up, east),
        })
    }

    /// Turned by `by`, an axis as long as the angle.
    fn turn(&mut self, by: Vector) {
        let angle = by.iter().map(|v| v * v).sum::<f64>().sqrt();
        if angle < 1e-9 {
            return;
        }
        let axis = by.map(|v| v / angle);
        let (sin, cos) = angle.sin_cos();
        let turned = |v: Vector| {
            let side = cross(axis, v);
            let along = (0..3).map(|i| axis[i] * v[i]).sum::<f64>() * (1.0 - cos);
            [0, 1, 2].map(|i| v[i] * cos + side[i] * sin + axis[i] * along)
        };
        // Square again after rounding.
        let (up, east) = (turned(self.up), turned(self.east));
        if let (Some(up), Some(north)) = (normalised(up), normalised(cross(up, east))) {
            *self = Self {
                up,
                north,
                east: cross(north, up),
            };
        }
    }
}

/// Follows the phone from the gyroscope, in radians a second, and gravity.
#[derive(Default)]
pub struct Motion {
    frame: Option<Frame>,
    error: Vector,
    still: f64,
}

impl Motion {
    pub fn frame(&self) -> Option<Frame> {
        self.frame
    }

    pub fn step(&mut self, seconds: f64, spin: Vector, gravity: Vector) {
        let Some(frame) = &mut self.frame else {
            self.frame = Frame::new(gravity);
            return;
        };
        let real = [0, 1, 2].map(|i| spin[i] - self.error[i]);
        let quiet = |v: Vector| v.iter().all(|v| v.abs() < STILL);
        // The error is at most a few degrees a second, so a phone at rest is
        // known before it is.
        let resting = quiet(real) || (self.still < STILL_AFTER && quiet(spin.map(|v| v / 3.0)));
        self.still = if resting { self.still + seconds } else { 0.0 };
        if self.still > STILL_AFTER {
            let share = (seconds / 1.5).min(1.0);
            self.error = [0, 1, 2].map(|i| self.error[i] + share * real[i]);
        }
        // What stays put in the world turns the other way in the phone.
        if !quiet(real) || self.still <= STILL_AFTER {
            frame.turn(real.map(|v| -v * seconds));
        }
        let strength = gravity.iter().map(|v| v * v).sum::<f64>().sqrt();
        let Some(up) = normalised(gravity) else {
            return;
        };
        // A hand's push is not gravity.
        let trust = (1.0 - (strength / 9.81 - 1.0).abs() * 4.0).max(0.0);
        let share = (seconds / SETTLING).min(1.0) * trust;
        frame.turn(cross(frame.up, up).map(|v| v * share));
    }
}

/// Gauss: how well a reading fits, and what the earth's field can be.
const NOISE: f64 = 0.03;
const LEVEL: f64 = 0.2;
const DOWN: f64 = -0.3;
/// The change in where x points that makes a reading worth adding.
const NEWS: f64 = 0.05;
/// How much of the older readings a new one leaves.
const KEPT: f64 = 0.985;
/// Degrees of doubt: when north is shown, and when it is sure.
const SHOWN: f64 = 25.0;
const SURE: f64 = 10.0;
/// Readings this far off, this many running: the magnet's part has changed.
const ASTRAY: f64 = 0.15;
const ASTRAY_FOR: u32 = 6;

/// What stays the same between one use and the next.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Magnet {
    pub offset: f64,
    pub down: f64,
}

type Four = [f64; 4];

#[derive(Default)]
pub struct North {
    square: [Four; 4],
    right: Four,
    last: Option<Vector>,
    /// Taken off every reading, to keep the sums small.
    base: Option<f64>,
    known: Option<Magnet>,
    astray: u32,
}

/// Where north is: a heading, and whether it is sure.
pub struct Bearing {
    pub degrees: f64,
    pub sure: bool,
}

impl North {
    pub fn new(known: Option<Magnet>) -> Self {
        Self {
            known,
            ..Self::default()
        }
    }

    /// A reading of x, in gauss, with the phone as in `frame`.
    pub fn add(&mut self, x: f64, frame: &Frame) {
        let at = [frame.east[0], frame.north[0], frame.up[0]];
        let moved = self.last.is_none_or(|l| {
            let d = [0, 1, 2].map(|i| at[i] - l[i]);
            d.iter().map(|v| v * v).sum::<f64>().sqrt() > NEWS
        });
        if !moved {
            return;
        }
        self.last = Some(at);
        let base = *self.base.get_or_insert(x);
        let row = [1.0, at[0], at[1], at[2]];
        if let Some((now, _)) = self.solve() {
            let off = x - base - (0..4).map(|i| now[i] * row[i]).sum::<f64>();
            self.astray = if off.abs() > ASTRAY {
                self.astray + 1
            } else {
                0
            };
            if self.astray >= ASTRAY_FOR {
                *self = Self::default();
                self.base = Some(x);
                self.last = Some(at);
                return self.sum(row, 0.0);
            }
        }
        self.sum(row, x - base);
    }

    fn sum(&mut self, row: Four, x: f64) {
        for i in 0..4 {
            for j in 0..4 {
                self.square[i][j] = self.square[i][j] * KEPT + row[i] * row[j];
            }
            self.right[i] = self.right[i] * KEPT + row[i] * x;
        }
    }

    /// The four, and how unsure each is with each.
    fn solve(&self) -> Option<(Four, [Four; 4])> {
        let base = self.base?;
        let weight = 1.0 / (NOISE * NOISE);
        let mut m = self.square.map(|row| row.map(|v| v * weight));
        let mut r = self.right.map(|v| v * weight);
        let mut expect = |i: usize, value: f64, within: f64| {
            m[i][i] += 1.0 / (within * within);
            r[i] += value / (within * within);
        };
        // The magnet's part drifts a little as the phone warms.
        match self.known {
            Some(k) => expect(0, k.offset - base, 0.3),
            None => expect(0, 0.0, 3.0),
        }
        expect(1, 0.0, LEVEL);
        expect(2, 0.0, LEVEL);
        match self.known {
            Some(k) => expect(3, k.down, 0.06),
            None => expect(3, DOWN, 0.15),
        }
        let unsure = inverse(m)?;
        let four = [0, 1, 2, 3].map(|i| (0..4).map(|j| unsure[i][j] * r[j]).sum());
        Some((four, unsure))
    }

    pub fn bearing(&self, frame: &Frame) -> Option<Bearing> {
        let ([_, a, c, _], unsure) = self.solve()?;
        let level = a.hypot(c);
        if level < 0.03 {
            return None;
        }
        // Across the direction of north, in degrees.
        let (e, n) = (a / level, c / level);
        let across = n * n * unsure[1][1] + e * e * unsure[2][2] - 2.0 * e * n * unsure[1][2];
        let doubt = (across.max(0.0).sqrt() / level).to_degrees();
        if doubt > SHOWN {
            return None;
        }
        let north = [0, 1, 2].map(|i| frame.east[i] * e + frame.north[i] * n);
        Some(Bearing {
            degrees: facing(frame.up, cross(north, frame.up), north)?,
            sure: doubt < SURE,
        })
    }

    /// Worth keeping once north is sure.
    pub fn magnet(&self) -> Option<Magnet> {
        let (four, _) = self.solve()?;
        Some(Magnet {
            offset: self.base? + four[0],
            down: four[3],
        })
    }
}

/// Gauss-Jordan; the matrix is symmetric and positive, so no pivoting.
fn inverse(mut m: [Four; 4]) -> Option<[Four; 4]> {
    let mut out = [[0.0; 4]; 4];
    for (i, row) in out.iter_mut().enumerate() {
        row[i] = 1.0;
    }
    for i in 0..4 {
        let pivot = m[i][i];
        if pivot.abs() < 1e-12 {
            return None;
        }
        m[i] = m[i].map(|v| v / pivot);
        out[i] = out[i].map(|v| v / pivot);
        let (row, right) = (m[i], out[i]);
        for j in (0..4).filter(|j| *j != i) {
            let k = m[j][i];
            for c in 0..4 {
                m[j][c] -= k * row[c];
                out[j][c] -= k * right[c];
            }
        }
    }
    Some(out)
}

#[cfg(test)]
#[allow(clippy::expect_used, reason = "tests")]
mod tests {
    use super::{Bearing, Frame, Magnet, Motion, North};
    use crate::compass::fit::{cross, facing, Vector};

    const STEP: f64 = 0.01;
    /// New York's field: 0.2 G north, 0.47 G down; x hears 0.7 of it.
    const REACH: f64 = 0.7;

    /// A phone in a hand: the truth, and what its sensors make of it.
    struct Hand {
        real: Frame,
        motion: Motion,
        north: North,
        offset: f64,
        ticks: u32,
        noise: u32,
    }

    impl Hand {
        fn new(offset: f64, known: Option<Magnet>) -> Self {
            // Flat, its top to the east.
            Self {
                real: Frame {
                    up: [0.0, 0.0, 1.0],
                    east: [0.0, 1.0, 0.0],
                    north: [-1.0, 0.0, 0.0],
                },
                motion: Motion::default(),
                north: North::new(known),
                offset,
                ticks: 0,
                noise: 7,
            }
        }
        fn hiss(&mut self) -> f64 {
            self.noise = self.noise.wrapping_mul(1_103_515_245).wrapping_add(12_345);
            f64::from(self.noise >> 16) / 32_768.0 - 1.0
        }
        /// Turned about an axis of the phone, degrees a second for so long.
        fn turn(&mut self, rate: Vector, seconds: f64) {
            let mut left = seconds;
            while left > 0.0 {
                left -= STEP;
                let spin = rate.map(f64::to_radians);
                self.real.turn(spin.map(|v| -v * STEP));
                let gravity = self.real.up.map(|v| v * 9.81);
                let error = [0.02, -0.015, 0.012];
                let read = [0, 1, 2].map(|i| spin[i] + error[i] + self.hiss() * 0.004);
                let felt = gravity.map(|v| v + self.hiss() * 0.1);
                self.motion.step(STEP, read, felt);
                self.ticks += 1;
                if self.ticks.is_multiple_of(10) {
                    let earth = 0.2 * self.real.north[0] - 0.47 * self.real.up[0];
                    let x = self.offset + REACH * earth + self.hiss() * 0.008;
                    let frame = self.motion.frame().expect("it has begun");
                    self.north.add(x, &frame);
                }
            }
        }
        fn found(&self) -> Option<Bearing> {
            self.north.bearing(&self.motion.frame()?)
        }
        fn off(&self) -> f64 {
            let real = facing(self.real.up, self.real.east, self.real.north).expect("it faces");
            let found = self.found().expect("north is known").degrees;
            let d = (real - found).rem_euclid(360.0);
            d.min(360.0 - d)
        }
    }

    #[test]
    fn lying_still_finds_nothing() {
        let mut hand = Hand::new(25.2, None);
        hand.turn([0.0; 3], 4.0);
        assert!(hand.found().is_none());
    }

    #[test]
    fn one_turn_on_a_table_finds_north() {
        for way in [60.0, -60.0] {
            let mut hand = Hand::new(25.2, None);
            hand.turn([0.0; 3], 2.0);
            hand.turn([0.0, 0.0, way], 6.0);
            assert!(hand.found().is_some_and(|f| f.sure));
            assert!(hand.off() < 8.0, "{}", hand.off());
        }
    }

    #[test]
    fn it_stays_right_as_the_phone_is_raised_and_turned() {
        let mut hand = Hand::new(-25.0, None);
        hand.turn([0.0; 3], 2.0);
        hand.turn([0.0, 0.0, 70.0], 5.0);
        for spin in [[40.0, 0.0, 0.0], [0.0, 50.0, 10.0], [-30.0, 0.0, 35.0]] {
            hand.turn(spin, 1.5);
            assert!(hand.off() < 10.0, "{spin:?}: {}", hand.off());
        }
        // Left on a desk for some minutes.
        hand.turn([0.0; 3], 240.0);
        assert!(hand.off() < 10.0, "{}", hand.off());
    }

    #[test]
    fn a_known_magnet_needs_less_of_a_turn() {
        let mut hand = Hand::new(25.2, None);
        hand.turn([0.0; 3], 2.0);
        hand.turn([20.0, 10.0, 60.0], 8.0);
        let known = hand.north.magnet();
        let mut again = Hand::new(25.25, known);
        again.turn([0.0; 3], 2.0);
        again.turn([0.0, 0.0, 60.0], 2.0);
        assert!(again.off() < 20.0, "{}", again.off());
    }

    #[test]
    fn another_magnet_is_got_over() {
        let mut hand = Hand::new(25.2, None);
        hand.turn([0.0; 3], 2.0);
        hand.turn([0.0, 0.0, 60.0], 6.0);
        hand.offset = 27.9;
        hand.turn([0.0, 0.0, 60.0], 9.0);
        assert!(hand.off() < 10.0, "{}", hand.off());
    }

    #[test]
    fn a_frame_stays_square() {
        let mut frame = Frame::new([0.1, 0.9, 0.3]).expect("up is known");
        for _ in 0..5000 {
            frame.turn([0.01, -0.02, 0.013]);
        }
        let east = cross(frame.north, frame.up);
        assert!((0..3).all(|i| (east[i] - frame.east[i]).abs() < 1e-9));
    }
}
