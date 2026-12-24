//! Bricks: twenty walls, capsules, and a paddle. The field is 1 by 1.

use super::bricks_levels::{Level, LEVELS, PER_WORLD, WORLDS};
use super::verdict;
use crate::canvas::{dashed, fade, pen, text, Canvas, Rect, GOLD, TEAL, WHITE};
use crate::game::{Bar, Extra, Game, Key};
use crate::rng::Rng;
use crate::store;

const COLS: usize = 10;
const ROWS: usize = 8;
const WALL_TOP: f32 = 0.1;
const BRICK_H: f32 = 0.042;
const PADDLE_Y: f32 = 0.93;
const PADDLE_H: f32 = 0.025;
const BALL: f32 = 0.015;
const CAPSULE: f32 = 0.035;
const MAX_LIVES: i32 = 5;
const MAX_BALLS: usize = 6;
const SLANT: f32 = 0.8;
const PADDLE_SPEED: f32 = 1.05;

const FIELD: u32 = 0xFF1D_1540;
const INK: u32 = 0xFF0E_0920;
const EDGE: u32 = 0xFF3A_2E6E;
const ORANGE: u32 = 0xFFFF_8A3D;
const BOOM: u32 = 0xFFFF_5A4E;
const MUTED: u32 = 0xFFC3_CBE0;
const RAINBOW: [u32; 8] = [
    0xFFFF_5A8A,
    0xFFFF_8A3D,
    0xFFFF_C72C,
    0xFF8B_E04E,
    0xFF2F_D0B5,
    0xFF7A_A2FF,
    0xFFC5_8BFF,
    0xFFFF_5A8A,
];

struct Difficulty {
    name: &'static str,
    paddle: f32,
    speed: f32,
    /// Faster by this much each level.
    more: f32,
    lives: i32,
    /// The share of capsules that help.
    good: f32,
    worth: f32,
}

const DIFFICULTIES: [Difficulty; 3] = [
    Difficulty {
        name: "Easy",
        paddle: 0.25,
        speed: 0.35,
        more: 0.01,
        lives: 5,
        good: 0.8,
        worth: 0.5,
    },
    Difficulty {
        name: "Normal",
        paddle: 0.2,
        speed: 0.42,
        more: 0.015,
        lives: 3,
        good: 0.65,
        worth: 1.0,
    },
    Difficulty {
        name: "Hard",
        paddle: 0.15,
        speed: 0.5,
        more: 0.025,
        lives: 2,
        good: 0.45,
        worth: 2.0,
    },
];

/// What a capsule does when the paddle catches it.
#[derive(Clone, Copy, PartialEq, Debug)]
enum Power {
    Wide,
    Multi,
    Slow,
    Life,
    Catch,
    Laser,
    Narrow,
    Fast,
}

/// The mark on it, whether it helps, and how long it lasts; 0 is at once.
const POWERS: [(Power, &str, bool, f32); 8] = [
    (Power::Wide, "W", true, 15.0),
    (Power::Multi, "M", true, 0.0),
    (Power::Slow, "S", true, 10.0),
    (Power::Life, "+1", true, 0.0),
    (Power::Catch, "C", true, 15.0),
    (Power::Laser, "L", true, 8.0),
    (Power::Narrow, "N", false, 12.0),
    (Power::Fast, "F", false, 10.0),
];

#[derive(Clone, Copy)]
struct Ball {
    x: f32,
    y: f32,
    vx: f32,
    vy: f32,
    /// Resting on the paddle, this far from its middle.
    stuck: Option<f32>,
}

/// A brick's letter in the level, and the hits it has left.
type Brick = Option<(u8, u8)>;

#[derive(PartialEq, Clone, Copy)]
enum Stage {
    Picking,
    Playing,
    Cleared(usize),
    Over,
}

pub struct Bricks {
    stage: Stage,
    hard: usize,
    level: usize,
    cursor: usize,
    wall: Vec<Brick>,
    balls: Vec<Ball>,
    paddle: f32,
    lives: i32,
    score: i64,
    capsules: Vec<(usize, f32, f32)>,
    shots: Vec<(f32, f32)>,
    timers: [f32; 8],
    time: f32,
    par: f32,
    drop: usize,
    ceiling: f32,
    lost: bool,
    combo: i64,
    reload: f32,
    held: i32,
    stars: Vec<usize>,
    best: [i64; 3],
    rng: Rng,
    at: Rect,
    felt: f32,
}

fn wall_for(level: &Level) -> Vec<Brick> {
    (0..ROWS * COLS)
        .map(|i| {
            let kind = *level.rows.get(i / COLS)?.as_bytes().get(i % COLS)?;
            match kind {
                b'2' => Some((kind, 2)),
                b'3' => Some((kind, 3)),
                b'n' | b's' | b'x' => Some((kind, 1)),
                _ => None,
            }
        })
        .collect()
}

fn breaks(brick: Brick) -> bool {
    brick.is_some_and(|(kind, _)| kind != b's')
}

impl Bricks {
    pub fn new(rng: Rng) -> Self {
        let mut stars = vec![0; LEVELS.len()];
        let mut best = [0; 3];
        if let Some(kept) = store::read("bricks") {
            let mut lines = kept.lines();
            for (s, b) in stars.iter_mut().zip(lines.next().unwrap_or("").bytes()) {
                *s = usize::from(b.saturating_sub(b'0')).min(3);
            }
            for (b, n) in best.iter_mut().zip(lines) {
                *b = n.parse().unwrap_or(0);
            }
        }
        let cursor = stars.iter().position(|s| *s == 0).unwrap_or(0);
        Self {
            stage: Stage::Picking,
            hard: 1,
            level: cursor,
            cursor,
            wall: Vec::new(),
            balls: Vec::new(),
            paddle: 0.5,
            lives: 0,
            score: 0,
            capsules: Vec::new(),
            shots: Vec::new(),
            timers: [0.0; 8],
            time: 0.0,
            par: 0.0,
            drop: 0,
            ceiling: 0.0,
            lost: false,
            combo: 0,
            reload: 0.0,
            held: 0,
            stars,
            best,
            rng,
            at: Rect::default(),
            felt: 0.0,
        }
    }
    fn diff(&self) -> &'static Difficulty {
        &DIFFICULTIES[self.hard]
    }
    fn open(&self, level: usize) -> bool {
        level == 0 || self.stars[level - 1] > 0
    }
    fn save(&mut self) {
        self.best[self.hard] = self.best[self.hard].max(self.score);
        let stars: String = self
            .stars
            .iter()
            .map(|s| (b'0' + *s as u8) as char)
            .collect();
        let best = self.best.map(|b| b.to_string()).join("\n");
        store::write("bricks", &format!("{stars}\n{best}"));
    }
    fn play(&mut self, level: usize) {
        self.lives = self.diff().lives;
        self.score = 0;
        self.set_up(level);
    }
    fn set_up(&mut self, level: usize) {
        self.level = level;
        self.cursor = level;
        self.wall = wall_for(&LEVELS[level]);
        self.par = 20.0 + 1.5 * self.wall.iter().filter(|b| breaks(**b)).count() as f32;
        self.time = 0.0;
        self.lost = false;
        self.stage = Stage::Playing;
        self.serve();
    }
    /// One ball on the paddle, and nothing else in the air.
    fn serve(&mut self) {
        self.balls = vec![Ball {
            x: self.paddle,
            y: PADDLE_Y - BALL,
            vx: 0.0,
            vy: 0.0,
            stuck: Some(0.0),
        }];
        self.capsules.clear();
        self.shots.clear();
        self.timers = [0.0; 8];
        self.drop = 0;
        self.ceiling = 0.0;
        self.combo = 0;
    }
    fn on(&self, power: Power) -> bool {
        self.timers[power as usize] > 0.0
    }
    fn paddle_w(&self) -> f32 {
        self.diff().paddle
            * if self.on(Power::Wide) {
                1.5
            } else if self.on(Power::Narrow) {
                0.67
            } else {
                1.0
            }
    }
    fn speed(&self) -> f32 {
        let d = self.diff();
        let base = if self.on(Power::Slow) {
            d.speed
        } else {
            d.speed + self.level as f32 * d.more
        };
        if self.on(Power::Fast) {
            base * 1.33
        } else {
            base
        }
    }
    fn slide(&self, row: usize) -> f32 {
        if LEVELS[self.level].sliding && row % 2 == 1 {
            0.08 * (self.time * 1.2).sin()
        } else {
            0.0
        }
    }
    fn top(&self, row: usize) -> f32 {
        WALL_TOP + (row + self.drop) as f32 * BRICK_H
    }
    fn paddle_to(&mut self, x: f32) {
        let half = self.paddle_w() / 2.0;
        self.paddle = x.clamp(half, 1.0 - half);
        for b in &mut self.balls {
            if let Some(off) = b.stuck {
                b.x = self.paddle + off;
            }
        }
    }
    /// Lets go of the balls on the paddle, or fires the laser.
    fn launch(&mut self) {
        let (speed, half) = (self.speed(), self.paddle_w() / 2.0);
        let mut any = false;
        for b in &mut self.balls {
            if let Some(off) = b.stuck.take() {
                let slant = (off / half).clamp(-1.0, 1.0) * SLANT;
                let dx = if slant.abs() < 0.05 { 0.5 } else { slant };
                let norm = 1.0f32.hypot(dx);
                (b.vx, b.vy) = (speed * dx / norm, -speed / norm);
                any = true;
            }
        }
        if !any && self.on(Power::Laser) && self.reload <= 0.0 {
            self.shots.push((self.paddle - half + 0.01, PADDLE_Y));
            self.shots.push((self.paddle + half - 0.01, PADDLE_Y));
            self.reload = 0.3;
        }
    }
    fn primary(&mut self) {
        match self.stage {
            Stage::Picking => {
                if self.open(self.cursor) {
                    self.play(self.cursor);
                }
            }
            Stage::Playing => self.launch(),
            Stage::Cleared(_) if self.level + 1 < LEVELS.len() => self.set_up(self.level + 1),
            Stage::Cleared(_) | Stage::Over => self.stage = Stage::Picking,
        }
    }
    fn cell_at(&self, x: f32, y: f32) -> Option<usize> {
        if y < WALL_TOP {
            return None;
        }
        let row = (((y - WALL_TOP) / BRICK_H) as usize).checked_sub(self.drop)?;
        if row >= ROWS {
            return None;
        }
        let col = ((x - self.slide(row)) * COLS as f32).floor();
        if !(0.0..COLS as f32).contains(&col) {
            return None;
        }
        let i = row * COLS + col as usize;
        self.wall[i].map(|_| i)
    }
    /// One hit; an explosive takes its neighbours with it, and they can chain.
    fn hit(&mut self, at: usize) {
        let mut todo = vec![at];
        let mut first = true;
        while let Some(i) = todo.pop() {
            let Some((kind, hits)) = self.wall[i] else {
                continue;
            };
            if kind == b's' {
                continue;
            }
            let left = if first { hits - 1 } else { 0 };
            first = false;
            if left > 0 {
                self.wall[i] = Some((kind, left));
                continue;
            }
            self.wall[i] = None;
            self.combo += 1;
            let points = match kind {
                b'2' => 20,
                b'3' => 30,
                b'x' => 15,
                _ => 10,
            };
            let points = points + 5 * (self.combo - 1);
            self.score += (points as f32 * self.diff().worth) as i64;
            let (row, col) = (i / COLS, i % COLS);
            if self.rng.below(8) == 0 {
                let good = self.rng.chance(self.diff().good);
                let pool: Vec<usize> = (0..POWERS.len()).filter(|p| POWERS[*p].2 == good).collect();
                self.capsules.push((
                    *self.rng.pick(&pool),
                    (col as f32 + 0.5) / COLS as f32 + self.slide(row),
                    self.top(row) + BRICK_H / 2.0,
                ));
            }
            if kind == b'x' {
                self.felt = 0.5;
                for r in row.saturating_sub(1)..=(row + 1).min(ROWS - 1) {
                    for c in col.saturating_sub(1)..=(col + 1).min(COLS - 1) {
                        todo.push(r * COLS + c);
                    }
                }
            }
        }
    }
    fn move_ball(&mut self, ball: Ball, dt: f32) -> Option<Ball> {
        if let Some(off) = ball.stuck {
            return Some(Ball {
                x: self.paddle + off,
                y: PADDLE_Y - BALL,
                ..ball
            });
        }
        let half = self.paddle_w() / 2.0;
        // The speed the level and any capsule set, the way the ball is going.
        let speed = self.speed();
        let now = ball.vx.hypot(ball.vy).max(0.0001);
        let (mut vx, mut vy) = (ball.vx * speed / now, ball.vy * speed / now);
        let (mut x, mut y) = (ball.x + vx * dt, ball.y + vy * dt);
        if !(BALL..=1.0 - BALL).contains(&x) {
            vx = -vx;
            x = x.clamp(BALL, 1.0 - BALL);
        }
        if y < BALL {
            vy = vy.abs();
            y = BALL;
        }
        let over = (x - self.paddle).abs() <= half + BALL;
        if vy > 0.0 && y + BALL >= PADDLE_Y && y < PADDLE_Y + PADDLE_H && over {
            self.combo = 0;
            y = PADDLE_Y - BALL;
            if self.on(Power::Catch) {
                return Some(Ball {
                    x,
                    y,
                    vx: 0.0,
                    vy: 0.0,
                    stuck: Some(x - self.paddle),
                });
            }
            // The further from its middle, the wider it goes.
            vx = speed * ((x - self.paddle) / half).clamp(-1.0, 1.0) * SLANT;
            vy = -(speed * speed - vx * vx).max(speed * speed * 0.3).sqrt();
        }
        if y > 1.0 {
            return None;
        }
        if let Some(cell) = self.cell_at(x, y) {
            let side = self.cell_at(ball.x, y).is_none() && self.cell_at(x, ball.y).is_some();
            if side {
                vx = -vx;
            } else {
                vy = -vy;
            }
            self.hit(cell);
            (x, y) = (ball.x, ball.y);
        }
        Some(Ball {
            x,
            y,
            vx,
            vy,
            stuck: None,
        })
    }
    fn catch(&mut self, power: usize) {
        let (kind, _, good, lasts) = POWERS[power];
        self.felt = if good { 0.2 } else { 0.4 };
        let against = match kind {
            Power::Wide => Some(Power::Narrow),
            Power::Narrow => Some(Power::Wide),
            Power::Slow => Some(Power::Fast),
            Power::Fast => Some(Power::Slow),
            _ => None,
        };
        if let Some(other) = against {
            self.timers[other as usize] = 0.0;
        }
        self.timers[power] = lasts;
        match kind {
            Power::Life => self.lives = (self.lives + 1).min(MAX_LIVES),
            Power::Multi => {
                for b in self.balls.clone() {
                    for angle in [-0.45f32, 0.45] {
                        if b.stuck.is_none() && self.balls.len() < MAX_BALLS {
                            let (s, c) = angle.sin_cos();
                            self.balls.push(Ball {
                                vx: b.vx * c - b.vy * s,
                                vy: b.vx * s + b.vy * c,
                                ..b
                            });
                        }
                    }
                }
            }
            _ => {}
        }
    }
    fn lose(&mut self) {
        self.lives -= 1;
        self.lost = true;
        self.felt = 0.8;
        self.serve();
        if self.lives <= 0 {
            self.stage = Stage::Over;
            self.save();
        }
    }
    fn step(&mut self, dt: f32) {
        if self.held != 0 {
            self.paddle_to(self.paddle + self.held as f32 * PADDLE_SPEED * dt);
        }
        let moving = self.balls.iter().any(|b| b.stuck.is_none());
        let mut next = Vec::with_capacity(self.balls.len());
        for ball in std::mem::take(&mut self.balls) {
            next.extend(self.move_ball(ball, dt));
        }
        self.balls = next;
        for (x, y) in std::mem::take(&mut self.shots) {
            let y = y - 1.6 * dt;
            match self.cell_at(x, y) {
                Some(cell) => self.hit(cell),
                None if y > 0.0 => self.shots.push((x, y)),
                None => {}
            }
        }
        for t in &mut self.timers {
            *t = (*t - dt).max(0.0);
        }
        self.reload -= dt;
        let half = self.paddle_w() / 2.0;
        for (power, x, y) in std::mem::take(&mut self.capsules) {
            let y = y + 0.35 * dt;
            let level = (PADDLE_Y..=PADDLE_Y + PADDLE_H * 2.0).contains(&y);
            if level && (x - self.paddle).abs() <= half + CAPSULE {
                self.catch(power);
            } else if y <= 1.0 {
                self.capsules.push((power, x, y));
            }
        }
        if !moving {
            return;
        }
        self.time += dt;
        let every = LEVELS[self.level].ceiling;
        if every > 0.0 {
            self.ceiling += dt;
            if self.ceiling >= every {
                self.ceiling = 0.0;
                self.drop += 1;
            }
            let lowest = self.wall.iter().rposition(Option::is_some);
            if lowest.is_some_and(|i| self.top(i / COLS) + BRICK_H >= 0.82) {
                return self.lose();
            }
        }
        if !self.wall.iter().any(|b| breaks(*b)) {
            let stars = 1 + usize::from(!self.lost) + usize::from(self.time <= self.par);
            self.stars[self.level] = self.stars[self.level].max(stars);
            self.stage = Stage::Cleared(stars);
            self.felt = 0.6;
            self.serve();
            self.save();
        } else if self.balls.is_empty() {
            self.lose();
        }
    }
    fn tiles(&self) -> Vec<Rect> {
        let a = self.at;
        let h = a.h / WORLDS.len() as f32;
        let w = (a.w - 16.0) / PER_WORLD as f32;
        (0..LEVELS.len())
            .map(|i| {
                Rect::new(
                    a.x + 8.0 + (i % PER_WORLD) as f32 * w,
                    a.y + (i / PER_WORLD) as f32 * h + h * 0.42,
                    w,
                    h * 0.52,
                )
                .inset(2.0)
            })
            .collect()
    }
}

impl Game for Bricks {
    fn bar(&self) -> Option<Bar> {
        let level = format!(
            "{}-{}",
            self.level / PER_WORLD + 1,
            self.level % PER_WORLD + 1
        );
        Some(if self.stage == Stage::Picking {
            Bar {
                status: "Pick a level".into(),
                note: format!("{}, best {}", self.diff().name, self.best[self.hard]),
            }
        } else {
            Bar {
                status: self.score.to_string(),
                note: format!("{level} {}", LEVELS[self.level].name),
            }
        })
    }
    fn place(&mut self, area: Rect) {
        self.at = area.square();
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if self.stage == Stage::Picking {
            if let Some((dx, dy)) = key.steer() {
                let to = self.cursor as i32 + dx + dy * PER_WORLD as i32;
                if (0..LEVELS.len() as i32).contains(&to) && self.open(to as usize) {
                    self.cursor = to as usize;
                }
                return true;
            }
        } else if let Some((dx, _)) = key.steer() {
            // A held key glides; a press of the trackpad's arrows steps.
            if self.held == 0 && dx != 0 {
                self.paddle_to(self.paddle + dx as f32 * 0.03);
            }
            if dx != 0 {
                self.held = dx;
            }
            return true;
        }
        if key.go() {
            if !again {
                self.primary();
            }
            return true;
        }
        false
    }
    fn key_up(&mut self, key: Key) {
        if key.steer().is_some_and(|(dx, _)| dx == self.held) {
            self.held = 0;
        }
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.stage == Stage::Picking {
            let hit = self.tiles().iter().position(|r| r.has(x, y));
            if let Some(i) = hit.filter(|i| self.open(*i)) {
                self.cursor = i;
                self.primary();
            }
        } else {
            self.primary();
        }
    }
    fn drag(&mut self, _x: f32, _y: f32, dx: f32, _dy: f32) {
        if self.stage == Stage::Playing {
            self.paddle_to(self.paddle + dx * 1.15 / self.at.w);
        }
    }
    fn live(&self) -> bool {
        self.stage == Stage::Playing
    }
    fn tick(&mut self, dt: f32) {
        // Small steps, so that a ball never passes through a brick.
        let n = (dt / 0.004) as usize + 1;
        for _ in 0..n {
            if self.stage == Stage::Playing {
                self.step(dt / n as f32);
            }
        }
    }
    fn restart(&mut self) {
        if self.stage == Stage::Playing {
            self.save();
        }
        self.held = 0;
        self.stage = Stage::Picking;
    }
    fn option(&mut self, value: usize) {
        self.hard = value.min(DIFFICULTIES.len() - 1);
    }
    fn extras(&self) -> Vec<Extra> {
        vec![("Pick a level", 1)]
    }
    fn act(&mut self, _id: u32) {
        self.restart();
    }
    fn back(&mut self) -> bool {
        let playing = self.stage != Stage::Picking;
        if playing {
            self.restart();
        }
        playing
    }
    fn keep(&mut self) {
        self.save();
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.felt)
    }
    fn draw(&self, c: &mut Canvas) {
        if self.stage == Stage::Picking {
            self.draw_levels(c);
        } else {
            self.draw_field(c);
        }
    }
}

impl Bricks {
    fn draw_levels(&self, c: &mut Canvas) {
        let a = self.at;
        c.round(a, 10.0, FIELD);
        c.frame(a, 10.0, EDGE, 1.0);
        let h = a.h / WORLDS.len() as f32;
        for (i, (name, twist)) in WORLDS.iter().enumerate() {
            let y = a.y + i as f32 * h;
            let won: usize = self.stars[i * PER_WORLD..(i + 1) * PER_WORLD].iter().sum();
            let title = format!("World {}: {name}", i + 1);
            c.text(&title, a.x + 10.0, y + h * 0.15, text(12.0, WHITE).bold());
            c.text(
                &format!("{won}/15"),
                a.right() - 22.0,
                y + h * 0.15,
                text(11.0, GOLD).right(),
            );
            c.star(a.right() - 14.0, y + h * 0.15, 5.0, GOLD, true);
            c.text(twist, a.x + 10.0, y + h * 0.33, text(10.0, MUTED));
        }
        for (i, r) in self.tiles().into_iter().enumerate() {
            let open = self.open(i);
            let here = i == self.cursor;
            c.round(r, 6.0, if here { 0xFF2A_1F55 } else { INK });
            let (edge, w) = if here { (ORANGE, 2.0) } else { (EDGE, 1.0) };
            c.frame(r, 6.0, edge, w);
            let ink = if open { WHITE } else { fade(MUTED, 0.6) };
            let t = text(10.0, ink).centre().within(r.w - 4.0);
            c.text(LEVELS[i].name, r.cx(), r.y + r.h * 0.33, t);
            if open {
                c.stars(r.cx() - 13.2, r.y + r.h * 0.7, 4.0, self.stars[i], 3, GOLD);
            } else {
                c.text("locked", r.cx(), r.y + r.h * 0.7, text(8.5, ink).centre());
            }
        }
    }

    fn draw_field(&self, c: &mut Canvas) {
        let a = self.at;
        let w = a.w;
        let at = |x: f32, y: f32| (a.x + x * w, a.y + y * w);
        c.rect(a, FIELD);
        c.save();
        c.clip(a);
        for (i, brick) in self.wall.iter().enumerate() {
            let Some((kind, hits)) = *brick else { continue };
            let (row, col) = (i / COLS, i % COLS);
            let (x, y) = at(col as f32 / COLS as f32 + self.slide(row), self.top(row));
            let r = Rect::new(x, y, w / COLS as f32, w * BRICK_H).inset(1.0);
            let fill = match kind {
                b'2' => GOLD,
                b'3' => ORANGE,
                b's' => 0xFF8C_93A8,
                b'x' => BOOM,
                _ => RAINBOW[row % 8],
            };
            c.round(r, 2.0, fill);
            c.round(
                Rect::new(r.x + 1.0, r.y + 0.8, r.w - 2.0, r.h * 0.25),
                1.0,
                fade(WHITE, 0.28),
            );
            match kind {
                b's' => c.frame(r, 2.0, 0xFFD5_D9E6, 1.0),
                b'x' => {
                    c.shape(r.inset(0.5), 2.0, 0xFFFF_E0A0, dashed(1.0, 2.5, 1.5));
                    c.star(r.cx(), r.cy(), r.h * 0.33, INK, true);
                }
                b'2' | b'3' => c.text(
                    &hits.to_string(),
                    r.cx(),
                    r.cy(),
                    text(r.h * 0.72, INK).bold().centre(),
                ),
                _ => {}
            }
        }
        for (power, x, y) in &self.capsules {
            let (_, mark, good, _) = POWERS[*power];
            let (x, y) = at(*x, *y);
            let (cw, ch) = (w * CAPSULE * 2.0, w * 0.034);
            let r = Rect::new(x - cw / 2.0, y - ch / 2.0, cw, ch);
            c.round(r, ch / 2.0, if good { TEAL } else { BOOM });
            c.text(mark, x, y, text(ch * 0.85, INK).bold().centre());
        }
        for (x, y) in &self.shots {
            let (x, y) = at(*x, *y);
            c.rect(Rect::new(x - 0.8, y, 1.6, w * 0.02), WHITE);
        }
        let pw = self.paddle_w() * w;
        let (x, y) = at(self.paddle, PADDLE_Y);
        let paddle = Rect::new(x - pw / 2.0, y, pw, w * PADDLE_H);
        let color = if self.on(Power::Narrow) { BOOM } else { TEAL };
        c.round(paddle, paddle.h / 2.0, color);
        if self.on(Power::Laser) {
            for end in [paddle.x + 3.0, paddle.right() - 3.0] {
                c.circle(end, paddle.cy(), 3.0, WHITE);
            }
        }
        for b in &self.balls {
            let (x, y) = at(b.x, b.y);
            c.circle(x, y, w * BALL * 1.6, fade(WHITE, 0.25));
            c.circle(x, y, w * BALL, WHITE);
        }
        c.restore();
        for i in 0..self.lives {
            c.heart(a.x + 12.0 + i as f32 * 15.0, a.y + 12.0, 5.5, 0xFFFF_5A8A);
        }
        let mut x = a.right() - 6.0;
        for (i, left) in self.timers.iter().enumerate() {
            if *left > 0.0 {
                let label = format!("{} {}", POWERS[i].1, left.ceil() as i32);
                let color = if POWERS[i].2 { TEAL } else { BOOM };
                c.text(&label, x, a.y + 12.0, text(11.0, color).bold().right());
                x -= 34.0;
            }
        }
        match self.stage {
            Stage::Over => {
                let title = format!("Game over: {}", self.score);
                verdict(c, a, &title, "Space for the levels", BOOM);
            }
            Stage::Cleared(stars) => {
                let last = self.level + 1 == LEVELS.len();
                let title = if last {
                    "Every wall cleared"
                } else {
                    "Wall cleared"
                };
                verdict(c, a, title, "Space goes on", GOLD);
                c.stars(a.cx() - 25.0, a.cy() - 48.0, 11.0, stars, 3, GOLD);
            }
            _ if self.balls.iter().any(|b| b.stuck.is_some()) => c.text(
                "Space lets the ball go",
                a.cx(),
                a.y + w * 0.72,
                text(12.0, MUTED).centre(),
            ),
            _ => {}
        }
        c.shape(a, 0.0, EDGE, pen(1.0));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn playing(level: usize) -> Bricks {
        let mut b = Bricks::new(Rng::new(5));
        b.play(level);
        b
    }

    #[test]
    fn levels_open_one_after_another() {
        let mut b = Bricks::new(Rng::new(5));
        b.key(Key::Right, false);
        assert_eq!(b.cursor, 0);
        b.stars[0] = 1;
        b.key(Key::Right, false);
        assert_eq!(b.cursor, 1);
        b.key(Key::Space, false);
        assert!(b.stage == Stage::Playing && b.level == 1);
    }

    #[test]
    fn a_ball_breaks_bricks_and_comes_back() {
        let mut b = playing(0);
        let whole = b.wall.iter().flatten().count();
        b.launch();
        for _ in 0..200 {
            // Keep the paddle under it.
            let x = b.balls[0].x;
            b.paddle_to(x);
            b.tick(0.02);
        }
        assert!(b.wall.iter().flatten().count() < whole);
        assert!(b.score > 0);
        assert_eq!(b.lives, 3);
    }

    #[test]
    fn losing_every_ball_costs_a_life_and_the_last_ends_it() {
        let mut b = playing(0);
        for lives in [2, 1, 0] {
            b.balls = vec![Ball {
                x: 0.9,
                y: 0.97,
                vx: 0.0,
                vy: 0.4,
                stuck: None,
            }];
            b.paddle = 0.2;
            b.tick(0.05);
            b.tick(0.05);
            b.tick(0.05);
            assert_eq!(b.lives, lives);
        }
        assert!(b.stage == Stage::Over);
        b.primary();
        assert!(b.stage == Stage::Picking);
    }

    #[test]
    fn explosions_chain_but_spare_steel() {
        let mut b = playing(0);
        b.wall = vec![None; ROWS * COLS];
        b.wall[11] = Some((b'x', 1));
        b.wall[12] = Some((b'x', 1));
        b.wall[13] = Some((b'3', 3));
        b.wall[1] = Some((b's', 1));
        b.hit(11);
        assert_eq!(b.wall.iter().flatten().count(), 1);
        assert_eq!(b.wall[1], Some((b's', 1)));
    }

    #[test]
    fn clearing_the_wall_gives_stars_and_opens_the_next() {
        let mut b = playing(0);
        b.wall = vec![None; ROWS * COLS];
        b.launch();
        b.tick(0.01);
        assert!(b.stage == Stage::Cleared(3));
        assert!(b.open(1));
        b.primary();
        assert_eq!((b.level, b.lives), (1, 3));
    }

    #[test]
    fn capsules_work_and_run_out() {
        let mut b = playing(0);
        let w = b.paddle_w();
        b.catch(0);
        assert!(b.paddle_w() > w);
        b.catch(6);
        assert!(b.paddle_w() < w, "narrow ends wide");
        b.launch();
        b.catch(1);
        assert_eq!(b.balls.len(), 3);
        for _ in 0..900 {
            b.balls[0].y = 0.7;
            b.tick(0.016);
        }
        assert_eq!(b.paddle_w(), w);
    }
}
