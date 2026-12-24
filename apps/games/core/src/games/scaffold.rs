//! Scaffold: Pip climbs a building site to Juno, and Clunk throws things down.

use super::scaffold_levels::{Floor, Kind, Level, Spot, GROUND, HEIGHT, LEVELS, WIDTH};
use super::tilt::Lean;
use super::{scaffold_art, verdict};
use crate::canvas::{Canvas, Rect, GOLD};
use crate::game::{Bar, Game, Key};
use crate::store;

pub const HEARTS: u32 = 3;
const MOST_HATS: u32 = 3;
const BOLTS_A_HAT: u32 = 8;
const RUN: f32 = 120.0;
const CLIMB: f32 = 80.0;
const JUMP: f32 = 270.0;
const GRAVITY: f32 = 590.0;
/// Half of Pip's width, and how tall.
const HALF: f32 = 8.0;
const TALL: f32 = 38.0;
/// A difference in height that is walked over.
const STEP: f32 = 4.0;
const REACH: f32 = 22.0;
const SAFE: f32 = 1.5;
const WARNING: f32 = 0.6;
const FIRST_THROW: f32 = 1.5;
/// The hop scores for what passes under it.
const HOP: i32 = 100;

/// The wrecking ball: where it hangs from, its cable, swing and size.
pub const BALL_FROM: Spot = (572.0, 78.0);
pub const BALL_SIZE: f32 = 16.0;
pub const BALL_TAKES: f32 = 2.4;

pub fn ball_at(time: f32) -> Spot {
    let a = 28f32.to_radians() * (std::f32::consts::TAU * time / BALL_TAKES).sin();
    (BALL_FROM.0 + 150.0 * a.sin(), BALL_FROM.1 + 150.0 * a.cos())
}

/// Something in flight or rolling. A brick hangs for `warn` over its mark.
pub struct Thing {
    pub kind: Kind,
    pub x: f32,
    pub y: f32,
    pub dir: f32,
    pub angle: f32,
    pub warn: f32,
    pub lands: f32,
    thrown: f32,
    vy: f32,
    flying: bool,
    landed: bool,
    hopped: bool,
}

pub struct Hoist {
    pub y: f32,
    to: usize,
    up: bool,
    wait: f32,
}

/// What is held down: across, up and down, and a jump just asked for.
#[derive(Clone, Copy, Default)]
struct Input {
    x: f32,
    y: f32,
    jump: bool,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum State {
    Playing,
    Cleared,
    Dead,
}

/// What goes from one level to the next.
#[derive(Clone, Copy)]
struct Run {
    hearts: u32,
    hats: u32,
    bolts: u32,
    score: i32,
}

const FRESH: Run = Run {
    hearts: HEARTS,
    hats: 0,
    bolts: 0,
    score: 0,
};

pub struct Scaffold {
    pub level: usize,
    pub x: f32,
    pub y: f32,
    pub facing: f32,
    pub moving: bool,
    pub on_ground: bool,
    pub ladder: Option<(f32, f32, f32)>,
    pub hearts: u32,
    pub hats: u32,
    pub time: f32,
    pub safe: f32,
    pub state: State,
    pub things: Vec<Thing>,
    pub hoists: Vec<Hoist>,
    pub bolts_got: Vec<bool>,
    pub hats_got: Vec<bool>,
    /// Since Clunk threw.
    pub thrown: f32,
    area: Rect,
    keys: Lean,
    finger: Option<(f32, f32)>,
    jump: bool,
    vx: f32,
    vy: f32,
    on_hoist: Option<usize>,
    next_throw: f32,
    throws: usize,
    hops: u32,
    bolts: u32,
    score: i32,
    earned: i32,
    begun: Run,
    trembled: f32,
}

impl Default for Scaffold {
    fn default() -> Self {
        let mut game = Self {
            level: 0,
            x: 0.0,
            y: 0.0,
            facing: 1.0,
            moving: false,
            on_ground: true,
            ladder: None,
            hearts: HEARTS,
            hats: 0,
            time: 0.0,
            safe: 0.0,
            state: State::Playing,
            things: Vec::new(),
            hoists: Vec::new(),
            bolts_got: Vec::new(),
            hats_got: Vec::new(),
            thrown: 9.0,
            area: Rect::default(),
            keys: Lean::default(),
            finger: None,
            jump: false,
            vx: 0.0,
            vy: 0.0,
            on_hoist: None,
            next_throw: 0.0,
            throws: 0,
            hops: 0,
            bolts: 0,
            score: 0,
            earned: 0,
            begun: FRESH,
            trembled: 0.0,
        };
        game.start(0, FRESH);
        game
    }
}

impl Scaffold {
    pub fn plan(&self) -> &'static Level {
        &LEVELS[self.level]
    }
    pub fn bonus(&self) -> i32 {
        (self.plan().bonus - (self.time * 10.0) as i32).max(0) / 10 * 10
    }
    fn start(&mut self, level: usize, run: Run) {
        self.level = level;
        let plan = self.plan();
        (self.x, self.y) = plan.start;
        self.facing = 1.0;
        self.moving = false;
        self.on_ground = true;
        self.ladder = None;
        self.begun = run;
        self.hearts = run.hearts;
        self.hats = run.hats;
        self.bolts = run.bolts;
        self.score = run.score;
        self.time = 0.0;
        self.safe = 0.0;
        self.state = State::Playing;
        self.things.clear();
        self.hoists = plan
            .lifts
            .iter()
            .map(|l| Hoist {
                y: l.stops[0],
                to: 1,
                up: true,
                wait: 0.0,
            })
            .collect();
        self.bolts_got = vec![false; plan.bolts.len()];
        self.hats_got = vec![false; plan.hats.len()];
        self.thrown = 9.0;
        (self.vx, self.vy) = (0.0, 0.0);
        self.on_hoist = None;
        self.next_throw = FIRST_THROW;
        self.throws = 0;
        self.hops = 0;
        self.earned = 0;
        self.jump = false;
        self.finger = None;
        self.keys.drop_keys();
    }

    fn step(&mut self, dt: f32, input: Input) {
        self.time += dt;
        self.safe = (self.safe - dt).max(0.0);
        self.thrown += dt;
        self.move_hoists(dt);
        self.move_pip(dt, input);
        self.throw(dt);
        self.move_things(dt);
        self.collect();
        self.hurt();
        self.arrive();
    }

    // Pip.

    fn move_pip(&mut self, dt: f32, input: Input) {
        self.moving = if self.ladder.is_some() {
            input.y != 0.0
        } else {
            self.on_ground && input.x != 0.0
        };
        if let Some((_, top, bottom)) = self.ladder {
            if input.jump && input.x != 0.0 {
                self.ladder = None;
                self.facing = input.x;
                return self.leap(input.x);
            }
            self.y = (self.y + input.y * CLIMB * dt).clamp(top, bottom);
            if self.y <= top || self.y >= bottom {
                self.ladder = None;
                self.stand();
            }
        } else if self.on_ground {
            self.walk(dt, input);
        } else {
            self.fly(dt);
        }
    }
    fn stand(&mut self) {
        self.on_ground = true;
        (self.vx, self.vy) = (0.0, 0.0);
        self.on_hoist = self.hoist_at(self.x, self.y);
    }
    fn leap(&mut self, dir: f32) {
        self.on_ground = false;
        (self.vx, self.vy) = (dir * RUN, -JUMP);
        self.on_hoist = None;
        self.hops = 0;
    }
    fn walk(&mut self, dt: f32, input: Input) {
        self.on_hoist = self.hoist_at(self.x, self.y);
        if let Some(i) = self.on_hoist {
            self.y = self.hoists[i].y;
        }
        if input.x != 0.0 {
            self.facing = input.x;
        }
        if input.jump {
            return self.leap(input.x);
        }
        if input.y != 0.0 {
            if let Some(ladder) = self.find_ladder(input.y < 0.0) {
                self.ladder = Some(ladder);
                self.x = ladder.0;
                self.on_ground = false;
                self.on_hoist = None;
                (self.vx, self.vy) = (0.0, 0.0);
                // Going down begins just under the deck.
                self.y = self.y.max(ladder.1 + 1.0);
                return;
            }
        }
        if input.x != 0.0 {
            let to = self.x + input.x * RUN * dt;
            self.x = self.stopped(to, input.x).clamp(HALF, WIDTH - HALF);
        }
        self.on_hoist = self.hoist_at(self.x, self.y);
        if let Some(i) = self.on_hoist {
            self.y = self.hoists[i].y;
        } else if let Some(y) = self.floor_at(self.x, self.y) {
            self.y = y;
        } else {
            self.on_ground = false;
            (self.vx, self.vy) = (0.0, 0.0);
            self.hops = 0;
        }
    }
    fn find_ladder(&self, up: bool) -> Option<(f32, f32, f32)> {
        self.plan()
            .ladders
            .iter()
            .copied()
            .find(|(x, top, bottom)| {
                (self.x - x).abs() <= 12.0
                    && if up {
                        self.y > *top && (self.y - bottom).abs() <= STEP
                    } else {
                        (self.y - top).abs() <= STEP
                    }
            })
    }
    /// How far a walk gets before the side of a stair.
    fn stopped(&self, to: f32, dir: f32) -> f32 {
        let mut x = to;
        for s in self.plan().floors {
            if !self.beside(s, STEP) {
                continue;
            }
            if dir > 0.0 && self.x + HALF <= s.from + 0.01 && x + HALF > s.from {
                x = s.from - HALF;
            }
            if dir < 0.0 && self.x - HALF >= s.to - 0.01 && x - HALF < s.to {
                x = s.to + HALF;
            }
        }
        x
    }
    /// Whether a stair stands level with Pip.
    fn beside(&self, stair: &Floor, step: f32) -> bool {
        stair.stair && self.y > stair.y + step && self.y - TALL < self.plan().under(stair)
    }
    fn fly(&mut self, dt: f32) {
        let (old_x, old_y) = (self.x, self.y);
        self.vy += GRAVITY * dt;
        self.y += self.vy * dt;
        self.x += self.vx * dt;
        // A stair holds Pip back until the jump clears it, and then he
        // comes down on it, not past it.
        for s in self.plan().floors {
            if !self.beside(s, 2.0) {
                continue;
            }
            if old_x + HALF <= s.from + 0.5 && self.x + HALF > s.from {
                self.x = s.from - HALF;
                self.vx = RUN * 0.4;
            } else if old_x - HALF >= s.to - 0.5 && self.x - HALF < s.to {
                self.x = s.to + HALF;
                self.vx = -RUN * 0.4;
            }
        }
        self.x = self.x.clamp(HALF, WIDTH - HALF);
        if self.vy <= 0.0 {
            return;
        }
        let floor = self.landing(self.x, old_y, self.y).map(|f| f.y);
        let hoist = (0..self.hoists.len()).find(|i| {
            let y = self.hoists[*i].y;
            self.over_hoist(*i, self.x) && y >= old_y - 0.01 && y <= self.y + 0.01
        });
        let on_hoist = hoist.filter(|i| floor.is_none_or(|y| self.hoists[*i].y <= y));
        let Some(y) = on_hoist.map(|i| self.hoists[i].y).or(floor) else {
            return;
        };
        self.y = y;
        self.on_hoist = on_hoist;
        self.on_ground = true;
        (self.vx, self.vy) = (0.0, 0.0);
        if self.hops >= 2 {
            self.score += HOP;
        }
        self.hops = 0;
    }
    fn over_hoist(&self, i: usize, x: f32) -> bool {
        let l = &self.plan().lifts[i];
        (l.from..=l.to).contains(&x)
    }
    /// The hoist underfoot. Where a deck stays as the hoist sinks, so does Pip.
    fn hoist_at(&self, x: f32, y: f32) -> Option<usize> {
        let deck = self.floor_at(x, y).unwrap_or(f32::MAX);
        (0..self.hoists.len()).find(|i| {
            let at = self.hoists[*i].y;
            self.over_hoist(*i, x) && (at - y).abs() <= STEP && at <= deck + 0.01
        })
    }
    fn floor_at(&self, x: f32, y: f32) -> Option<f32> {
        let near = |f: &&Floor| (f.from..=f.to).contains(&x) && (f.y - y).abs() <= STEP;
        let near = self.plan().floors.iter().filter(near);
        near.map(|f| f.y).min_by(f32::total_cmp)
    }
    /// The first floor a fall from one height to another meets.
    fn landing(&self, x: f32, from: f32, to: f32) -> Option<&'static Floor> {
        let floors = self
            .plan()
            .floors
            .iter()
            .filter(|f| (f.from..=f.to).contains(&x) && f.y >= from - 0.01 && f.y <= to + 0.01);
        floors.min_by(|a, b| a.y.total_cmp(&b.y))
    }

    // The site.

    fn move_hoists(&mut self, dt: f32) {
        let lifts = self.plan().lifts;
        for (hoist, lift) in self.hoists.iter_mut().zip(lifts) {
            if hoist.wait > 0.0 {
                hoist.wait -= dt;
                continue;
            }
            let to = lift.stops[hoist.to];
            let by = lift.speed * dt;
            if (to - hoist.y).abs() > by {
                hoist.y += by * (to - hoist.y).signum();
                continue;
            }
            hoist.y = to;
            hoist.wait = lift.wait;
            if hoist.up && hoist.to + 1 == lift.stops.len() {
                hoist.up = false;
            } else if !hoist.up && hoist.to == 0 {
                hoist.up = true;
            }
            hoist.to = if hoist.up { hoist.to + 1 } else { hoist.to - 1 };
        }
    }
    fn throw(&mut self, dt: f32) {
        self.next_throw -= dt;
        if self.next_throw > 0.0 {
            return;
        }
        let plan = self.plan();
        self.next_throw += plan.every;
        let (kind, x, y, dir) = plan.throws[self.throws % plan.throws.len()];
        self.throws += 1;
        self.thrown = 0.0;
        let brick = kind == Kind::Brick;
        let lands = self.landing(x, y, HEIGHT).map_or(GROUND, |f| f.y);
        self.things.push(Thing {
            kind,
            x,
            y,
            dir: if dir == 0.0 { 1.0 } else { dir },
            angle: 0.0,
            warn: if brick { WARNING } else { 0.0 },
            lands,
            thrown: dir,
            vy: 0.0,
            flying: true,
            landed: false,
            hopped: false,
        });
    }
    fn move_things(&mut self, dt: f32) {
        let mut things = std::mem::take(&mut self.things);
        things.retain_mut(|t| {
            if t.kind == Kind::Brick {
                if t.warn > 0.0 {
                    t.warn -= dt;
                    return true;
                }
                t.vy += GRAVITY * dt;
                t.y += t.vy * dt;
                return t.y < t.lands;
            }
            if t.flying {
                self.fall(t, dt);
            } else {
                self.roll(t, dt);
            }
            self.hopped(t);
            t.x > -30.0 && t.x < WIDTH + 30.0 && t.y < HEIGHT + 30.0
        });
        self.things = things;
    }
    fn fall(&self, t: &mut Thing, dt: f32) {
        let old = t.y;
        t.vy += GRAVITY * dt;
        t.y += t.vy * dt;
        let Some(floor) = self.landing(t.x, old, t.y) else {
            return;
        };
        t.y = floor.y;
        t.vy = 0.0;
        t.flying = false;
        if !t.landed && t.thrown != 0.0 {
            t.dir = t.thrown;
        } else if floor.flow != 0.0 {
            t.dir = floor.flow;
        }
        t.landed = true;
    }
    fn roll(&self, t: &mut Thing, dt: f32) {
        let by = t.dir * self.plan().speed * dt;
        t.x += by;
        t.angle += by / (t.kind.size().1 / 2.0);
        let held = |f: &Floor| (f.from..=f.to).contains(&t.x) && (f.y - t.y).abs() < 1.0;
        if !self.plan().floors.iter().any(held) {
            t.flying = true;
            t.vy = 0.0;
        }
    }
    /// A hundred for each thing passed over in a hop.
    fn hopped(&mut self, t: &mut Thing) {
        if t.hopped || self.on_ground || self.ladder.is_some() {
            return;
        }
        let top = t.y - t.kind.size().1;
        if (t.x - self.x).abs() < 10.0 && self.y <= top + 6.0 && self.y >= top - 70.0 {
            t.hopped = true;
            self.hops += 1;
            self.score += HOP;
        }
    }

    fn collect(&mut self) {
        let plan = self.plan();
        for (i, (x, y)) in plan.bolts.iter().enumerate() {
            let near = (x - self.x).abs() < REACH
                && (y - (self.y - TALL / 2.0)).abs() < REACH + TALL / 2.0 - 6.0;
            if near && !self.bolts_got[i] {
                self.bolts_got[i] = true;
                self.bolts += 1;
                self.score += 50;
                if self.bolts.is_multiple_of(BOLTS_A_HAT) {
                    self.hats = (self.hats + 1).min(MOST_HATS);
                }
            }
        }
        for (i, (x, y)) in plan.hats.iter().enumerate() {
            let near = (x - self.x).abs() < REACH && (y - self.y).abs() < REACH;
            if near && !self.hats_got[i] {
                self.hats_got[i] = true;
                self.hats = (self.hats + 1).min(MOST_HATS);
            }
        }
    }
    fn hurt(&mut self) {
        // Things pass in front of whoever is on a ladder.
        if self.safe > 0.0 || self.ladder.is_some() {
            return;
        }
        let hits = |t: &Thing| {
            let (w, h) = t.kind.size();
            t.warn <= 0.0
                && (t.x - self.x).abs() < w / 2.0 + HALF - 2.0
                && t.y > self.y - TALL + 2.0
                && t.y - h < self.y - 2.0
        };
        let swung = self.plan().ball && {
            let (x, y) = ball_at(self.time);
            let dx = x - x.clamp(self.x - HALF, self.x + HALF);
            let dy = y - y.clamp(self.y - TALL, self.y);
            dx.hypot(dy) < BALL_SIZE - 2.0
        };
        if !swung && !self.things.iter().any(hits) {
            return;
        }
        self.safe = SAFE;
        self.trembled = 0.8;
        if self.hats > 0 {
            self.hats -= 1;
            return;
        }
        self.hearts -= 1;
        if self.hearts == 0 {
            self.state = State::Dead;
            self.record();
        }
    }
    fn arrive(&mut self) {
        let (x, y) = self.plan().juno;
        let there = self.on_ground && (self.x - x).abs() < 26.0 && (self.y - y).abs() < STEP;
        if self.state != State::Playing || !there {
            return;
        }
        self.earned = self.bonus();
        if self.last() {
            self.earned += 2000 + self.hearts as i32 * 500;
        }
        self.score += self.earned;
        self.state = State::Cleared;
        self.record();
    }
    fn last(&self) -> bool {
        self.level + 1 == LEVELS.len()
    }
    fn record(&self) -> i64 {
        store::best("scaffold.best", i64::from(self.score))
    }

    fn input(&mut self) -> Input {
        let (mut x, mut y) = self.keys.now();
        if let Some((dx, dy)) = self.finger {
            if dx.hypot(dy) > 14.0 {
                if dx.abs() > dy.abs() {
                    x = dx.signum();
                } else {
                    y = dy.signum();
                }
            }
        }
        Input {
            x,
            y,
            jump: std::mem::take(&mut self.jump),
        }
    }
    fn enter(&mut self) {
        match self.state {
            State::Playing => self.jump = true,
            State::Dead => {
                let run = Run {
                    hearts: HEARTS,
                    ..self.begun
                };
                self.start(self.level, run);
            }
            State::Cleared if self.last() => self.start(0, FRESH),
            State::Cleared => {
                let run = Run {
                    hearts: self.hearts,
                    hats: self.hats,
                    bolts: self.bolts,
                    score: self.score,
                };
                self.start(self.level + 1, run);
            }
        }
    }
}

/// K, T and V go right, up and down, spread for two thumbs.
fn turned(key: Key) -> Key {
    match key {
        Key::Char('K') => Key::Char('D'),
        Key::Char('T') => Key::Char('W'),
        Key::Char('V') => Key::Char('S'),
        key => key,
    }
}

impl Game for Scaffold {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: format!("{:06}", self.score),
            note: format!("bonus {}", self.bonus()),
        })
    }
    fn place(&mut self, area: Rect) {
        self.area = area;
    }
    fn option(&mut self, value: usize) {
        self.start(value.min(LEVELS.len() - 1), FRESH);
    }
    fn live(&self) -> bool {
        self.state == State::Playing
    }
    fn tick(&mut self, dt: f32) {
        self.keys.tick(dt);
        let mut input = self.input();
        let mut left = dt.min(0.05);
        while left > 0.0 && self.state == State::Playing {
            let h = left.min(1.0 / 120.0);
            self.step(h, input);
            input.jump = false;
            left -= h;
        }
    }
    fn restart(&mut self) {
        let run = Run {
            hearts: HEARTS,
            ..self.begun
        };
        self.start(self.level, run);
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if self.state == State::Playing && self.keys.key(turned(key)) {
            return true;
        }
        if again || !key.go() {
            return false;
        }
        self.enter();
        true
    }
    fn key_up(&mut self, key: Key) {
        self.keys.key_up(turned(key));
    }
    fn press(&mut self, _x: f32, _y: f32) {
        self.finger = None;
    }
    /// A finger drags Pip along, and a tap jumps to its side.
    fn drag(&mut self, _x: f32, _y: f32, dx: f32, dy: f32) {
        let (x, y) = self.finger.unwrap_or_default();
        self.finger = Some(((x + dx).clamp(-30.0, 30.0), (y + dy).clamp(-30.0, 30.0)));
    }
    fn swipe(&mut self, _dx: f32, _dy: f32) {
        self.finger = None;
    }
    fn tap(&mut self, x: f32, _y: f32) {
        if self.state == State::Playing {
            let (left, scale) = scaffold_art::fit(self.area);
            let to = (x - left) / scale - self.x;
            if to.abs() > 40.0 {
                let key = if to > 0.0 { Key::Right } else { Key::Left };
                self.keys.key(key);
                self.keys.key_up(key);
            }
        }
        self.enter();
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.trembled)
    }

    fn draw(&self, c: &mut Canvas) {
        scaffold_art::draw(c, self.area, self);
        let best = store::number("scaffold.best").max(i64::from(self.score));
        match self.state {
            State::Playing => {}
            State::Dead => {
                let note = format!("{} points, best {best}. Enter tries again", self.score);
                verdict(c, self.area, "Out of hearts", &note, GOLD);
            }
            State::Cleared if self.last() => {
                let note = format!("{} points, best {best}. Enter starts over", self.score);
                verdict(c, self.area, "Juno is safe!", &note, GOLD);
            }
            State::Cleared => {
                let note = format!("Bonus {}. Enter goes on", self.earned);
                let title = format!("{} cleared", self.plan().name);
                verdict(c, self.area, &title, &note, GOLD);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A way through a level, step by step.
    #[derive(Clone, Copy, Debug)]
    enum Do {
        Walk(f32),
        Up,
        /// Leap from here towards a side.
        Leap(f32),
        /// Wait for the hoist to be at this height, and get on.
        Board(f32, f32),
        /// Stay on until this height, then walk off to here.
        Ride(f32, f32),
    }
    use Do::{Board, Leap, Ride, Up, Walk};

    fn climb(level: usize, way: &[Do]) -> Scaffold {
        let mut g = Scaffold::default();
        g.start(level, FRESH);
        let dt = 1.0 / 60.0;
        for what in way {
            eprintln!("{what:?} {} {}", g.x, g.y);
            let mut leapt = false;
            for frame in 0.. {
                assert!(frame < 60 * 30, "{what:?} at {} {}", g.x, g.y);
                // Only the way is tested here, not how to dodge.
                g.hearts = HEARTS;
                let mut input = Input::default();
                let toward = |x: f32| {
                    if (x - g.x).abs() < 2.5 {
                        0.0
                    } else {
                        (x - g.x).signum()
                    }
                };
                match *what {
                    Walk(x) => {
                        input.x = toward(x);
                        if input.x == 0.0 && g.on_ground {
                            break;
                        }
                    }
                    Up => {
                        if frame > 0 && g.on_ground {
                            break;
                        }
                        input.y = -1.0;
                    }
                    Leap(dir) => {
                        if leapt && g.on_ground {
                            break;
                        }
                        input.x = dir;
                        input.jump = !leapt;
                        leapt = true;
                    }
                    Board(y, x) => {
                        if g.on_hoist.is_some() {
                            break;
                        }
                        if g.hoists
                            .iter()
                            .any(|h| (h.y - y).abs() < 1.0 && h.wait > 0.5)
                        {
                            input.x = (x - g.x).signum();
                        }
                    }
                    Ride(y, x) => {
                        if g.on_hoist.is_none() && g.on_ground {
                            break;
                        }
                        if (g.y - y).abs() < 1.0 {
                            input.x = (x - g.x).signum();
                        }
                    }
                }
                g.step(dt, input);
                if g.state == State::Cleared {
                    return g;
                }
            }
        }
        g
    }

    #[test]
    fn every_level_can_be_climbed() {
        let hop = [Leap(1.0), Leap(1.0), Leap(1.0)];
        let mut third = vec![Walk(80.0)];
        third.extend(hop);
        third.push(Walk(280.0));
        third.extend(hop);
        third.push(Walk(480.0));
        third.extend(hop);
        third.extend([
            Walk(608.0),
            Board(244.0, 660.0),
            Walk(660.0),
            Ride(116.0, 670.0),
            Walk(670.0),
        ]);
        let ways: [Vec<Do>; 4] = [
            vec![
                Walk(560.0),
                Up,
                Walk(130.0),
                Up,
                Walk(540.0),
                Up,
                Walk(300.0),
                Up,
                Walk(470.0),
            ],
            vec![
                Walk(100.0),
                Up,
                Walk(220.0),
                Up,
                Walk(150.0),
                Up,
                Walk(420.0),
                Up,
                Walk(270.0),
            ],
            third,
            vec![
                Walk(140.0),
                Up,
                Walk(360.0),
                Up,
                Walk(620.0),
                Up,
                Walk(240.0),
                Up,
                Walk(110.0),
            ],
        ];
        for (level, way) in ways.iter().enumerate() {
            let g = climb(level, way);
            assert_eq!(g.state, State::Cleared, "{} {} {}", g.plan().name, g.x, g.y);
        }
    }

    #[test]
    fn a_hat_saves_a_heart() {
        let mut g = Scaffold {
            hats: 1,
            ..Scaffold::default()
        };
        let hit = |g: &mut Scaffold| {
            g.safe = 0.0;
            g.next_throw = 0.0;
            g.throw(0.0);
            if let Some(t) = g.things.last_mut() {
                (t.x, t.y, t.warn) = (g.x, g.y, 0.0);
            }
            g.hurt();
        };
        hit(&mut g);
        assert_eq!((g.hats, g.hearts), (0, HEARTS));
        for _ in 0..HEARTS {
            hit(&mut g);
        }
        assert_eq!(g.state, State::Dead);
    }

    #[test]
    fn a_hop_over_a_pipe_scores() {
        let mut g = Scaffold {
            next_throw: 0.0,
            ..Scaffold::default()
        };
        g.throw(0.0);
        let (x, y) = (g.x, g.y);
        if let Some(t) = g.things.last_mut() {
            (t.x, t.y, t.flying, t.dir) = (x + 45.0, y, false, -1.0);
        }
        let mut jump = true;
        for _ in 0..80 {
            g.step(
                1.0 / 60.0,
                Input {
                    jump,
                    ..Input::default()
                },
            );
            jump = false;
        }
        assert_eq!((g.score, g.hearts), (HOP, HEARTS));
    }
}
