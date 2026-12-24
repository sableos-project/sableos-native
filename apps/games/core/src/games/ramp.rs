//! Ramp Rush: a stunt car seen from behind, over ramps and gaps.

use super::tilt::{Brush, Lean, Stage};
use super::verdict;
use crate::canvas::{fade, mix, Canvas, Color, Rect, WHITE};
use crate::game::{Bar, Extra, Game, Key};
use crate::store;
use std::f32::consts::{PI, TAU};

const BEST: &str = "ramprush.best";
const COLOR: &str = "ramprush.car";
const CARS: [&str; 4] = [
    "ramp_car_blue.png",
    "ramp_car_red.png",
    "ramp_car_green.png",
    "ramp_car_orange.png",
];
/// How far the eye is behind and over the car, and how many bits it sees.
const BEHIND: f32 = 3.2;
const OVER: f32 = 2.1;
const SEES: usize = 110;
/// Half the road.
const ROAD: f32 = 2.0;
const TOP: f32 = 30.0;
const GAINS: f32 = 11.0;
const BRAKES: f32 = 30.0;
const BOOSTED: f32 = 44.0;
const BOOST: f32 = 1.6;
const GRAVITY: f32 = 26.0;
const ROLLS: f32 = 7.5;
/// How far down the floor of a gap is.
const CANYON: f32 = 9.0;
/// Cells to the side for one across at one away.
const LENS: f32 = 6.0;
const ACCENT: u32 = 0xFFFF_B26B;

#[derive(Clone, Copy, PartialEq, Debug)]
enum Kind {
    Road,
    Ramp,
    Gap,
    Boost,
    Check,
}
use Kind::{Boost, Check, Gap, Ramp, Road};

/// So many bits of road, how each bends, how much they rise in all, and what
/// they are.
type Part = (usize, f32, f32, Kind);

const SUNSET: [Part; 18] = [
    (40, 0.0, 0.0, Road),
    (50, 0.02, 0.0, Road),
    (30, 0.0, 4.0, Road),
    (30, 0.0, -4.0, Road),
    (8, 0.0, 0.0, Check),
    (12, 0.0, 3.0, Ramp),
    (14, 0.0, 0.0, Gap),
    (40, 0.0, -3.0, Road),
    (40, -0.025, 0.0, Road),
    (10, 0.0, 0.0, Boost),
    (40, 0.0, 0.0, Road),
    (8, 0.0, 0.0, Check),
    (12, 0.0, 3.5, Ramp),
    (18, 0.0, 0.0, Gap),
    (40, 0.0, -3.5, Road),
    (50, 0.03, 2.0, Road),
    (50, -0.03, -2.0, Road),
    (40, 0.0, 0.0, Road),
];
const CANYONS: [Part; 20] = [
    (40, 0.0, 0.0, Road),
    (10, 0.0, 0.0, Boost),
    (30, 0.0, 0.0, Road),
    (12, 0.0, 3.0, Ramp),
    (16, 0.0, 0.0, Gap),
    (30, 0.0, -3.0, Road),
    (8, 0.0, 0.0, Check),
    (60, 0.035, 5.0, Road),
    (60, -0.035, -5.0, Road),
    (10, 0.0, 0.0, Boost),
    (20, 0.0, 0.0, Road),
    (14, 0.0, 4.5, Ramp),
    (24, 0.0, 0.0, Gap),
    (40, 0.0, -4.5, Road),
    (8, 0.0, 0.0, Check),
    (40, 0.02, 0.0, Road),
    (12, 0.0, 3.0, Ramp),
    (16, 0.0, 0.0, Gap),
    (30, 0.0, -3.0, Road),
    (40, 0.0, 0.0, Road),
];
const SKY: [Part; 19] = [
    (30, 0.0, 0.0, Road),
    (10, 0.0, 0.0, Boost),
    (14, 0.0, 5.0, Ramp),
    (26, 0.0, 0.0, Gap),
    (30, 0.0, -5.0, Road),
    (8, 0.0, 0.0, Check),
    (50, -0.04, 3.0, Road),
    (50, 0.04, -3.0, Road),
    (10, 0.0, 0.0, Boost),
    (14, 0.0, 5.0, Ramp),
    (28, 0.0, 0.0, Gap),
    (30, 0.0, -5.0, Road),
    (8, 0.0, 0.0, Check),
    (40, 0.03, 0.0, Road),
    (10, 0.0, 0.0, Boost),
    (16, 0.0, 6.0, Ramp),
    (30, 0.0, 0.0, Gap),
    (40, 0.0, -6.0, Road),
    (40, 0.0, 0.0, Road),
];
const TRACKS: [(&str, &[Part]); 3] = [
    ("Sunset Hop", &SUNSET),
    ("Canyon Line", &CANYONS),
    ("Sky Jumps", &SKY),
];

/// The near edge of a bit of road.
#[derive(Clone, Copy)]
struct Bit {
    x: f32,
    y: f32,
    kind: Kind,
    first: bool,
}

fn build(parts: &[Part]) -> Vec<Bit> {
    let mut out = Vec::new();
    let (mut x, mut dx, mut y) = (0.0, 0.0, 0.0);
    for (n, bend, rise, kind) in parts {
        for i in 0..*n {
            // Hills come and go gently; a ramp is straight, to throw the car.
            let up = |i: usize| {
                let t = i as f32 / *n as f32;
                if *kind == Ramp {
                    t
                } else {
                    (1.0 - (PI * t).cos()) / 2.0
                }
            };
            out.push(Bit {
                x,
                y,
                kind: *kind,
                first: i == 0,
            });
            y += rise * (up(i + 1) - up(i));
            dx += bend;
            x += dx;
        }
    }
    out.push(Bit {
        x,
        y,
        kind: Road,
        first: false,
    });
    out
}

pub struct RampRush {
    stage: Stage,
    lean: Lean,
    track: usize,
    bits: Vec<Bit>,
    z: f32,
    x: f32,
    v: f32,
    h: f32,
    up: f32,
    air: bool,
    roll: f32,
    /// How steep the road was a moment ago, for taking off.
    slope: f32,
    /// Where a crash starts again.
    flag: f32,
    clock: f32,
    total: f32,
    boost: f32,
    fuel: f32,
    rolls: i32,
    said: String,
    saying: f32,
    done: bool,
    color: usize,
    trembled: f32,
}

impl Default for RampRush {
    fn default() -> Self {
        let mut game = Self {
            stage: Stage::default(),
            lean: Lean::default(),
            track: 0,
            bits: Vec::new(),
            z: 0.0,
            x: 0.0,
            v: 0.0,
            h: 0.0,
            up: 0.0,
            air: false,
            roll: 0.0,
            slope: 0.0,
            flag: 0.0,
            clock: 0.0,
            total: 0.0,
            boost: 0.0,
            fuel: 1.0,
            rolls: 0,
            said: String::new(),
            saying: 0.0,
            done: false,
            color: (store::number(COLOR) as usize).min(CARS.len() - 1),
            trembled: 0.0,
        };
        game.restart();
        game
    }
}

impl RampRush {
    fn bit(&self, i: usize) -> Bit {
        self.bits[i.min(self.bits.len() - 1)]
    }
    /// The road's middle and height at `z`, and what it is there.
    fn road(&self, z: f32) -> (f32, f32, Kind) {
        let z = z.max(0.0);
        let i = z as usize;
        let (a, b, f) = (self.bit(i), self.bit(i + 1), z - i as f32);
        (a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, a.kind)
    }
    fn end(&self) -> f32 {
        self.bits.len() as f32 - 30.0
    }
    fn put(&mut self, z: f32) {
        self.h = self.road(z).1;
        self.z = z;
        (self.x, self.v, self.up, self.roll) = (0.0, 0.0, 0.0, 0.0);
        self.slope = 0.0;
        self.air = false;
    }
    fn start(&mut self, track: usize) {
        self.track = track;
        self.bits = build(TRACKS[track].1);
        self.flag = 2.0;
        self.put(2.0);
        self.clock = 0.0;
        self.boost = 0.0;
        self.fuel = 1.0;
        self.say(TRACKS[track].0.into());
        self.saying = 2.0;
    }
    fn say(&mut self, what: String) {
        self.said = what;
        self.saying = 1.3;
    }
    fn crash(&mut self, what: &str) {
        self.say(what.into());
        self.trembled = 1.0;
        self.clock += 1.0;
        self.put(self.flag);
    }
    fn spend(&mut self) {
        if self.done {
            self.restart();
        } else if self.fuel >= 0.25 && self.boost <= 0.0 {
            self.boost = BOOST * self.fuel;
            self.fuel = 0.0;
        }
    }
    fn repaint(&mut self) {
        self.color = (self.color + 1) % CARS.len();
        store::write(COLOR, &self.color.to_string());
    }

    /// One small step of time; false after a crash.
    fn drive(&mut self, h: f32) -> bool {
        let (lean, back) = self.lean.now();
        let (_, under, kind) = self.road(self.z);
        let mut top = if self.boost > 0.0 { BOOSTED } else { TOP };
        if !self.air && self.x.abs() > 1.1 {
            // Off the road's side.
            top *= 0.45;
        }
        self.v = if back > 0.55 && !self.air {
            (self.v - BRAKES * h).max(0.0)
        } else if self.v > top {
            (self.v - BRAKES * 0.5 * h).max(top)
        } else {
            let gains = if self.boost > 0.0 { GAINS * 2.5 } else { GAINS };
            (self.v + gains * h).min(top)
        };
        if kind == Boost && !self.air {
            self.boost = self.boost.max(0.8);
        }
        self.boost = (self.boost - h).max(0.0);
        let on = self.z + self.v * h;
        if self.air {
            self.up -= GRAVITY * h;
            self.h += self.up * h;
            self.roll += lean * ROLLS * h;
            self.z = on;
            let (_, ground, kind) = self.road(self.z);
            if kind == Gap {
                if self.h < ground - 6.0 {
                    self.crash("Into the canyon!");
                    return false;
                }
            } else if self.h <= ground {
                return self.land(ground);
            }
            return true;
        }
        // The road's bend pushes the car out.
        let i = self.z as usize;
        let (a, b, c) = (
            self.bit(i.saturating_sub(1)).x,
            self.bit(i).x,
            self.bit(i + 1).x,
        );
        let bend = c - b - (b - a);
        let side = lean * 2.4 - bend * self.v * 0.9;
        self.x = (self.x + side * h * (self.v / 10.0).min(1.0)).clamp(-1.8, 1.8);
        let (_, next, next_kind) = self.road(on);
        let slope = (next - under) / (on - self.z).max(1e-6);
        self.z = on;
        if next_kind == Gap || (next < under - 0.001 && kind == Ramp) {
            self.air = true;
            self.up = self.slope.max(0.0) * self.v;
            self.h = under;
        } else {
            self.h = next;
            self.slope = slope;
        }
        true
    }
    /// Down again: on its wheels, or not.
    fn land(&mut self, ground: f32) -> bool {
        let turns = self.roll / TAU;
        if (turns - turns.round()).abs() * TAU > 0.75 {
            self.crash("Crash!");
            return false;
        }
        let full = turns.abs().round() as i32;
        if full > 0 {
            self.rolls += full;
            self.clock -= full as f32;
            self.fuel = (self.fuel + 0.5 * full as f32).min(1.0);
            self.say(if full == 1 {
                "A roll! 1 s off".into()
            } else {
                format!("{full} rolls! {full} s off")
            });
        }
        self.trembled = self.trembled.max(0.35);
        self.air = false;
        (self.h, self.up, self.roll, self.slope) = (ground, 0.0, 0.0, 0.0);
        true
    }
}

impl Game for RampRush {
    fn bar(&self) -> Option<Bar> {
        let time = self.total + self.clock;
        Some(Bar {
            status: format!("{}/{}  {time:.1} s", self.track + 1, TRACKS.len()),
            note: match self.rolls {
                0 if self.fuel >= 0.25 => "Space boosts".into(),
                1 => "1 roll".into(),
                n => format!("{n} rolls"),
            },
        })
    }
    fn place(&mut self, area: Rect) {
        self.stage = Stage::new(area);
    }
    fn live(&self) -> bool {
        !self.done
    }
    fn tick(&mut self, dt: f32) {
        self.lean.tick(dt);
        if self.done {
            return;
        }
        let dt = dt.min(0.05);
        self.clock += dt;
        self.saying = (self.saying - dt).max(0.0);
        for _ in 0..3 {
            if !self.drive(dt / 3.0) {
                return;
            }
        }
        let here = self.bit(self.z as usize);
        if here.kind == Check && here.first && self.z - 1.0 > self.flag {
            self.flag = self.z.floor();
            self.say("Checkpoint".into());
        }
        if self.z >= self.end() {
            self.total += self.clock;
            self.clock = 0.0;
            if self.track + 1 == TRACKS.len() {
                self.done = true;
                let took = (self.total * 10.0) as i64;
                let best = store::number(BEST);
                if best == 0 || took < best {
                    store::write(BEST, &took.to_string());
                }
            } else {
                self.start(self.track + 1);
            }
        }
    }
    fn restart(&mut self) {
        self.rolls = 0;
        self.total = 0.0;
        self.done = false;
        self.lean.drop_keys();
        self.start(0);
    }
    fn tilt(&mut self, x: f32, y: f32) {
        self.lean.feel(x, y);
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if self.lean.key(key) {
            return true;
        }
        match key {
            Key::Space | Key::Enter if !again => self.spend(),
            Key::Char('C') if !again => self.repaint(),
            _ => return false,
        }
        true
    }
    fn key_up(&mut self, key: Key) {
        self.lean.key_up(key);
    }
    fn tap(&mut self, _x: f32, _y: f32) {
        self.spend();
    }
    fn extras(&self) -> Vec<Extra> {
        vec![("Next car colour", 1)]
    }
    fn act(&mut self, _id: u32) {
        self.repaint();
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.trembled)
    }

    fn draw(&self, c: &mut Canvas) {
        self.stage.on(c, |b| self.scene(b));
        if self.done {
            let title = format!("All three in {:.1} s", self.total);
            let best = store::number(BEST) as f32 / 10.0;
            let note = if best > 0.0 && best < self.total - 0.1 {
                format!("{} rolls, best {best:.1} s. Space again", self.rolls)
            } else {
                format!("{} rolls. Space races again", self.rolls)
            };
            verdict(c, self.stage.area, &title, &note, ACCENT);
        }
    }
}

/// A colour in the evening haze, by how far away it is, 0 to 1.
fn hazed(color: Color, far: f32) -> Color {
    mix(color, 0xFFF7_A877, far.clamp(0.0, 1.0) * 0.9)
}

/// A bit of road as the eye sees it.
struct Seen {
    i: usize,
    bit: Bit,
    x: f32,
    y: f32,
    /// Cells for one unit there.
    unit: f32,
    far: f32,
}

impl RampRush {
    fn scene(&self, b: &mut Brush) {
        let (w, h) = (self.stage.w, self.stage.h);
        let sky = h * 0.383;
        let mid = w / 2.0;
        b.image("ramp_sky.png", Rect::new(0.0, 0.0, w, sky + 0.2));
        let turn = self.bit(self.z as usize).x * 0.08;
        let far = [
            ("ramp_mesa_far.png", 14.0, 3.5, 2.0),
            ("ramp_mesa_near.png", 16.0, 3.2, 4.0),
        ];
        for (name, wide, high, speed) in far {
            let mut x = -(turn * speed).rem_euclid(wide);
            while x < w {
                b.image(name, Rect::new(x, sky - high + 0.15, wide + 0.02, high));
                x += wide;
            }
        }
        b.rect(0.0, sky, w, h - sky, hazed(0xFFD9_A066, 1.0));

        let eye = self.z - BEHIND;
        let (road_x, road_y, _) = self.road(eye);
        let base_x = road_x + self.x * ROAD * 0.75;
        let base_y = road_y.max(self.h - 1.2) + OVER;
        let first = (eye.floor() + 1.0).max(0.0) as usize;
        let seen: Vec<Seen> = (first..self.bits.len().min(first + SEES + 1))
            .filter(|i| *i as f32 - eye > 0.4)
            .map(|i| {
                let bit = self.bits[i];
                let away = i as f32 - eye;
                let unit = LENS / away;
                let deep = if bit.kind == Gap { CANYON } else { 0.0 };
                Seen {
                    i,
                    bit,
                    x: mid + (bit.x - base_x) * unit,
                    y: sky - (bit.y - deep - base_y) * unit,
                    unit,
                    far: (away / SEES as f32).powf(0.8),
                }
            })
            .collect();
        for pair in seen.windows(2).rev() {
            self.strip(b, &pair[1], &pair[0]);
        }

        let (_, ground, under) = self.road(self.z);
        let foot = sky + OVER / BEHIND * LENS + 0.66;
        let lift = (self.h - ground) * 0.9;
        let (cw, ch) = (3.0, 1.64);
        let x = mid + self.x * ROAD * 0.25 * LENS / BEHIND;
        let y = foot - lift;
        if under != Gap {
            let s = (1.0 - lift / 6.0).max(0.35);
            let r = Rect::new(x - cw * 0.55 * s, foot + ch * 0.32, cw * 1.1 * s, 0.55 * s);
            b.image("ramp_shadow.png", r);
        }
        if self.boost > 0.0 {
            let long = 1.2 * (0.8 + (self.clock * 9.0).rem_euclid(1.0) * 0.4);
            b.image(
                "ramp_flame.png",
                Rect::new(x - 0.3, y + ch * 0.2, 0.6, long),
            );
        }
        let turn = if self.air {
            self.roll.to_degrees()
        } else {
            self.lean.now().0 * 6.0
        };
        let r = Rect::new(x - cw / 2.0, y - ch / 2.0, cw, ch);
        b.turned(CARS[self.color], r, turn);
        self.gauge(b, h);
        if self.saying > 0.0 {
            b.banner(&self.said, 2.2);
        }
        b.lean(self.lean.now());
    }
    /// What is left to boost with.
    fn gauge(&self, b: &mut Brush, h: f32) {
        for i in 0..4 {
            let full = self.fuel * 4.0 > i as f32 + 0.5;
            let color = if full { ACCENT } else { 0x5500_0000 };
            b.rect(0.4 + i as f32 * 0.5, h - 0.9, 0.42, 0.5, color);
        }
    }
    /// The ground between two edges of the road.
    fn strip(&self, b: &mut Brush, far: &Seen, near: &Seen) {
        if near.y <= far.y || far.y >= self.stage.h {
            return;
        }
        let w = self.stage.w;
        let kind = near.bit.kind;
        let dark = (near.i / 3).is_multiple_of(2);
        let h = near.y - far.y + 0.03;
        let pick = |a: Color, b: Color| hazed(if dark { a } else { b }, near.far);
        let road = |b: &mut Brush, wide: f32, color: Color| {
            let (f, n) = (far.unit * wide, near.unit * wide);
            let points = [
                (far.x - f, far.y),
                (far.x + f, far.y),
                (near.x + n, near.y + 0.04),
                (near.x - n, near.y + 0.04),
            ];
            b.poly(&points, color);
        };
        if kind == Gap {
            if far.bit.kind == Gap {
                b.rect(0.0, far.y, w, h, pick(0xFF4A_2A2A, 0xFF42_252A));
            } else {
                // The far cliff, under the road to land on.
                b.image("ramp_cliff.png", Rect::new(0.0, far.y, w, h));
            }
        } else {
            b.rect(0.0, far.y, w, h, pick(0xFFD9_A066, 0xFFCC_9258));
            road(b, ROAD * 1.14, pick(0xFFC0_392B, 0xFFE8_E8E8));
            let color = match kind {
                Ramp => pick(0xFFF2_C230, 0xFF2A_2A2A),
                Boost => pick(0xFF3F_D0E6, 0xFF2A_9FB3),
                _ => pick(0xFF4A_4A52, 0xFF53_535C),
            };
            road(b, ROAD, color);
            if kind == Road && dark {
                road(b, ROAD * 0.035, hazed(0xFFF2_F2F2, near.far));
            } else if kind == Boost && dark {
                let (mx, my) = ((far.x + near.x) / 2.0, (far.y + near.y) / 2.0);
                let half = near.unit * ROAD * 0.4;
                let head = [
                    (mx, far.y - h * 0.4),
                    (mx + half, near.y),
                    (mx, my + h * 0.2),
                    (mx - half, near.y),
                ];
                b.poly(&head, fade(WHITE, 0.66));
            }
        }
        if far.bit.kind == Gap && kind != Gap {
            b.rect(0.0, far.y, w, (h * 0.4).max(0.04), 0xFF5A_3426);
        }
        self.beside(b, near);
        if kind == Check && near.bit.first {
            let wide = near.unit * ROAD * 2.4;
            let r = Rect::new(
                near.x - wide / 2.0,
                near.y - wide * 0.62,
                wide,
                wide * 0.625,
            );
            b.image("ramp_arch.png", r);
        }
    }
    /// Every so often a cactus or a boulder.
    fn beside(&self, b: &mut Brush, near: &Seen) {
        if !near.i.is_multiple_of(7) || near.bit.kind == Gap {
            return;
        }
        let side = if near.i.is_multiple_of(14) { 1.0 } else { -1.0 };
        let out = 3.2 + (near.i * 37 % 5) as f32 * 0.6;
        let (x, unit) = (near.x + side * out * near.unit, near.unit);
        let (name, w, h) = if (near.i * 13).is_multiple_of(3) {
            ("ramp_boulder.png", 1.2 * unit, 0.75 * unit)
        } else {
            ("ramp_cactus.png", 0.8 * unit, 1.6 * unit)
        };
        b.image(name, Rect::new(x - w / 2.0, near.y - h * 0.96, w, h));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Keeps to the middle; `rolls` turns it over in the air.
    fn race(rolls: bool) -> RampRush {
        let mut g = RampRush::default();
        g.place(Rect::new(0.0, 0.0, 352.0, 270.0));
        let mut spun = false;
        for _ in 0..60 * 300 {
            if g.done {
                break;
            }
            let lean = if g.air {
                // Around once, when there is height enough for it.
                let high = g.up > 11.0 || g.roll > 0.1;
                spun |= high && rolls;
                if rolls && high && g.roll < TAU - 0.2 {
                    1.0
                } else {
                    0.0
                }
            } else {
                let i = g.z as usize;
                let bend = g.bit(i + 1).x - 2.0 * g.bit(i).x + g.bit(i.saturating_sub(1)).x;
                bend * g.v * 0.9 / 2.4 - g.x * 1.5
            };
            g.lean.set(lean, 0.0);
            g.tick(1.0 / 60.0);
        }
        assert_eq!(spun, rolls);
        g
    }

    #[test]
    fn a_steady_driver_finishes_all_three() {
        let g = race(false);
        assert!(g.done, "track {} at {}", g.track, g.z);
        assert!(g.total > 20.0 && g.total < 120.0, "{}", g.total);
    }

    #[test]
    fn rolls_take_time_off() {
        let g = race(true);
        assert!(g.done && g.rolls > 0, "{} rolls", g.rolls);
    }

    #[test]
    fn landing_on_the_roof_is_a_crash() {
        let mut g = RampRush {
            flag: 20.0,
            ..RampRush::default()
        };
        g.put(60.0);
        g.air = true;
        g.roll = PI;
        g.land(0.0);
        assert_eq!((g.z, g.clock), (20.0, 1.0));
    }
}
