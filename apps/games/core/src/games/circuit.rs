//! Tilt Circuit: three laps of a circuit against two rivals.

use super::tilt::{Brush, Lean, Stage, CARS};
use super::verdict;
use crate::canvas::{Canvas, Rect, GOLD};
use crate::game::{Bar, Extra, Game, Key};
use crate::store;
use std::f32::consts::{FRAC_PI_2, PI, TAU};

const COLOR: &str = "tiltcircuit.car";
const TILE: f32 = 10.0;
const HALF_ROAD: f32 = 2.5;
const KERB: f32 = 0.45;
const CAR: (f32, f32) = (1.6, 2.0);
const LAPS: i32 = 3;
const TOP: f32 = 10.0;
const GAINS: f32 = 6.0;
const BRAKES: f32 = 14.0;
const ON_GRASS: f32 = 3.5;
const STEER: f32 = 3.4;
/// Speed and side of the road.
const RIVALS: [(f32, f32); 2] = [(8.4, 1.4), (8.9, -1.4)];

/// Where a straight goes from and to, and for a bend its centre and which way
/// it turns, clockwise being 1.
type Bit = (f32, f32, f32, f32, Option<(f32, f32, f32)>);

const EASY: [Bit; 10] = [
    (7.408, 3.875, 12.408, 3.875, None),
    (12.408, 3.875, 17.408, 3.875, None),
    (17.408, 3.875, 20.942, 7.408, Some((17.408, 7.408, 1.0))),
    (20.942, 7.408, 20.942, 12.408, None),
    (20.942, 12.408, 17.408, 15.942, Some((17.408, 12.408, 1.0))),
    (17.408, 15.942, 12.408, 15.942, None),
    (12.408, 15.942, 7.408, 15.942, None),
    (7.408, 15.942, 3.875, 12.408, Some((7.408, 12.408, 1.0))),
    (3.875, 12.408, 3.875, 7.408, None),
    (3.875, 7.408, 7.408, 3.875, Some((7.408, 7.408, 1.0))),
];
const TWISTY: [Bit; 22] = [
    (8.658, 12.192, 13.658, 12.192, None),
    (13.658, 12.192, 17.192, 8.658, Some((13.658, 8.658, -1.0))),
    (17.192, 8.658, 20.725, 5.125, Some((20.725, 8.658, 1.0))),
    (20.725, 5.125, 25.725, 5.125, None),
    (25.725, 5.125, 29.258, 8.658, Some((25.725, 8.658, 1.0))),
    (29.258, 8.658, 32.791, 12.192, Some((32.791, 8.658, -1.0))),
    (32.791, 12.192, 37.791, 12.192, None),
    (37.791, 12.192, 41.325, 15.725, Some((37.791, 15.725, 1.0))),
    (41.325, 15.725, 41.325, 20.725, None),
    (41.325, 20.725, 41.325, 25.725, None),
    (41.325, 25.725, 37.791, 29.258, Some((37.791, 25.725, 1.0))),
    (37.791, 29.258, 32.791, 29.258, None),
    (32.791, 29.258, 29.258, 25.725, Some((32.791, 25.725, 1.0))),
    (29.258, 25.725, 25.725, 22.192, Some((25.725, 25.725, -1.0))),
    (25.725, 22.192, 20.725, 22.192, None),
    (20.725, 22.192, 17.192, 25.725, Some((20.725, 25.725, -1.0))),
    (17.192, 25.725, 13.658, 29.258, Some((13.658, 25.725, 1.0))),
    (13.658, 29.258, 8.658, 29.258, None),
    (8.658, 29.258, 5.125, 25.725, Some((8.658, 25.725, 1.0))),
    (5.125, 25.725, 5.125, 20.725, None),
    (5.125, 20.725, 5.125, 15.725, None),
    (5.125, 15.725, 8.658, 12.192, Some((8.658, 15.725, 1.0))),
];

struct Plan {
    name: &'static str,
    bits: &'static [Bit],
    /// Its picture's squares, and what their names begin with.
    tiles: (usize, usize, &'static str),
    /// The straight with the starting line.
    start: usize,
    /// How fast the rivals are here.
    pace: f32,
}

const PLANS: [Plan; 2] = [
    Plan {
        name: "Easy oval",
        bits: &EASY,
        tiles: (3, 2, "easy"),
        start: 0,
        pace: 0.65,
    },
    Plan {
        name: "Twisty",
        bits: &TWISTY,
        tiles: (5, 4, "track"),
        start: 9,
        pace: 1.0,
    },
];

#[derive(Clone, Copy)]
struct Spot {
    x: f32,
    y: f32,
    /// Which way the road goes.
    dx: f32,
    dy: f32,
}

fn long(bit: &Bit) -> f32 {
    match bit.4 {
        Some((cx, cy, _)) => (bit.0 - cx).hypot(bit.1 - cy) * FRAC_PI_2,
        None => (bit.2 - bit.0).hypot(bit.3 - bit.1),
    }
}

/// The place `t`, 0 to 1, along a bit of road.
fn along(bit: &Bit, t: f32) -> Spot {
    if let Some((cx, cy, way)) = bit.4 {
        let r = (bit.0 - cx).hypot(bit.1 - cy);
        let a = (bit.1 - cy).atan2(bit.0 - cx) + way * FRAC_PI_2 * t;
        Spot {
            x: cx + r * a.cos(),
            y: cy + r * a.sin(),
            dx: -a.sin() * way,
            dy: a.cos() * way,
        }
    } else {
        let (w, h, len) = (bit.2 - bit.0, bit.3 - bit.1, long(bit));
        Spot {
            x: bit.0 + w * t,
            y: bit.1 + h * t,
            dx: w / len,
            dy: h / len,
        }
    }
}

struct Rival {
    d: f32,
    v: f32,
    pace: f32,
    side: f32,
}

pub struct Circuit {
    stage: Stage,
    lean: Lean,
    which: usize,
    length: f32,
    x: f32,
    y: f32,
    a: f32,
    v: f32,
    /// How far in all, laps and what is run of this one.
    d: f32,
    last: f32,
    lap: i32,
    /// A lap is four quarters, which only count in turn.
    quarter: i32,
    off: bool,
    rivals: Vec<Rival>,
    clock: f32,
    count: f32,
    lap_at: f32,
    best_lap: Option<f32>,
    wrong: f32,
    done: bool,
    place: usize,
    mine: usize,
    trembled: f32,
}

impl Default for Circuit {
    fn default() -> Self {
        let mut game = Self {
            stage: Stage::default(),
            lean: Lean::default(),
            which: 0,
            length: 1.0,
            x: 0.0,
            y: 0.0,
            a: 0.0,
            v: 0.0,
            d: 0.0,
            last: 0.0,
            lap: 0,
            quarter: 0,
            off: false,
            rivals: Vec::new(),
            clock: 0.0,
            count: 0.0,
            lap_at: 0.0,
            best_lap: None,
            wrong: 0.0,
            done: false,
            place: 1,
            mine: (store::number(COLOR) as usize).min(CARS.len() - 1),
            trembled: 0.0,
        };
        game.restart();
        game
    }
}

impl Circuit {
    fn plan(&self) -> &'static Plan {
        &PLANS[self.which]
    }
    /// The road `d` past the starting line.
    fn road(&self, d: f32) -> Spot {
        let mut d = (d + self.line()).rem_euclid(self.length);
        for bit in self.plan().bits {
            let len = long(bit);
            if d <= len {
                return along(bit, d / len);
            }
            d -= len;
        }
        along(&self.plan().bits[0], 0.0)
    }
    /// Where the line is, two cells into its straight.
    fn line(&self) -> f32 {
        let before = &self.plan().bits[..self.plan().start];
        before.iter().map(long).sum::<f32>() + 2.0
    }
    /// How far a place is from the road's middle, and how far round that is.
    fn nearest(&self, x: f32, y: f32) -> (f32, f32) {
        let mut best = (f32::MAX, 0.0);
        let mut at = 0.0;
        for bit in self.plan().bits {
            let len = long(bit);
            let t = if let Some((cx, cy, way)) = bit.4 {
                let from = (bit.1 - cy).atan2(bit.0 - cx);
                let turn = (y - cy).atan2(x - cx) - from;
                ((turn + PI).rem_euclid(TAU) - PI) / (way * FRAC_PI_2)
            } else {
                let (w, h) = (bit.2 - bit.0, bit.3 - bit.1);
                ((x - bit.0) * w + (y - bit.1) * h) / (len * len)
            };
            let t = t.clamp(0.0, 1.0);
            let near = along(bit, t);
            let away = (x - near.x).hypot(y - near.y);
            if away < best.0 {
                best = (away, at + len * t);
            }
            at += len;
        }
        (best.0, (best.1 - self.line()).rem_euclid(self.length))
    }
    fn ahead(&self) -> usize {
        1 + self.rivals.iter().filter(|r| r.d > self.d).count()
    }
    fn key_of_best(&self) -> String {
        format!("tiltcircuit.best{}", self.which)
    }
    /// The best race here, in tenths of a second; 0 when there is none.
    fn best(&self) -> i64 {
        store::number(&self.key_of_best())
    }
    fn drive_rivals(&mut self, dt: f32) {
        for i in 0..self.rivals.len() {
            let (here, next) = (
                self.road(self.rivals[i].d),
                self.road(self.rivals[i].d + 3.0),
            );
            let bend = 1.0 - (here.dx * next.dx + here.dy * next.dy);
            let r = &mut self.rivals[i];
            let want = r.pace * (1.0 - 0.35 * (bend * 2.0).min(1.0));
            r.v += (want - r.v).clamp(-BRAKES * dt, GAINS * 0.8 * dt);
            r.d += r.v * dt;
        }
    }
    fn rival_at(&self, r: &Rival) -> Spot {
        let s = self.road(r.d);
        Spot {
            x: s.x - s.dy * r.side,
            y: s.y + s.dx * r.side,
            ..s
        }
    }
    /// Touching a rival pushes you to the side and slows you.
    fn bump(&mut self) {
        for i in 0..self.rivals.len() {
            let s = self.rival_at(&self.rivals[i]);
            let (gx, gy) = (self.x - s.x, self.y - s.y);
            let ahead = gx * s.dx + gy * s.dy;
            let across = gy * s.dx - gx * s.dy;
            if ahead.abs() < CAR.1 * 0.85 && across.abs() < CAR.0 * 0.8 {
                let push = if across < 0.0 { -1.0 } else { 1.0 } * (CAR.0 * 0.8 - across.abs());
                self.x -= s.dy * push;
                self.y += s.dx * push;
                self.v *= 0.8;
                self.trembled = 0.5;
            }
        }
    }
    fn count_lap(&mut self, round: f32) {
        let quarter = (round / (self.length / 4.0)) as i32;
        if quarter == (self.quarter + 1) % 4 {
            self.quarter = quarter;
            if quarter == 0 {
                self.lap += 1;
                if self.lap >= 1 {
                    let took = self.clock - self.lap_at;
                    self.best_lap = Some(self.best_lap.map_or(took, |b| b.min(took)));
                }
                self.lap_at = self.clock;
            }
        }
        if quarter == self.quarter {
            self.d = self.lap as f32 * self.length + round;
        }
        if self.lap >= LAPS {
            self.place = self.ahead();
            self.done = true;
            let took = (self.clock * 10.0) as i64;
            let best = self.best();
            if best == 0 || took < best {
                store::write(&self.key_of_best(), &took.to_string());
            }
        }
    }
    fn repaint(&mut self) {
        self.mine = (self.mine + 1) % CARS.len();
        store::write(COLOR, &self.mine.to_string());
    }
}

const PLACES: [&str; 3] = ["1st", "2nd", "3rd"];

impl Game for Circuit {
    fn bar(&self) -> Option<Bar> {
        let lap = (self.lap + 1).clamp(1, LAPS);
        let place = PLACES[self.ahead().min(3) - 1];
        Some(Bar {
            status: format!("Lap {lap}/{LAPS}  {place}"),
            note: if self.wrong > 0.7 {
                "wrong way".into()
            } else if self.off {
                "off the track".into()
            } else {
                format!("{:.1} s", self.clock)
            },
        })
    }
    fn place(&mut self, area: Rect) {
        self.stage = Stage::new(area);
    }
    fn option(&mut self, value: usize) {
        self.which = value.min(PLANS.len() - 1);
        self.restart();
    }
    fn live(&self) -> bool {
        !self.done
    }
    fn tick(&mut self, dt: f32) {
        self.lean.tick(dt);
        if self.done {
            return;
        }
        let dt = dt.min(0.1);
        if self.count > 0.0 {
            self.count -= dt;
            return;
        }
        self.clock += dt;
        let (lean, back) = self.lean.now();
        self.a += lean * STEER * dt * (self.v / 3.0).min(1.0);
        let top = if self.off { ON_GRASS } else { TOP };
        self.v = if back > 0.55 {
            (self.v - BRAKES * dt).max(0.0)
        } else if self.v > top {
            (self.v - BRAKES * 0.6 * dt).max(top)
        } else {
            (self.v + GAINS * dt).min(top)
        };
        self.x += self.a.cos() * self.v * dt;
        self.y += self.a.sin() * self.v * dt;
        self.drive_rivals(dt);
        self.bump();
        let (away, round) = self.nearest(self.x, self.y);
        self.off = away > HALF_ROAD + KERB;
        let mut step = round - self.last;
        if step > self.length / 2.0 {
            step -= self.length;
        } else if step < -self.length / 2.0 {
            step += self.length;
        }
        self.last = round;
        self.wrong = if step < -0.001 && self.v > 1.0 {
            self.wrong + dt
        } else {
            (self.wrong - dt).max(0.0)
        };
        self.count_lap(round);
    }
    fn restart(&mut self) {
        self.length = self.plan().bits.iter().map(long).sum();
        let s = self.road(-2.2);
        (self.x, self.y, self.a, self.v) = (s.x, s.y, s.dy.atan2(s.dx), 0.0);
        self.d = -2.2;
        self.last = self.length - 2.2;
        self.lap = -1;
        self.quarter = 3;
        self.off = false;
        let pace = self.plan().pace;
        self.rivals = RIVALS
            .iter()
            .enumerate()
            .map(|(i, (speed, side))| Rival {
                d: -0.2 - i as f32 * 4.2,
                v: 0.0,
                pace: speed * pace,
                side: *side,
            })
            .collect();
        self.clock = 0.0;
        self.count = 3.0;
        self.lap_at = 0.0;
        self.best_lap = None;
        self.wrong = 0.0;
        self.done = false;
        self.lean.drop_keys();
    }
    fn tilt(&mut self, x: f32, y: f32) {
        self.lean.feel(x, y);
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if self.lean.key(key) {
            return true;
        }
        match key {
            Key::Space | Key::Enter if !again => {
                if self.done {
                    self.restart();
                }
            }
            Key::Char('C') if !again => self.repaint(),
            _ => return false,
        }
        true
    }
    fn key_up(&mut self, key: Key) {
        self.lean.key_up(key);
    }
    fn tap(&mut self, _x: f32, _y: f32) {
        if self.done {
            self.restart();
        }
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
            let title = format!("{} in {:.1} s", PLACES[self.place.min(3) - 1], self.clock);
            let lap = self.best_lap.unwrap_or(self.clock);
            let note = format!("Best lap {lap:.1} s. Space races again");
            verdict(c, self.stage.area, &title, &note, GOLD);
        }
    }
}

impl Circuit {
    fn scene(&self, b: &mut Brush) {
        let (w, h) = (self.stage.w, self.stage.h);
        // The view looks a little ahead.
        let ox = self.x + self.a.cos() * 1.5 - w / 2.0;
        let oy = self.y + self.a.sin() * 1.5 - h / 2.0;
        b.rect(0.0, 0.0, w, h, 0xFF2F_5B3A);
        let (cols, rows, name) = self.plan().tiles;
        for row in 0..rows {
            for col in 0..cols {
                let (x, y) = (col as f32 * TILE - ox, row as f32 * TILE - oy);
                if x < w && x + TILE > 0.0 && y < h && y + TILE > 0.0 {
                    let name = format!("circuit_{name}_{row}_{col}.png");
                    b.image(&name, Rect::new(x, y, TILE + 0.03, TILE + 0.03));
                }
            }
        }
        // The line, chequered.
        let s = self.road(0.0);
        for i in 0..10 {
            for j in 0..2 {
                let color = if (i + j) % 2 == 0 {
                    0xFFF2_F2F2
                } else {
                    0xFF1E_1E1E
                };
                let across = i as f32 * 0.5 - HALF_ROAD + 0.25;
                let on = j as f32 * 0.5 - 0.25;
                let x = s.x - s.dy * across + s.dx * on - ox;
                let y = s.y + s.dx * across + s.dy * on - oy;
                b.rect(x - 0.25, y - 0.25, 0.5, 0.5, color);
            }
        }
        let car = |b: &mut Brush, x: f32, y: f32, a: f32, color: usize| {
            let r = Rect::new(x - ox - CAR.0 / 2.0, y - oy - CAR.1 / 2.0, CAR.0, CAR.1);
            b.turned(CARS[color % CARS.len()], r, a.to_degrees() + 90.0);
        };
        for (i, r) in self.rivals.iter().enumerate() {
            let s = self.rival_at(r);
            car(b, s.x, s.y, s.dy.atan2(s.dx), self.mine + i + 1);
        }
        car(b, self.x, self.y, self.a, self.mine);
        self.map(b);
        if self.count > 0.0 {
            let count = format!("{}", self.count.ceil() as i32);
            b.text(&count, w / 2.0, h * 0.3, 3.0, 0xFFFF_E066);
            b.banner(self.plan().name, h - 1.4);
        } else if self.clock < 0.8 {
            b.text("Go!", w / 2.0, h * 0.3, 3.0, 0xFF7C_D992);
        }
        b.lean(self.lean.now());
    }
    /// The circuit small in the corner, with everybody on it.
    fn map(&self, b: &mut Brush) {
        let (cols, rows, _) = self.plan().tiles;
        let k = 2.6 / (cols.max(rows) as f32 * TILE);
        let at = |x: f32, y: f32| (0.35 + x * k, 0.35 + y * k);
        let (w, h) = (cols as f32 * TILE * k, rows as f32 * TILE * k);
        b.rect(0.35, 0.35, w, h, 0x5500_0000);
        let mut last = self.road(0.0);
        for i in 1..=40 {
            let next = self.road(self.length * i as f32 / 40.0);
            b.line(at(last.x, last.y), at(next.x, next.y), 0.12, 0xAAFF_FFFF);
            last = next;
        }
        for r in &self.rivals {
            let s = self.road(r.d);
            let (x, y) = at(s.x, s.y);
            b.circle(x, y, 0.13, 0xFFFF_7A6B);
        }
        let (x, y) = at(self.x, self.y);
        b.circle(x, y, 0.17, GOLD);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Follows the road, as a steady hand would.
    fn race(which: usize) -> Circuit {
        let mut g = Circuit::default();
        g.place(Rect::new(0.0, 0.0, 352.0, 270.0));
        g.option(which);
        for _ in 0..60 * 300 {
            if g.done {
                break;
            }
            let (_, round) = g.nearest(g.x, g.y);
            let to = g.road(round + 3.0);
            let want = (to.y - g.y).atan2(to.x - g.x);
            let turn = (want - g.a + PI).rem_euclid(TAU) - PI;
            g.tilt((turn * 0.9).clamp(-0.35, 0.35), 0.0);
            g.tick(1.0 / 60.0);
        }
        g
    }

    #[test]
    fn both_circuits_can_be_raced_and_won() {
        for which in 0..2 {
            let g = race(which);
            assert!(g.done, "circuit {which} at {}", g.d);
            assert_eq!(g.lap, LAPS);
            assert!(g.best_lap.is_some_and(|l| l > 5.0 && l < g.clock));
            assert_eq!(g.place, 1, "a steady hand wins circuit {which}");
        }
    }

    #[test]
    fn the_road_joins_up() {
        for plan in &PLANS {
            for (i, bit) in plan.bits.iter().enumerate() {
                let next = &plan.bits[(i + 1) % plan.bits.len()];
                assert!((bit.2 - next.0).hypot(bit.3 - next.1) < 0.01);
                let end = along(bit, 1.0);
                assert!((end.x - bit.2).hypot(end.y - bit.3) < 0.01);
            }
        }
    }

    #[test]
    fn a_lap_needs_the_whole_circuit() {
        let mut g = Circuit::default();
        g.count_lap(1.0);
        assert_eq!(g.lap, 0);
        // Back over the line and forward again is no lap.
        g.count_lap(g.length - 1.0);
        g.count_lap(1.0);
        assert_eq!(g.lap, 0);
    }
}
