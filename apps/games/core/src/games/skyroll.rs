//! Sky Roll: a ball on platforms in the sky, eight levels.

use super::tilt::{Brush, Lean, Stage};
use super::verdict;
use crate::canvas::{Canvas, Rect, WHITE};
use crate::game::{Bar, Game, Key};
use crate::store;
use std::f32::consts::{PI, TAU};

const BEST: &str = "skyroll.best";
const R: f32 = 0.45;
const PULL: f32 = 14.0;
const DRAG: f32 = 0.55;
const TOP: f32 = 11.0;
const BALLS: u32 = 4;
const FALL: f32 = 0.8;
const ACCENT: u32 = 0xFF7F_E3FF;

type Box4 = [f32; 4];

struct Level {
    name: &'static str,
    time: f32,
    floors: &'static [Box4],
    /// Floors with a wind over them, and which way it blows.
    winds: &'static [(Box4, f32, f32)],
    rails: &'static [Box4],
    /// Platforms that go so far and back, in so many seconds.
    lifts: &'static [(Box4, f32, f32, f32)],
    gems: &'static [(f32, f32)],
    goal: Box4,
    /// The way through, for the test.
    #[cfg(test)]
    route: &'static [(f32, f32)],
}

macro_rules! level {
    ($name:literal, $time:literal, floors $floors:expr, gems $gems:expr, goal $goal:expr,
     route $route:expr $(, winds $winds:expr)? $(, rails $rails:expr)? $(, lifts $lifts:expr)?) => {
        Level {
            name: $name,
            time: $time,
            floors: &$floors,
            gems: &$gems,
            goal: $goal,
            #[cfg(test)]
            route: &$route,
            winds: level!(@ $(&$winds)?),
            rails: level!(@ $(&$rails)?),
            lifts: level!(@ $(&$lifts)?),
        }
    };
    (@) => { &[] };
    (@ $list:expr) => { $list };
}

static LEVELS: [Level; 8] = [
    level!("First steps", 45.0,
        floors [[-2.0, -20.0, 4.0, 22.0]],
        gems [(0.0, -6.0), (-1.0, -10.0), (1.0, -14.0)],
        goal [-2.0, -20.0, 4.0, 2.0],
        route [(0.0, -19.0)]),
    level!("Corners", 50.0,
        floors [[-1.5, -10.0, 3.0, 12.0], [-1.5, -13.0, 12.0, 3.0], [7.5, -25.0, 3.0, 12.0]],
        gems [(0.0, -6.0), (4.5, -11.5), (9.0, -18.0)],
        goal [7.5, -25.0, 3.0, 2.0],
        route [(0.0, -11.5), (9.0, -11.5), (9.0, -24.0)]),
    level!("Bridge", 50.0,
        floors [[-3.0, -6.0, 6.0, 8.0], [-0.7, -16.0, 1.4, 10.5], [-3.0, -24.0, 6.0, 8.0]],
        gems [(0.0, -9.0), (0.0, -13.0), (-2.0, -20.0), (2.0, -20.0)],
        goal [-1.5, -24.0, 3.0, 2.0],
        route [(0.0, -5.0), (0.0, -17.0), (0.0, -23.0)]),
    level!("Zigzag", 55.0,
        floors [[-1.0, -6.0, 2.0, 8.0], [-1.0, -8.0, 8.0, 2.0], [5.0, -14.0, 2.0, 8.0],
            [-3.0, -16.0, 10.0, 2.0], [-3.0, -24.0, 2.0, 8.0]],
        gems [(3.0, -7.0), (6.0, -11.0), (2.0, -15.0), (-2.0, -20.0)],
        goal [-3.0, -24.0, 2.0, 2.0],
        route [(0.0, -7.0), (6.0, -7.0), (6.0, -15.0), (-2.0, -15.0), (-2.0, -23.0)]),
    level!("Windy slopes", 55.0,
        floors [[-2.0, -30.0, 4.0, 32.0]],
        gems [(-1.2, -8.0), (1.2, -16.0), (-1.2, -24.5)],
        goal [-2.0, -30.0, 4.0, 2.0],
        route [(0.0, -29.0)],
        winds [([-2.0, -10.0, 4.0, 4.0], 5.0, 0.0), ([-2.0, -18.0, 4.0, 4.0], -5.0, 0.0),
            ([-2.0, -26.0, 4.0, 3.0], 6.0, 0.0)]),
    level!("Lifts", 60.0,
        floors [[-3.0, -4.0, 6.0, 6.0], [-3.0, -20.0, 6.0, 6.0], [13.0, -22.0, 6.0, 8.0]],
        gems [(0.0, -10.0), (0.0, -17.0), (16.0, -18.0)],
        goal [13.0, -22.0, 6.0, 2.0],
        route [],
        lifts [([-1.5, -6.0, 3.0, 2.0], 0.0, -8.0, 5.0), ([3.0, -18.0, 2.0, 2.0], 8.0, 0.0, 5.0)]),
    level!("Rail run", 60.0,
        floors [[-6.0, -14.0, 12.0, 16.0]],
        gems [(4.5, -6.0), (-4.5, -10.0), (4.5, -13.0)],
        goal [-2.0, -14.0, 4.0, 1.6],
        route [(4.5, -2.0), (4.5, -6.0), (-4.5, -6.0), (-4.5, -10.0), (4.5, -10.0), (4.5, -13.0),
            (0.0, -13.2)],
        rails [[-6.0, -4.2, 9.0, 0.4], [-3.0, -8.2, 9.0, 0.4], [-6.0, -12.2, 9.0, 0.4]]),
    level!("Tightrope", 70.0,
        floors [[-1.0, -2.0, 2.0, 4.0], [-0.6, -8.0, 1.2, 6.0], [-0.6, -9.2, 8.0, 1.2],
            [6.2, -18.0, 1.2, 9.0], [-4.0, -19.2, 11.4, 1.2], [-4.0, -26.0, 1.2, 7.0],
            [-5.0, -29.0, 3.2, 3.0]],
        gems [(3.4, -8.6), (6.8, -13.0), (2.0, -18.6), (-3.4, -23.0)],
        goal [-5.0, -29.0, 3.2, 1.6],
        route [(0.0, -8.6), (6.8, -8.6), (6.8, -18.6), (-3.4, -18.6), (-3.4, -28.0)],
        winds [([1.0, -19.2, 4.0, 1.2], 0.0, 2.5)]),
];

/// Where a lift is at a time; it waits a moment at each end.
fn lift_at(lift: &(Box4, f32, f32, f32), time: f32) -> (f32, f32) {
    let (at, dx, dy, takes) = lift;
    let k = (0.5 - 0.65 * (TAU * time / takes).cos()).clamp(0.0, 1.0);
    (at[0] + dx * k, at[1] + dy * k)
}

fn inside(x: f32, y: f32, on: Box4, grace: f32) -> bool {
    x >= on[0] - grace
        && x <= on[0] + on[2] + grace
        && y >= on[1] - grace
        && y <= on[1] + on[3] + grace
}

/// What the ball is on.
enum Ground {
    Floor,
    Wind(f32, f32),
    Lift(usize),
    Sky,
}

#[derive(Clone, Copy, PartialEq)]
enum Now {
    Rolling,
    /// Since it went over the edge.
    Falling(f32),
    /// Until the next level.
    Home(f32),
    Over,
}

pub struct SkyRoll {
    stage: Stage,
    lean: Lean,
    level: usize,
    now: Now,
    x: f32,
    y: f32,
    vx: f32,
    vy: f32,
    /// How far it has turned each way.
    turned: (f32, f32),
    left: f32,
    time: f32,
    balls: u32,
    score: i64,
    best: i64,
    got: Vec<bool>,
    ended: String,
    trembled: f32,
}

impl Default for SkyRoll {
    fn default() -> Self {
        let mut game = Self {
            stage: Stage::default(),
            lean: Lean::default(),
            level: 0,
            now: Now::Rolling,
            x: 0.0,
            y: 0.0,
            vx: 0.0,
            vy: 0.0,
            turned: (0.0, 0.0),
            left: 0.0,
            time: 0.0,
            balls: BALLS,
            score: 0,
            best: store::number(BEST),
            got: Vec::new(),
            ended: String::new(),
            trembled: 0.0,
        };
        game.restart();
        game
    }
}

impl SkyRoll {
    fn plan(&self) -> &'static Level {
        &LEVELS[self.level]
    }
    /// The gems already picked up stay so after a lost ball.
    fn start(&mut self, level: usize) {
        if level != self.level || self.got.is_empty() {
            self.got = vec![false; LEVELS[level].gems.len()];
        }
        self.level = level;
        self.time = 0.0;
        (self.x, self.y, self.vx, self.vy) = (0.0, 0.0, 0.0, 0.0);
        self.turned = (0.0, 0.0);
        self.left = self.plan().time;
        self.now = Now::Rolling;
    }
    fn ground(&self) -> Ground {
        let plan = self.plan();
        for (i, lift) in plan.lifts.iter().enumerate() {
            let (x, y) = lift_at(lift, self.time);
            if inside(self.x, self.y, [x, y, lift.0[2], lift.0[3]], 0.05) {
                return Ground::Lift(i);
            }
        }
        for (on, dx, dy) in plan.winds {
            if inside(self.x, self.y, *on, 0.0) {
                return Ground::Wind(*dx, *dy);
            }
        }
        if plan.floors.iter().any(|f| inside(self.x, self.y, *f, 0.05)) {
            Ground::Floor
        } else {
            Ground::Sky
        }
    }
    fn end(&mut self, title: String) {
        self.now = Now::Over;
        self.ended = title;
        self.best = store::best(BEST, self.score);
    }
    fn lose(&mut self, why: &str) {
        self.balls -= 1;
        if self.balls == 0 {
            self.end(format!("{why} on level {}", self.level + 1));
        } else {
            self.start(self.level);
        }
    }
    fn against(&mut self, rail: Box4) {
        let near = (
            self.x.clamp(rail[0], rail[0] + rail[2]),
            self.y.clamp(rail[1], rail[1] + rail[3]),
        );
        let (dx, dy) = (self.x - near.0, self.y - near.1);
        let d = dx.hypot(dy);
        if d >= R {
            return;
        }
        let (nx, ny) = if d < 1e-6 {
            (0.0, 1.0)
        } else {
            (dx / d, dy / d)
        };
        self.x += nx * (R - d);
        self.y += ny * (R - d);
        let into = self.vx * nx + self.vy * ny;
        if into < 0.0 {
            self.vx -= 1.4 * into * nx;
            self.vy -= 1.4 * into * ny;
        }
    }
    fn roll(&mut self, h: f32) {
        let (lx, ly) = self.lean.now();
        let (mut ax, mut ay) = (lx * PULL, ly * PULL);
        let ground = self.ground();
        if let Ground::Wind(dx, dy) = ground {
            ax += dx;
            ay += dy;
        }
        self.vx = (self.vx + ax * h) * (1.0 - DRAG * h);
        self.vy = (self.vy + ay * h) * (1.0 - DRAG * h);
        let speed = self.vx.hypot(self.vy);
        if speed > TOP {
            self.vx *= TOP / speed;
            self.vy *= TOP / speed;
        }
        if let Ground::Lift(i) = ground {
            // It goes along with what it lies on.
            let lift = &self.plan().lifts[i];
            let (was, is) = (lift_at(lift, self.time), lift_at(lift, self.time + h));
            self.x += is.0 - was.0;
            self.y += is.1 - was.1;
        }
        self.x += self.vx * h;
        self.y += self.vy * h;
        self.turned.0 += self.vx * h / R;
        self.turned.1 += self.vy * h / R;
        for rail in self.plan().rails {
            self.against(*rail);
        }
    }
}

impl Game for SkyRoll {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: format!(
                "{}/{}  {} s",
                self.level + 1,
                LEVELS.len(),
                self.left.max(0.0).ceil()
            ),
            note: format!("{} balls  {} pts", self.balls, self.score),
        })
    }
    fn place(&mut self, area: Rect) {
        self.stage = Stage::new(area);
    }
    fn live(&self) -> bool {
        self.now != Now::Over
    }
    fn tick(&mut self, dt: f32) {
        self.lean.tick(dt);
        let dt = dt.min(0.05);
        match self.now {
            Now::Over => {}
            Now::Home(left) if left > dt => {
                self.time += dt;
                self.now = Now::Home(left - dt);
            }
            Now::Home(_) if self.level + 1 == LEVELS.len() => self.end("All eight levels!".into()),
            Now::Home(_) => {
                self.got.clear();
                self.start(self.level + 1);
            }
            Now::Falling(since) if since < FALL => {
                self.time += dt;
                self.x += self.vx * dt * 0.5;
                self.y += self.vy * dt * 0.5;
                self.now = Now::Falling(since + dt);
            }
            Now::Falling(_) => self.lose("Out of balls"),
            Now::Rolling => {
                self.left -= dt;
                if self.left <= 0.0 {
                    return self.lose("Out of time");
                }
                for _ in 0..2 {
                    self.roll(dt / 2.0);
                    self.time += dt / 2.0;
                }
                for (i, (x, y)) in self.plan().gems.iter().enumerate() {
                    if !self.got[i] && (self.x - x).hypot(self.y - y) < R + 0.3 {
                        self.got[i] = true;
                        self.score += 10;
                        self.trembled = 0.2;
                    }
                }
                if matches!(self.ground(), Ground::Sky) {
                    self.now = Now::Falling(0.0);
                    self.trembled = 0.8;
                } else if inside(self.x, self.y, self.plan().goal, 0.0) {
                    self.score += self.left as i64 * 2;
                    self.now = Now::Home(1.5);
                }
            }
        }
    }
    fn restart(&mut self) {
        self.balls = BALLS;
        self.score = 0;
        self.got.clear();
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
            Key::Space | Key::Enter if !again => {
                if self.now == Now::Over {
                    self.restart();
                }
            }
            Key::Char('R') if !again && self.now == Now::Rolling => self.start(self.level),
            _ => return false,
        }
        true
    }
    fn key_up(&mut self, key: Key) {
        self.lean.key_up(key);
    }
    fn tap(&mut self, _x: f32, _y: f32) {
        if self.now == Now::Over {
            self.restart();
        }
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.trembled)
    }

    fn draw(&self, c: &mut Canvas) {
        self.stage.on(c, |b| self.scene(b));
        if self.now == Now::Over {
            let note = format!(
                "{} points, best {}. Space plays again",
                self.score,
                self.best.max(self.score)
            );
            verdict(c, self.stage.area, &self.ended, &note, ACCENT);
        }
    }
}

/// Clouds at two depths: place, width, picture and how fast they go by.
const CLOUDS: [(f32, f32, f32, usize, f32); 5] = [
    (1.0, 1.5, 3.2, 0, 0.15),
    (9.0, 0.5, 2.6, 1, 0.15),
    (6.0, 8.0, 3.6, 2, 0.15),
    (2.0, 6.0, 4.4, 1, 0.45),
    (11.0, 11.0, 5.0, 0, 0.45),
];
const STONES: [&str; 3] = ["sky_stone_0.png", "sky_stone_1.png", "sky_stone_2.png"];

impl SkyRoll {
    fn scene(&self, b: &mut Brush) {
        let (w, h) = (self.stage.w, self.stage.h);
        let ox = self.x + self.vx * 0.25 - w / 2.0;
        let oy = self.y + self.vy * 0.25 - h / 2.0 + 1.5;
        b.image("sky_sky.png", Rect::new(0.0, 0.0, w, h));
        for (x, y, size, which, depth) in CLOUDS {
            let cx = (x - ox * depth).rem_euclid(w + size + 2.0) - size - 1.0;
            let cy = (y - oy * depth).rem_euclid(h + size + 2.0) - size / 2.0 - 1.0;
            let name = ["sky_cloud_0.png", "sky_cloud_1.png", "sky_cloud_2.png"][which];
            b.image(name, Rect::new(cx, cy, size, size / 2.0));
        }
        // The far ones first, so that the near ones cover the rock under them.
        let plan = self.plan();
        let mut all: Vec<(Box4, bool)> = plan.floors.iter().map(|f| (*f, false)).collect();
        for lift in plan.lifts {
            let (x, y) = lift_at(lift, self.time);
            all.push(([x, y, lift.0[2], lift.0[3]], true));
        }
        all.sort_by(|a, b| (a.0[1] + a.0[3]).total_cmp(&(b.0[1] + b.0[3])));
        for (on, lift) in all {
            self.platform(b, (ox, oy), on, lift);
        }
        for (on, dx, dy) in plan.winds {
            self.wind(b, (ox, oy), *on, (*dx, *dy));
        }
        for r in plan.rails {
            b.rect(r[0] - ox + 0.08, r[1] - oy + 0.22, r[2], r[3], 0x4400_0000);
            b.image("sky_rail.png", Rect::new(r[0] - ox, r[1] - oy, r[2], r[3]));
        }
        let [gx, gy, gw, gh] = plan.goal;
        let (gx, gy) = (gx - ox, gy - oy);
        b.image("sky_goal.png", Rect::new(gx, gy, gw, gh));
        let ring = gw.min(gh) * 0.9 * (1.0 + (self.time * 4.0).sin() * 0.08);
        let r = Rect::new(gx + (gw - ring) / 2.0, gy + (gh - ring) / 2.0, ring, ring);
        b.turned("sky_ring.png", r, self.time * 60.0 % 360.0);
        b.text("GOAL", gx + gw / 2.0, gy - 0.4, 0.55, WHITE);
        for (i, (x, y)) in plan.gems.iter().enumerate() {
            if !self.got[i] {
                self.gem(b, i as f32, x - ox, y - oy);
            }
        }
        self.ball(b, self.x - ox, self.y - oy);
        match self.now {
            Now::Home(_) => b.banner("Goal!", h * 0.3),
            Now::Rolling if self.left > plan.time - 1.5 => b.banner(plan.name, h * 0.25),
            _ => {}
        }
        b.lean(self.lean.now());
    }
    fn platform(&self, b: &mut Brush, (ox, oy): (f32, f32), on: Box4, lift: bool) {
        let [x, y, w, h] = on;
        let (vw, vh) = (self.stage.w, self.stage.h);
        if x + w < ox - 1.0 || x > ox + vw + 1.0 || y + h + 3.4 < oy - 1.0 || y > oy + vh + 1.0 {
            return;
        }
        if lift {
            b.rect(x - ox, y + h - oy, w, 0.22, 0xFF4F_6B86);
            b.rect(x - ox + 0.15, y + h - oy + 0.22, w - 0.3, 0.12, 0x997F_E3FF);
        } else {
            let rock =
                ["sky_rock_0.png", "sky_rock_1.png"][((x + y) as i32).rem_euclid(2) as usize];
            let deep = (0.9 + w * 0.4).min(3.4);
            b.image(rock, Rect::new(x - ox, y + h - oy - 0.05, w, deep));
        }
        // Whole tiles that stretch a little to fit, and only those in view.
        let (nx, ny) = (w.round().max(1.0), h.round().max(1.0));
        let (tw, th) = (w / nx, h / ny);
        let from = |o: f32, at: f32, t: f32| ((o - 1.0 - at) / t).floor().max(0.0) as i32;
        let to = |o: f32, at: f32, t: f32, n: f32, view: f32| {
            ((o + view + 1.0 - at) / t).floor().min(n - 1.0) as i32
        };
        for j in from(oy, y, th)..=to(oy, y, th, ny, vh) {
            for i in from(ox, x, tw)..=to(ox, x, tw, nx, vw) {
                let name = if lift {
                    "sky_lift.png"
                } else {
                    let mix = i * 7 + j * 13 + x as i32 * 3 + y as i32;
                    STONES[mix.rem_euclid(3) as usize]
                };
                let left = x + i as f32 * tw - ox;
                let top = y + j as f32 * th - oy;
                b.image(name, Rect::new(left, top, tw + 0.02, th + 0.02));
            }
        }
    }
    /// A green tint, and arrowheads that drift the way it blows.
    fn wind(&self, b: &mut Brush, (ox, oy): (f32, f32), on: Box4, blows: (f32, f32)) {
        let [x, y, w, h] = on;
        b.rect(x - ox, y - oy, w, h, 0x553F_BF6A);
        let n = blows.0.hypot(blows.1).max(0.01);
        let (dx, dy) = (blows.0 / n, blows.1 / n);
        let (span, across) = if dx.abs() > 0.0 { (w, h) } else { (h, w) };
        let shift = (self.time * 1.2) % 1.0;
        for k in 0..4 {
            let f = ((k as f32 + shift) / 4.0 - 0.5) * span;
            for row in -1..=1 {
                let g = row as f32 * across / 3.2;
                let cx = x + w / 2.0 + dx * f + dy * g - ox;
                let cy = y + h / 2.0 + dy * f + dx * g - oy;
                let a = 0.28;
                let head = [
                    (cx + dx * a, cy + dy * a),
                    (cx - dx * a + dy * a, cy - dy * a - dx * a),
                    (cx - dx * 0.16, cy - dy * 0.16),
                    (cx - dx * a - dy * a, cy - dy * a + dx * a),
                ];
                b.poly(&head, 0xAAFF_FFFF);
            }
        }
    }
    fn gem(&self, b: &mut Brush, i: f32, x: f32, y: f32) {
        let bob = (self.time * 3.0 + i).sin() * 0.08;
        b.image("sky_shadow.png", Rect::new(x - 0.2, y - 0.05, 0.4, 0.4));
        let r = Rect::new(x - 0.32, y - 0.42 + bob, 0.64, 0.64);
        b.turned("sky_gem.png", r, (self.time * 40.0 + i * 50.0) % 360.0);
        let twinkle = (self.time * 1.5 + i * 0.37) % 1.0;
        if twinkle < 0.3 {
            let z = (twinkle / 0.3 * PI).sin() * 0.45;
            let r = Rect::new(x - 0.05 - z / 2.0, y - 0.3 + bob - z / 2.0, z, z);
            b.image("sky_sparkle.png", r);
        }
    }
    fn ball(&self, b: &mut Brush, x: f32, y: f32) {
        let scale = if let Now::Falling(since) = self.now {
            (1.0 - since / FALL).max(0.05)
        } else {
            let r = Rect::new(x - R * 1.1 + 0.12, y - R * 0.9 + 0.22, R * 2.4, R * 2.2);
            b.image("sky_shadow.png", r);
            1.0
        };
        let r = R * scale;
        let on = Rect::new(x - r, y - r, r * 2.0, r * 2.0);
        b.image("sky_ball.png", on);
        // A white spot and a dark one, opposite, turn as it rolls.
        let (tx, ty) = self.turned;
        let front = tx.cos() * ty.cos();
        let (sx, sy) = (tx.sin() * r * 0.62, ty.sin() * r * 0.62);
        let size = 0.15 * scale * (0.45 + 0.55 * front.abs());
        if front > 0.0 {
            b.circle(x + sx, y + sy, size, 0xE6FF_FFFF);
        } else {
            b.circle(x - sx, y - sy, size, 0xE61E_2A44);
        }
        b.image("sky_shine.png", on);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DT: f32 = 1.0 / 60.0;

    /// Leans towards a place, and against the speed it already has.
    fn towards(g: &mut SkyRoll, x: f32, y: f32) {
        let wind = match g.ground() {
            Ground::Wind(dx, dy) => (dx / PULL, dy / PULL),
            _ => (0.0, 0.0),
        };
        let one = |to: f32, v: f32, wind: f32| {
            let want = (to * 1.3).clamp(-3.0, 3.0);
            ((want - v) * 0.6 - wind).clamp(-1.0, 1.0)
        };
        let (dx, dy) = (x - g.x, y - g.y);
        // No wait for the sensor here.
        g.lean.set(one(dx, g.vx, wind.0), one(dy, g.vy, wind.1));
        g.tick(DT);
    }

    #[test]
    fn every_level_can_be_finished() {
        for (i, plan) in LEVELS.iter().enumerate() {
            let mut g = SkyRoll::default();
            g.start(i);
            let mut at = 0;
            for _ in 0..60 * 100 {
                if !matches!(g.now, Now::Rolling) {
                    break;
                }
                let to = if plan.route.is_empty() {
                    lifts(&g)
                } else {
                    plan.route[at]
                };
                if (g.x - to.0).hypot(g.y - to.1) < 0.35 && at + 1 < plan.route.len() {
                    at += 1;
                }
                towards(&mut g, to.0, to.1);
            }
            assert!(
                matches!(g.now, Now::Home(_)),
                "{} at {} {} with {} s left",
                plan.name,
                g.x,
                g.y,
                g.left
            );
        }
    }

    /// The way over the lifts: wait for each, ride in its middle, get off.
    fn lifts(g: &SkyRoll) -> (f32, f32) {
        let lifts = g.plan().lifts;
        let on = |i: usize| {
            let (x, y) = lift_at(&lifts[i], g.time);
            (x, y, x + lifts[i].0[2] / 2.0, y + lifts[i].0[3] / 2.0)
        };
        match g.ground() {
            Ground::Lift(0) => {
                let (_, top, x, y) = on(0);
                if top < -13.8 {
                    (0.0, -17.0)
                } else {
                    (x, y)
                }
            }
            Ground::Lift(_) => {
                let (left, _, x, y) = on(1);
                if left > 10.8 {
                    (15.0, -17.0)
                } else {
                    (x, y)
                }
            }
            _ if g.x > 10.0 => (16.0, -21.0),
            _ if g.y < -13.0 => {
                let (left, _, x, y) = on(1);
                if left < 3.1 && g.x > 1.5 {
                    (x, y)
                } else {
                    (2.2, -17.0)
                }
            }
            _ => {
                let (_, top, x, y) = on(0);
                if top > -6.1 && g.y < -2.0 {
                    (x, y)
                } else {
                    (0.0, -3.0)
                }
            }
        }
    }

    #[test]
    fn a_ball_over_the_edge_is_lost_and_its_gems_are_kept() {
        let mut g = SkyRoll::default();
        g.got[0] = true;
        g.x = 2.5;
        g.tick(DT);
        assert!(matches!(g.now, Now::Falling(_)));
        for _ in 0..60 {
            g.tick(DT);
        }
        assert_eq!((g.balls, g.now == Now::Rolling), (BALLS - 1, true));
        assert!(g.got[0]);
        for _ in 0..3 {
            g.lose("Out of balls");
        }
        assert!(g.now == Now::Over);
    }
}
