//! One level of Bitter Melons in play: the building, the slop in it and the
//! melons thrown at it. The same throws always do the same.

use super::melons_levels::{Level, Material, Melon, Slop, STAGE};
use crate::physics::{in_gap, Body, Hit, Physics, Shape, V};

/// Where the melon leaves the slingshot.
pub const SLING: V = (12.0, 5.0);
pub const MOST_ANGLE: f32 = 80.0;
pub const LEAST_POWER: f32 = 20.0;
const GRAVITY: f32 = 9.8;
const STEP: f32 = 1.0 / 60.0;
const MELON_R: f32 = 0.9;
pub const SEED_R: f32 = 0.3;
pub const PART_R: f32 = 0.65;
const BATTERY: V = (1.4, 2.0);
const BANNER_HIGH: f32 = 0.5;
const BEAM_HIGH: f32 = 1.4;
const DRONE_HIGH: f32 = 1.0;
/// Where the middle of a shield's gap starts.
pub const GAP_AT: f32 = 50.0;
const UNUSED: i32 = 500;
/// Slower than this a touch is no hit.
const HIT: f32 = 1.2;
pub const BLAST_TAKES: f32 = 0.5;
pub const WORD_TAKES: f32 = 1.2;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Kind {
    Block(Material),
    Slop(Slop),
    /// How far its blast goes, and how hard.
    Battery(f32, f32),
    Melon(Melon),
    /// A third of a Split Cantaloupe.
    Part,
    Seed,
    Banner,
    /// The gap's width in degrees.
    Shield(f32),
}

impl Kind {
    pub fn thrown(self) -> bool {
        matches!(self, Kind::Melon(_) | Kind::Part | Kind::Seed)
    }
}

/// What holds a piece up in the air, how much more it takes, and how many
/// times heavier it is once it falls.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Hangs {
    Cables(f32, f32),
    Thrusters(f32),
}

pub struct Piece {
    pub kind: Kind,
    pub size: V,
    pub hp: f32,
    pub most: f32,
    pub fixed: bool,
    pub hangs: Option<Hangs>,
    body: usize,
    age: f32,
}

/// Points or a word, floating up.
pub struct Word {
    pub at: V,
    pub says: String,
    pub age: f32,
}

pub struct Blast {
    pub at: V,
    pub reach: f32,
    pub age: f32,
    damage: f32,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Phase {
    Aiming,
    Flying,
    Cleared,
    Failed,
}

pub struct World {
    pub level: &'static Level,
    pub pieces: Vec<Piece>,
    pub words: Vec<Word>,
    pub blasts: Vec<Blast>,
    pub angle: f32,
    pub power: f32,
    pub thrown: usize,
    pub phase: Phase,
    pub score: i32,
    /// Whether Space has done its work for this melon.
    pub used: bool,
    /// While the golden slop's debris falls, blocks count double.
    pub double: f32,
    pub time: f32,
    pub tremble: f32,
    physics: Physics,
    hits: Vec<Hit>,
    /// The body the camera follows.
    follow: Option<usize>,
    /// Batteries about to go off.
    fuses: Vec<(f32, Blast)>,
    left_over: f32,
    still: f32,
    flight: f32,
    empty_for: f32,
}

impl World {
    pub fn new(level: &'static Level) -> Self {
        let mut world = Self {
            level,
            pieces: Vec::new(),
            words: Vec::new(),
            blasts: Vec::new(),
            angle: 30.0,
            power: 70.0,
            thrown: 0,
            phase: Phase::Aiming,
            score: 0,
            used: false,
            double: 0.0,
            time: 0.0,
            tremble: 0.0,
            physics: Physics::new(GRAVITY),
            hits: Vec::new(),
            follow: None,
            fuses: Vec::new(),
            left_over: 0.0,
            still: 0.0,
            flight: 0.0,
            empty_for: 0.0,
        };
        let shape = Shape::Box(STAGE * 2.0, 1.0);
        let mut ground = Body::new(shape, (STAGE / 2.0, -1.0), 0.0);
        ground.friction = 0.9;
        world.physics.put(ground);
        world.build();
        // It all settles before anything can break.
        for _ in 0..90 {
            world.physics.step(STEP, HIT, &mut world.hits);
        }
        world.hits.clear();
        for s in level.shields {
            let gap = s.gap.to_radians();
            let shape = Shape::Ring(s.r, GAP_AT.to_radians(), gap);
            let mut body = Body::new(shape, (s.x, s.y), 0.0);
            body.spin = s.turn.to_radians();
            body.bounce = 0.5;
            body.friction = 0.0;
            world.add(Kind::Shield(s.gap), (s.r * 2.0, s.r * 2.0), body, s.hp);
        }
        world
    }

    // Building.

    fn add(&mut self, kind: Kind, size: V, body: Body, hp: f32) -> &mut Piece {
        let fixed = !body.free;
        let body = self.physics.put(body);
        self.pieces.push(Piece {
            kind,
            size,
            hp,
            most: hp,
            fixed,
            hangs: None,
            body,
            age: 0.0,
        });
        let last = self.pieces.len() - 1;
        &mut self.pieces[last]
    }
    fn build(&mut self) {
        let level = self.level;
        for b in level.blocks {
            let shape = Shape::Box(b.w / 2.0, b.h / 2.0);
            let mut body = Body::new(shape, (b.x, b.y), b.of.density());
            if b.fixed {
                body.hold();
            }
            self.add(Kind::Block(b.of), (b.w, b.h), body, b.of.strength());
        }
        for b in level.banners {
            let shape = Shape::Box(b.w / 2.0, BANNER_HIGH / 2.0);
            let mut body = Body::new(shape, (b.x, b.y), 0.0);
            body.angle = b.degrees.to_radians();
            body.bounce = 1.15;
            body.friction = 0.2;
            self.add(Kind::Banner, (b.w, BANNER_HIGH), body, 0.0);
        }
        for b in level.beams {
            let hangs = Hangs::Cables(b.cables, b.heavier);
            self.hang((b.x, b.y), (7.0, BEAM_HIGH), hangs);
        }
        for d in level.drones {
            let hangs = Hangs::Thrusters(d.thrusters);
            self.hang((d.x, d.y), (d.w, DRONE_HIGH), hangs);
        }
        self.stand();
    }
    fn hang(&mut self, at: V, size: V, hangs: Hangs) {
        let steel = Material::Steel;
        let shape = Shape::Box(size.0 / 2.0, size.1 / 2.0);
        let mut body = Body::new(shape, at, steel.density());
        body.hold();
        let piece = self.add(Kind::Block(steel), size, body, steel.strength());
        piece.fixed = false;
        piece.hangs = Some(hangs);
    }
    /// Sets slop and batteries down on the highest thing under each, the
    /// lowest first.
    fn stand(&mut self) {
        let level = self.level;
        let top = |x: f32, w: f32, top: f32| (x - w / 2.0, x + w / 2.0, top);
        let blocks = level.blocks.iter().map(|b| top(b.x, b.w, b.y + b.h / 2.0));
        let drones = level.drones.iter();
        let drones = drones.map(|d| top(d.x, d.w, d.y + DRONE_HIGH / 2.0));
        let mut tops: Vec<_> = blocks.chain(drones).collect();
        let slop = level.slop.iter().map(|(s, x, y)| (Kind::Slop(*s), *x, *y));
        let batteries = level.batteries.iter();
        let batteries = batteries.map(|b| (Kind::Battery(b.reach, b.damage), b.x, b.y));
        let mut loose: Vec<_> = slop.chain(batteries).collect();
        loose.sort_by(|a, b| a.2.total_cmp(&b.2));
        for (kind, x, y) in loose {
            let ((w, h), hp) = match kind {
                Kind::Slop(slop) => (slop.size(), slop.strength()),
                _ => (BATTERY, 10.0),
            };
            let under = tops.iter().filter(|(left, right, top)| {
                *right > x - w / 2.0 + 0.05 && *left < x + w / 2.0 - 0.05 && *top <= y + h / 2.0
            });
            let floor = under.map(|t| t.2).fold(0.0, f32::max);
            let at = (x, floor + h / 2.0 + 0.02);
            let body = if kind == Kind::Slop(Slop::Ad) {
                ball(w / 2.0, at, 0.6)
            } else {
                Body::new(Shape::Box(w / 2.0, h / 2.0), at, 0.6)
            };
            self.add(kind, (w, h), body, hp);
            tops.push(top(x, w, floor + h + 0.02));
        }
    }

    // What can be seen.

    pub fn place(&self, piece: &Piece) -> (V, f32) {
        self.physics
            .get(piece.body)
            .map_or(((0.0, 0.0), 0.0), |b| (b.at, b.angle))
    }
    pub fn quick(&self, piece: &Piece) -> f32 {
        self.physics.get(piece.body).map_or(0.0, Body::quick)
    }
    pub fn slop_left(&self) -> usize {
        let slop = |p: &&Piece| matches!(p.kind, Kind::Slop(_));
        self.pieces.iter().filter(slop).count()
    }
    pub fn melons_left(&self) -> usize {
        self.level.queue.len() - self.thrown
    }
    pub fn loaded(&self) -> Option<Melon> {
        self.level.queue.get(self.thrown).copied()
    }
    /// Seeds won: one for each score reached, and at least one for a clear.
    pub fn seeds(&self) -> usize {
        let reached = self.level.seeds.iter().filter(|s| self.score >= **s);
        let least = usize::from(self.phase == Phase::Cleared);
        reached.count().max(least)
    }
    /// The melon in the air, or its middle part.
    pub fn flying(&self) -> Option<V> {
        Some(self.physics.get(self.follow?)?.at)
    }
    pub fn follows(&self, piece: &Piece) -> bool {
        self.follow == Some(piece.body)
    }
    fn lift(&self, at: V) -> f32 {
        let fans = self.level.fans.iter();
        let under =
            fans.filter(|f| (at.0 - f.x).abs() <= 4.0 && (1.0..=1.0 + f.high).contains(&at.1));
        under.map(|f| f.lift).sum()
    }
    /// The way of the aimed melon, sixty places a second, until it meets
    /// something.
    pub fn path(&self) -> Vec<V> {
        let a = self.angle.to_radians();
        let v = self.level.speed * self.power / 100.0;
        let mut speed = (v * a.cos(), v * a.sin());
        let mut at = SLING;
        let mut path = vec![at];
        for _ in 0..480 {
            speed.1 += (self.lift(at) - GRAVITY) * STEP;
            at = (at.0 + speed.0 * STEP, at.1 + speed.1 * STEP);
            path.push((at.0, at.1.max(MELON_R)));
            let ends = at.1 <= MELON_R || at.0 >= STAGE;
            if ends || self.pieces.iter().any(|p| self.meets(p, at)) {
                break;
            }
        }
        path
    }
    fn meets(&self, piece: &Piece, at: V) -> bool {
        let Some(body) = self.physics.get(piece.body) else {
            return false;
        };
        let (dx, dy) = (at.0 - body.at.0, at.1 - body.at.1);
        if let Shape::Ring(r, ..) = body.shape {
            return (dx.hypot(dy) - r).abs() < MELON_R && !in_gap(body, at);
        }
        let (s, c) = (-body.angle).sin_cos();
        let (x, y) = (dx * c - dy * s, dx * s + dy * c);
        let (w, h) = (piece.size.0 / 2.0, piece.size.1 / 2.0);
        !piece.kind.thrown() && x.abs() <= w + MELON_R && y.abs() <= h + MELON_R
    }

    // What the player does.

    pub fn aim(&mut self, angle: f32, power: f32) {
        self.angle = (self.angle + angle).clamp(0.0, MOST_ANGLE);
        self.power = (self.power + power).clamp(LEAST_POWER, 100.0);
    }
    pub fn launch(&mut self) -> bool {
        let Some(melon) = self.loaded().filter(|_| self.phase == Phase::Aiming) else {
            return false;
        };
        let spent: Vec<_> = self.pieces.iter().filter(|p| p.kind.thrown()).collect();
        let spent: Vec<_> = spent.into_iter().map(|p| p.body).collect();
        spent.into_iter().for_each(|b| self.remove(b));
        let a = self.angle.to_radians();
        let v = self.level.speed * self.power / 100.0;
        let speed = (v * a.cos(), v * a.sin());
        let r = melon.r();
        self.follow = Some(self.throw(Kind::Melon(melon), SLING, r, melon.density(), speed));
        self.thrown += 1;
        self.used = false;
        self.flight = 0.0;
        self.still = 0.0;
        self.phase = Phase::Flying;
        self.tremble = 0.4;
        true
    }
    fn throw(&mut self, kind: Kind, at: V, r: f32, density: f32, speed: V) -> usize {
        let mut body = ball(r, at, density);
        body.speed = speed;
        body.thrown = true;
        self.add(kind, (r * 2.0, r * 2.0), body, 0.0).body
    }
    /// Space in the air, once a melon.
    pub fn special(&mut self) -> bool {
        let id = self.follow.filter(|_| self.phase == Phase::Flying);
        let piece = self.pieces.iter().find(|p| Some(p.body) == id);
        let Some(&Piece {
            kind: Kind::Melon(melon),
            body: id,
            ..
        }) = piece
        else {
            return false;
        };
        if self.used || self.flight < 0.1 {
            return false;
        }
        self.used = true;
        self.tremble = 0.5;
        let Some(body) = self.physics.get_mut(id) else {
            return false;
        };
        let (at, speed) = (body.at, body.speed);
        let heading = speed.1.atan2(speed.0);
        let quick = body.quick();
        match melon {
            Melon::Overripe => self.pop(id),
            Melon::Heavy => body.speed = (speed.0 * 0.2, -28.0),
            Melon::Bitter => {
                let v = quick.max(18.0) * 1.25;
                for spread in [-12f32, 0.0, 12.0] {
                    let (s, c) = (heading + spread.to_radians()).sin_cos();
                    let far = MELON_R + SEED_R;
                    let from = (at.0 + c * far, at.1 + s * far);
                    self.throw(Kind::Seed, from, SEED_R, 6.0, (v * c, v * s));
                }
            }
            Melon::Split => {
                self.remove(id);
                let (across, along) = heading.sin_cos();
                for side in [-1.0f32, 0.0, 1.0] {
                    let (s, c) = (heading + (side * 10.0).to_radians()).sin_cos();
                    // Side by side, so that they don't start in each other.
                    let off = side * PART_R * 2.2;
                    let from = (at.0 - across * off, at.1 + along * off);
                    let v = (quick * c, quick * s);
                    let part = self.throw(Kind::Part, from, PART_R, melon.density(), v);
                    if side == 0.0 {
                        self.follow = Some(part);
                    }
                }
            }
        }
        true
    }

    // Time.

    pub fn step(&mut self, dt: f32) {
        self.left_over = (self.left_over + dt).min(0.1);
        while self.left_over >= STEP {
            self.tick();
            self.left_over -= STEP;
        }
    }
    pub fn tick(&mut self) {
        self.age();
        if matches!(self.phase, Phase::Cleared | Phase::Failed) {
            return;
        }
        self.time += STEP;
        self.double = (self.double - STEP).max(0.0);
        self.blow();
        self.physics.step(STEP, HIT, &mut self.hits);
        self.feel();
        self.burn();
        self.drop_lost();
        self.go_on();
    }
    /// Fans lift what is thrown over them.
    fn blow(&mut self) {
        for i in 0..self.pieces.len() {
            let piece = &self.pieces[i];
            if self.level.fans.is_empty() || !piece.kind.thrown() {
                continue;
            }
            let (id, lift) = (piece.body, self.lift(self.place(piece).0));
            if let Some(body) = self.physics.get_mut(id) {
                body.speed.1 += lift * STEP;
            }
        }
    }
    /// Every hit wears both sides.
    fn feel(&mut self) {
        let mut worn: Vec<(usize, f32)> = Vec::new();
        let mut bursts = None;
        for hit in std::mem::take(&mut self.hits) {
            for id in [hit.a, hit.b] {
                let Some(piece) = self.pieces.iter().find(|p| p.body == id) else {
                    continue;
                };
                let feels = match piece.kind {
                    Kind::Slop(_) => 1.5,
                    Kind::Battery(..) => 3.0,
                    Kind::Shield(_) => 1.0,
                    Kind::Block(of) => of.feels(),
                    _ => 0.0,
                };
                if piece.kind == Kind::Melon(Melon::Overripe) && hit.force >= 40.0 {
                    bursts = Some(id);
                }
                match worn.iter_mut().find(|w| w.0 == id) {
                    Some(w) => w.1 += hit.force * feels,
                    None => worn.push((id, hit.force * feels)),
                }
            }
        }
        for (id, amount) in worn {
            self.hurt(id, amount);
        }
        if let Some(id) = bursts.filter(|id| self.follow == Some(*id)) {
            if !self.used && self.phase == Phase::Flying {
                self.used = true;
                self.pop(id);
            }
        }
    }
    fn hurt(&mut self, id: usize, amount: f32) {
        let Some(piece) = self.pieces.iter_mut().find(|p| p.body == id) else {
            return;
        };
        if amount <= 0.0 {
            return;
        }
        if let Some(hangs) = &mut piece.hangs {
            let left = match hangs {
                Hangs::Cables(left, _) | Hangs::Thrusters(left) => left,
            };
            *left -= amount;
            if *left <= 0.0 {
                self.fall(id);
            }
            return;
        }
        let breaks = !piece.fixed || matches!(piece.kind, Kind::Shield(_));
        if breaks && piece.most > 0.0 {
            piece.hp -= amount;
            if piece.hp <= 0.0 {
                self.destroy(id);
            }
        }
    }
    fn fall(&mut self, id: usize) {
        let Some(piece) = self.pieces.iter_mut().find(|p| p.body == id) else {
            return;
        };
        let (heavier, says) = match piece.hangs.take() {
            Some(Hangs::Cables(_, heavier)) => (heavier, "Snap!"),
            _ => (1.0, "Crash!"),
        };
        if let Some(body) = self.physics.get_mut(id) {
            body.release(heavier);
            let at = (body.at.0, body.at.1 + 1.0);
            self.say(at, says.into());
        }
    }
    fn destroy(&mut self, id: usize) {
        let Some(piece) = self.pieces.iter().find(|p| p.body == id) else {
            return;
        };
        let (at, _) = self.place(piece);
        let points = match piece.kind {
            Kind::Block(of) => of.strength() as i32 * if self.double > 0.0 { 2 } else { 1 },
            Kind::Slop(slop) => slop.points(),
            Kind::Battery(..) => 75,
            _ => 0,
        };
        match piece.kind {
            Kind::Slop(slop) => {
                self.tremble = 0.6;
                if slop == Slop::Ad {
                    self.double = 4.0;
                }
            }
            Kind::Battery(reach, damage) => {
                let blast = Blast {
                    at,
                    reach,
                    damage,
                    age: 0.0,
                };
                self.fuses.push((0.12, blast));
            }
            _ => {}
        }
        if points > 0 {
            self.score += points;
            self.say((at.0, at.1 + 1.0), points.to_string());
        }
        self.remove(id);
    }
    fn say(&mut self, at: V, says: String) {
        self.words.push(Word { at, says, age: 0.0 });
    }
    fn remove(&mut self, id: usize) {
        self.pieces.retain(|p| p.body != id);
        self.physics.take(id);
    }
    /// An Overripe Melon is gone in a wave of juice.
    fn pop(&mut self, id: usize) {
        let Some(body) = self.physics.get(id) else {
            return;
        };
        let blast = Blast {
            at: body.at,
            reach: 5.5,
            damage: 140.0,
            age: 0.0,
        };
        self.remove(id);
        self.explode(blast);
    }
    fn burn(&mut self) {
        for fuse in &mut self.fuses {
            fuse.0 -= STEP;
        }
        let fuses = std::mem::take(&mut self.fuses);
        let (now, later): (Vec<_>, Vec<_>) = fuses.into_iter().partition(|f| f.0 <= 0.0);
        self.fuses = later;
        for (_, blast) in now {
            self.explode(blast);
        }
    }
    fn explode(&mut self, blast: Blast) {
        self.tremble = 1.0;
        let ids: Vec<_> = self.pieces.iter().map(|p| (p.body, p.kind)).collect();
        for (id, kind) in ids {
            let Some(body) = self.physics.get_mut(id) else {
                continue;
            };
            let (dx, dy) = (body.at.0 - blast.at.0, body.at.1 - blast.at.1);
            let far = dx.hypot(dy);
            if far >= blast.reach {
                continue;
            }
            let near = 1.0 - far / blast.reach;
            if body.free {
                let push = (60.0 * near / body.mass()).min(18.0);
                let (x, y) = if far > 0.01 {
                    (dx / far, dy / far)
                } else {
                    (0.0, 1.0)
                };
                body.speed.0 += x * push;
                body.speed.1 += (y + 0.3) * push;
            }
            if !kind.thrown() {
                self.hurt(id, blast.damage * near);
            }
        }
        self.blasts.push(blast);
    }
    /// What falls off the stage is gone, and slop that does still counts.
    fn drop_lost(&mut self) {
        let lost: Vec<_> = self
            .pieces
            .iter()
            .filter(|p| {
                let (x, y) = self.place(p).0;
                y < -8.0 || !(-8.0..=STAGE + 8.0).contains(&x)
            })
            .map(|p| (p.body, p.kind))
            .collect();
        for (id, kind) in lost {
            if matches!(kind, Kind::Slop(_) | Kind::Battery(..)) {
                self.destroy(id);
            } else {
                self.remove(id);
            }
        }
    }
    fn age(&mut self) {
        for w in &mut self.words {
            w.age += STEP;
        }
        self.words.retain(|w| w.age < WORD_TAKES);
        for b in &mut self.blasts {
            b.age += STEP;
        }
        self.blasts.retain(|b| b.age < BLAST_TAKES);
        let mut old = Vec::new();
        for p in &mut self.pieces {
            p.age += STEP;
            let most = match p.kind {
                Kind::Seed => 3.0,
                Kind::Part => 5.0,
                _ => f32::MAX,
            };
            if p.age > most {
                old.push(p.body);
            }
        }
        old.into_iter().for_each(|id| self.remove(id));
    }
    /// The throw is over when all lies still, and the level when no slop is.
    fn go_on(&mut self) {
        if self.slop_left() == 0 {
            self.empty_for += STEP;
            // A moment for the last debris to land and count.
            if self.empty_for >= 1.2 {
                let bonus = self.melons_left() as i32 * UNUSED;
                if bonus > 0 {
                    self.score += bonus;
                    self.say((SLING.0, SLING.1 + 3.0), format!("+{bonus}"));
                }
                self.phase = Phase::Cleared;
            }
            return;
        }
        if self.phase != Phase::Flying {
            return;
        }
        self.flight += STEP;
        let moves = |p: &Piece| p.kind != Kind::Seed && self.quick(p) > 0.25;
        self.still = if self.pieces.iter().any(moves) {
            0.0
        } else {
            self.still + STEP
        };
        let wait = if self.flying().is_none() { 0.4 } else { 0.8 };
        if self.still >= wait || self.flight >= 9.0 {
            self.phase = if self.melons_left() > 0 {
                Phase::Aiming
            } else {
                Phase::Failed
            };
        }
    }
}

/// A ball that rolls to a stop.
fn ball(r: f32, at: V, density: f32) -> Body {
    let mut body = Body::new(Shape::Ball(r), at, density);
    body.friction = 0.6;
    body.bounce = 0.25;
    body.drag = 1.5;
    body
}

#[cfg(test)]
mod tests {
    use super::super::melons_levels::LEVELS;
    use super::*;

    fn play(level: &'static Level, throws: &[(f32, f32)]) -> World {
        let mut w = World::new(level);
        for (angle, power) in throws {
            if w.phase != Phase::Aiming {
                break;
            }
            (w.angle, w.power) = (*angle, *power);
            assert!(w.launch());
            for _ in 0..1200 {
                if w.phase != Phase::Flying {
                    break;
                }
                w.tick();
            }
        }
        w
    }

    #[test]
    fn every_level_stands_until_it_is_hit() {
        for level in &LEVELS {
            let mut w = World::new(level);
            let pieces = w.pieces.len();
            for _ in 0..300 {
                w.tick();
            }
            assert_eq!(w.pieces.len(), pieces, "{} lost a piece", level.name);
            assert_eq!((w.score, w.slop_left()), (0, level.slop.len()));
            let quick = w.pieces.iter().map(|p| w.quick(p)).fold(0.0, f32::max);
            assert!(quick < 0.1, "{} moves at {quick}", level.name);
        }
    }

    /// Throws found by trying every angle and power: the angle, then the power.
    /// The firewalls turn meanwhile, so some first throws only pass the time.
    const WAYS: [&[(f32, f32)]; 36] = [
        &[(0.0, 84.0)],
        &[(16.0, 88.0)],
        &[(20.0, 92.0)],
        &[(0.0, 100.0)],
        &[(0.0, 100.0)],
        &[(20.0, 88.0)],
        &[(16.0, 92.0)],
        &[(32.0, 76.0), (8.0, 92.0), (16.0, 96.0)],
        &[(0.0, 96.0)],
        &[(12.0, 88.0)],
        &[(16.0, 80.0)],
        &[(0.0, 84.0)],
        &[(12.0, 84.0), (0.0, 88.0)],
        &[(4.0, 96.0)],
        &[(16.0, 96.0)],
        &[(20.0, 84.0), (24.0, 72.0), (16.0, 100.0)],
        &[(72.0, 80.0), (36.0, 76.0)],
        &[(8.0, 84.0)],
        &[(0.0, 88.0)],
        &[(64.0, 68.0), (68.0, 80.0)],
        &[(0.0, 88.0)],
        &[(0.0, 80.0)],
        &[(12.0, 88.0), (0.0, 60.0)],
        &[(60.0, 76.0)],
        &[(0.0, 96.0)],
        &[(0.0, 80.0)],
        &[(40.0, 64.0)],
        &[(20.0, 92.0), (0.0, 52.0), (20.0, 96.0)],
        &[(60.0, 76.0)],
        &[(20.0, 92.0)],
        &[(24.0, 100.0)],
        &[(20.0, 92.0)],
        &[(16.0, 100.0)],
        &[(40.0, 84.0)],
        &[(0.0, 52.0), (0.0, 52.0), (48.0, 68.0)],
        &[(32.0, 80.0), (16.0, 84.0)],
    ];

    #[test]
    fn every_level_can_be_cleared() {
        for (level, way) in LEVELS.iter().zip(WAYS) {
            let w = play(level, way);
            assert_eq!(w.phase, Phase::Cleared, "{}", level.name);
            assert!(w.seeds() >= 1);
        }
    }

    #[test]
    fn misses_use_up_the_melons() {
        let w = play(&LEVELS[6], &[(0.0, 20.0); 2]);
        assert_eq!((w.phase, w.melons_left(), w.seeds()), (Phase::Failed, 0, 0));
    }

    #[test]
    fn each_melon_has_its_trick_once() {
        let thrown = |melon: Melon| {
            let has = |l: &&Level| l.queue[0] == melon;
            let mut w = World::new(LEVELS.iter().find(has).expect("a level has it"));
            (w.angle, w.power) = (45.0, 60.0);
            assert!(!w.special() && w.launch());
            (0..30).for_each(|_| w.tick());
            assert!(w.special() && !w.special());
            w
        };
        let count = |w: &World, kind: Kind| w.pieces.iter().filter(|p| p.kind == kind).count();
        assert_eq!(count(&thrown(Melon::Bitter), Kind::Seed), 3);
        let split = thrown(Melon::Split);
        assert_eq!(count(&split, Kind::Part), 3);
        assert!(split.flying().is_some());
        assert_eq!(thrown(Melon::Overripe).blasts.len(), 1);
        let heavy = thrown(Melon::Heavy);
        let body = heavy.follow.and_then(|id| heavy.physics.get(id));
        assert!(body.is_some_and(|b| b.speed.1 < -20.0));
    }

    #[test]
    fn the_aim_follows_the_fan() {
        // Level 20's fan lifts the melon over a wall of 18 m.
        let mut w = World::new(&LEVELS[19]);
        (w.angle, w.power) = (64.0, 68.0);
        let path = w.path();
        let aimed = path.iter().find(|p| p.0 > 51.0).expect("it gets there").1;
        assert!(w.launch());
        let mut flown = 0.0;
        for _ in 0..600 {
            w.tick();
            if let Some(at) = w.flying().filter(|at| at.0 > 51.0 && flown == 0.0) {
                flown = at.1;
            }
        }
        assert!((aimed - flown).abs() < 1.0, "{aimed} {flown}");
    }

    #[test]
    fn beams_and_drones_hang_until_hit() {
        let mut w = World::new(&LEVELS[20]);
        let hung = |w: &World| w.pieces.iter().filter(|p| p.hangs.is_some()).count();
        (0..300).for_each(|_| w.tick());
        assert_eq!(hung(&w), 2);
        let beam = w
            .pieces
            .iter()
            .position(|p| p.hangs.is_some())
            .expect("one");
        let id = w.pieces[beam].body;
        w.hurt(id, 50.0);
        (0..60).for_each(|_| w.tick());
        assert_eq!(hung(&w), 1);
        assert!(w.physics.get(id).is_none_or(|b| b.at.1 < 22.0));
    }
}
