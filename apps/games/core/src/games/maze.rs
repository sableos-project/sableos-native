//! Ball Maze: steel balls under a clear lid, and all of them to the middle.

use super::tilt::{Brush, Lean};
use super::verdict;
use crate::canvas::{Canvas, Rect, GOLD};
use crate::game::{Bar, Extra, Game, Key};
use crate::rng::Rng;
use crate::store;
use std::f32::consts::TAU;

const LOOK: &str = "ballmaze.look";
/// The board is twelve by twelve.
const MID: f32 = 6.0;
const WALL: f32 = 0.13;
const HALF: f32 = WALL / 2.0;
const PULL: f32 = 26.0;
const DRAG: f32 = 0.8;
const BOUNCE: f32 = 0.35;
const TOP: f32 = 13.0;
/// The round board's home and its rim.
const HOME: f32 = 1.1;
const RIM: f32 = 5.4;

struct Level {
    balls: usize,
    /// The square board's cells a side, and those of the room in its middle.
    side: usize,
    room: usize,
    rings: usize,
}
const LEVELS: [Level; 4] = [
    Level {
        balls: 2,
        side: 5,
        room: 1,
        rings: 3,
    },
    Level {
        balls: 3,
        side: 7,
        room: 3,
        rings: 4,
    },
    Level {
        balls: 4,
        side: 9,
        room: 3,
        rings: 5,
    },
    Level {
        balls: 5,
        side: 11,
        room: 3,
        rings: 6,
    },
];

/// A straight wall, and a round one: radius, where it begins and how far on.
type Straight = [f32; 4];
type Round = (f32, f32, f32);

#[derive(Clone, Copy)]
enum Goal {
    Round(f32),
    /// Left, top and side.
    Square(f32, f32, f32),
}

#[derive(Clone, Copy, Default)]
struct Ball {
    x: f32,
    y: f32,
    vx: f32,
    vy: f32,
}

/// Which neighbours are open to each other.
type Ways = std::collections::HashSet<(usize, usize)>;

fn way(a: usize, b: usize) -> (usize, usize) {
    (a.min(b), a.max(b))
}

/// Joins all the cells there are into one maze, with long winding ways.
fn carve(rng: &mut Rng, start: usize, next: impl Fn(usize) -> Vec<usize>) -> Ways {
    let mut open = Ways::new();
    let mut seen = std::collections::HashSet::from([start]);
    let mut trail = vec![start];
    while let Some(at) = trail.last().copied() {
        let fresh: Vec<usize> = next(at).into_iter().filter(|n| !seen.contains(n)).collect();
        if fresh.is_empty() {
            trail.pop();
        } else {
            let to = *rng.pick(&fresh);
            seen.insert(to);
            open.insert(way(at, to));
            trail.push(to);
        }
    }
    open
}

pub struct Maze {
    rng: Rng,
    area: Rect,
    lean: Lean,
    level: usize,
    square: bool,
    wood: bool,
    straights: Vec<Straight>,
    rounds: Vec<Round>,
    balls: Vec<Ball>,
    r: f32,
    goal: Goal,
    clock: f32,
    done: bool,
    trembled: f32,
}

impl Maze {
    pub fn new(rng: Rng) -> Self {
        let look = store::number(LOOK);
        let mut game = Self {
            rng,
            area: Rect::default(),
            lean: Lean::default(),
            level: 0,
            square: look & 1 == 1,
            wood: look & 2 == 2,
            straights: Vec::new(),
            rounds: Vec::new(),
            balls: Vec::new(),
            r: 0.3,
            goal: Goal::Round(HOME),
            clock: 0.0,
            done: false,
            trembled: 0.0,
        };
        game.restart();
        game
    }

    fn square_board(&mut self) -> Vec<(f32, f32)> {
        let Level {
            balls, side, room, ..
        } = LEVELS[self.level];
        let cell = 11.0 / side as f32;
        let edge = MID - 5.5;
        let first = (side - room) / 2;
        let id = |x: usize, y: usize| y * side + x;
        let at = |i: usize| (i % side, i / side);
        let inside = |i: usize| {
            let (x, y) = at(i);
            (first..first + room).contains(&x) && (first..first + room).contains(&y)
        };
        let near = |i: usize| {
            let (x, y) = at(i);
            let mut out = Vec::new();
            if x > 0 {
                out.push(i - 1);
            }
            if x + 1 < side {
                out.push(i + 1);
            }
            if y > 0 {
                out.push(i - side);
            }
            if y + 1 < side {
                out.push(i + side);
            }
            out.retain(|n| !inside(*n));
            out
        };
        let mut open = carve(&mut self.rng, 0, near);
        // One door to the room.
        let on = first + self.rng.below(room);
        let last = first + room - 1;
        open.insert(match self.rng.below(4) {
            0 => way(id(on, first - 1), id(on, first)),
            1 => way(id(on, last + 1), id(on, last)),
            2 => way(id(first - 1, on), id(first, on)),
            _ => way(id(last + 1, on), id(last, on)),
        });
        let wall = |a: usize, b: usize| !(inside(a) && inside(b)) && !open.contains(&way(a, b));
        // Under each row and right of each column, whole runs in one piece.
        for line in 0..side - 1 {
            let place = edge + (line + 1) as f32 * cell;
            let mut from: [Option<usize>; 2] = [None, None];
            for i in 0..=side {
                let is = [
                    i < side && wall(id(i, line), id(i, line + 1)),
                    i < side && wall(id(line, i), id(line + 1, i)),
                ];
                for (k, is) in is.into_iter().enumerate() {
                    if is {
                        from[k].get_or_insert(i);
                    } else if let Some(start) = from[k].take() {
                        let (a, b) = (edge + start as f32 * cell, edge + i as f32 * cell);
                        self.straights.push(if k == 0 {
                            [a, place, b, place]
                        } else {
                            [place, a, place, b]
                        });
                    }
                }
            }
        }
        let far = edge + 11.0;
        self.straights.extend([
            [edge, edge, far, edge],
            [edge, far, far, far],
            [edge, edge, edge, far],
            [far, edge, far, far],
        ]);
        self.r = (cell * 0.28).clamp(0.22, 0.45);
        let from = edge + first as f32 * cell;
        self.goal = Goal::Square(from, from, room as f32 * cell);
        let end = side - 1;
        [(0, 0), (end, end), (end, 0), (0, end), (side / 2, 0)][..balls]
            .iter()
            .map(|(x, y)| {
                (
                    edge + (*x as f32 + 0.5) * cell,
                    edge + (*y as f32 + 0.5) * cell,
                )
            })
            .collect()
    }

    fn round_board(&mut self) -> Vec<(f32, f32)> {
        let Level { balls, rings, .. } = LEVELS[self.level];
        let wide = (RIM - HOME) / rings as f32;
        // As many cells in a ring as fit, twice as many when there is room.
        let mut count = Vec::new();
        let mut first = Vec::new();
        let mut all = 0;
        for ring in 0..rings {
            let mut n = count.last().copied().unwrap_or(6);
            let mid = HOME + (ring as f32 + 0.5) * wide;
            if ring > 0 && TAU * mid / n as f32 > 2.0 * wide {
                n *= 2;
            }
            first.push(all);
            count.push(n);
            all += n;
        }
        let near = |i: usize| {
            let ring = (0..rings).rev().find(|r| i >= first[*r]).unwrap_or(0);
            let (j, n) = (i - first[ring], count[ring]);
            let mut out = vec![first[ring] + (j + 1) % n, first[ring] + (j + n - 1) % n];
            if ring + 1 < rings {
                if count[ring + 1] == n {
                    out.push(first[ring + 1] + j);
                } else {
                    out.extend([first[ring + 1] + 2 * j, first[ring + 1] + 2 * j + 1]);
                }
            }
            if ring > 0 {
                out.push(first[ring - 1] + j * count[ring - 1] / n);
            }
            out
        };
        let open = carve(&mut self.rng, first[rings - 1], near);
        let door = self.rng.below(count[0]);
        for ring in 0..rings {
            let n = count[ring];
            let step = TAU / n as f32;
            let r = HOME + ring as f32 * wide;
            let mut from = None;
            for j in 0..=n {
                let wall = j < n
                    && if ring == 0 {
                        j != door
                    } else {
                        let inner = first[ring - 1] + j * count[ring - 1] / n;
                        !open.contains(&way(first[ring] + j, inner))
                    };
                if wall {
                    from.get_or_insert(j);
                } else if let Some(start) = from.take() {
                    let part = (start as f32 * step, (j - start) as f32 * step);
                    self.rounds.push((r, part.0, part.1));
                }
            }
            for j in 0..n {
                if !open.contains(&way(first[ring] + j, first[ring] + (j + 1) % n)) {
                    let (s, c) = ((j + 1) as f32 * step).sin_cos();
                    self.straights.push([
                        MID + r * c,
                        MID + r * s,
                        MID + (r + wide) * c,
                        MID + (r + wide) * s,
                    ]);
                }
            }
        }
        self.rounds.push((RIM + HALF, 0.0, TAU));
        self.r = (wide * 0.28).clamp(0.2, 0.4);
        self.goal = Goal::Round(HOME - HALF);
        let n = count[rings - 1];
        let turn = self.rng.below(n);
        (0..balls)
            .map(|b| {
                let j = (turn + b * n / balls) % n;
                let (s, c) = ((j as f32 + 0.5) * TAU / n as f32).sin_cos();
                let r = RIM - wide / 2.0;
                (MID + r * c, MID + r * s)
            })
            .collect()
    }

    fn home(&self, b: &Ball) -> bool {
        match self.goal {
            Goal::Round(r) => (b.x - MID).hypot(b.y - MID) < r - self.r * 0.6,
            Goal::Square(x, y, side) => {
                let m = self.r * 0.4;
                b.x > x + m && b.x < x + side - m && b.y > y + m && b.y < y + side - m
            }
        }
    }
    fn homes(&self) -> usize {
        self.balls.iter().filter(|b| self.home(b)).count()
    }

    fn off_walls(&self, b: &mut Ball) {
        let reach = self.r + HALF;
        for w in &self.straights {
            let (dx, dy) = (w[2] - w[0], w[3] - w[1]);
            let t = ((b.x - w[0]) * dx + (b.y - w[1]) * dy) / (dx * dx + dy * dy);
            let t = t.clamp(0.0, 1.0);
            push(b, w[0] + dx * t, w[1] + dy * t, reach);
        }
        for (r, from, span) in &self.rounds {
            let (dx, dy) = (b.x - MID, b.y - MID);
            let d = dx.hypot(dy);
            if (d - r).abs() >= reach || d < 1e-6 {
                continue;
            }
            if (dy.atan2(dx) - from).rem_euclid(TAU) <= *span {
                push(b, MID + dx / d * r, MID + dy / d * r, reach);
            } else {
                for end in [*from, from + span] {
                    push(b, MID + r * end.cos(), MID + r * end.sin(), reach);
                }
            }
        }
    }
    fn off_balls(&mut self) {
        let reach = self.r * 2.0;
        for i in 0..self.balls.len() {
            for j in i + 1..self.balls.len() {
                let (mut a, mut b) = (self.balls[i], self.balls[j]);
                let (dx, dy) = (b.x - a.x, b.y - a.y);
                let d = dx.hypot(dy);
                if d >= reach || d < 1e-5 {
                    continue;
                }
                let (nx, ny) = (dx / d, dy / d);
                let over = (reach - d) / 2.0;
                a.x -= nx * over;
                a.y -= ny * over;
                b.x += nx * over;
                b.y += ny * over;
                let into = (b.vx - a.vx) * nx + (b.vy - a.vy) * ny;
                if into < 0.0 {
                    let k = -(1.0 + BOUNCE) * into / 2.0;
                    a.vx -= k * nx;
                    a.vy -= k * ny;
                    b.vx += k * nx;
                    b.vy += k * ny;
                }
                self.balls[i] = a;
                self.balls[j] = b;
            }
        }
    }
    fn change(&mut self, id: u32) {
        match id {
            1 => self.square = !self.square,
            2 => self.wood = !self.wood,
            _ => {}
        }
        let look = i32::from(self.square) + 2 * i32::from(self.wood);
        store::write(LOOK, &look.to_string());
        if id != 2 {
            self.restart();
        }
    }
    fn key_of_best(&self) -> String {
        format!("ballmaze.best{}", self.level)
    }
}

fn push(b: &mut Ball, x: f32, y: f32, reach: f32) {
    let (dx, dy) = (b.x - x, b.y - y);
    let d = dx.hypot(dy);
    if d >= reach {
        return;
    }
    let (nx, ny) = if d < 1e-6 {
        (0.0, -1.0)
    } else {
        (dx / d, dy / d)
    };
    b.x += nx * (reach - d);
    b.y += ny * (reach - d);
    let into = b.vx * nx + b.vy * ny;
    if into < 0.0 {
        b.vx -= (1.0 + BOUNCE) * into * nx;
        b.vy -= (1.0 + BOUNCE) * into * ny;
    }
}

impl Game for Maze {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: format!("{} of {} home", self.homes(), self.balls.len()),
            note: format!("{:.0} s", self.clock),
        })
    }
    fn place(&mut self, area: Rect) {
        self.area = area;
    }
    fn option(&mut self, value: usize) {
        self.level = value.min(LEVELS.len() - 1);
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
        let dt = dt.min(0.05);
        self.clock += dt;
        let (gx, gy) = self.lean.now();
        let fastest = self
            .balls
            .iter()
            .map(|b| b.vx.abs() + b.vy.abs())
            .fold(0.0, f32::max);
        // Never so far in one step that a ball could get through a wall.
        let steps = ((fastest + PULL * dt) * dt / (self.r * 0.6))
            .ceil()
            .clamp(1.0, 8.0);
        let h = dt / steps;
        for _ in 0..steps as u32 {
            for i in 0..self.balls.len() {
                let mut b = self.balls[i];
                b.vx = (b.vx + gx * PULL * h) * (1.0 - DRAG * h);
                b.vy = (b.vy + gy * PULL * h) * (1.0 - DRAG * h);
                let speed = b.vx.hypot(b.vy);
                if speed > TOP {
                    b.vx *= TOP / speed;
                    b.vy *= TOP / speed;
                }
                b.x += b.vx * h;
                b.y += b.vy * h;
                self.off_walls(&mut b);
                self.balls[i] = b;
            }
            self.off_balls();
            for i in 0..self.balls.len() {
                let mut b = self.balls[i];
                self.off_walls(&mut b);
                self.balls[i] = b;
            }
        }
        if self.homes() == self.balls.len() {
            self.done = true;
            self.trembled = 0.6;
            let took = (self.clock * 10.0) as i64;
            let key = self.key_of_best();
            let best = store::number(&key);
            if best == 0 || took < best {
                store::write(&key, &took.to_string());
            }
        }
    }
    fn restart(&mut self) {
        self.straights.clear();
        self.rounds.clear();
        let starts = if self.square {
            self.square_board()
        } else {
            self.round_board()
        };
        self.balls = starts
            .into_iter()
            .map(|(x, y)| Ball {
                x,
                y,
                ..Ball::default()
            })
            .collect();
        self.clock = 0.0;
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
            Key::Char('B') if !again => self.change(1),
            Key::Char('F') if !again => self.change(2),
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
        vec![
            (
                if self.square {
                    "Round board"
                } else {
                    "Square board"
                },
                1,
            ),
            (if self.wood { "Plastic" } else { "Wood" }, 2),
        ]
    }
    fn act(&mut self, id: u32) {
        self.change(id);
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.trembled)
    }

    fn draw(&self, c: &mut Canvas) {
        let board = super::tilt::Stage::new(self.area.square());
        board.on(c, |b| self.scene(b));
        // The dial goes beside the board, or under it.
        let side = super::tilt::Stage::new(self.area);
        side.on(c, |b| b.lean(self.lean.now()));
        if self.done {
            let title = format!("All home in {:.1} s", self.clock);
            let best = store::number(&self.key_of_best()) as f32 / 10.0;
            let note = if best > 0.0 && best < self.clock - 0.1 {
                format!("Best {best:.1} s. Space makes a new maze")
            } else {
                "Space makes a new maze".into()
            };
            verdict(c, self.area, &title, &note, GOLD);
        }
    }
}

impl Maze {
    fn scene(&self, b: &mut Brush) {
        // Blue plastic with a red home, like the toy, or dark wood and brass.
        let (wall, home, goal, shadow) = if self.wood {
            (0xFF5B_3416, 0xFF4A_2A10, 0xFFE2_B26A, 0xFF8A_5A2E)
        } else {
            (0xFF2F_5DB8, 0xFFD8_414C, 0xFFF3_D5D8, 0xFFB9_C0C6)
        };
        let (name, at) = match (self.wood, self.square) {
            (false, false) => ("maze_plastic_round.png", 0.4),
            (false, true) => ("maze_plastic_square.png", 0.3),
            (true, false) => ("maze_wood_round.png", 0.4),
            (true, true) => ("maze_wood_square.png", 0.3),
        };
        let side = 12.0 - at * 2.0;
        b.image(name, Rect::new(at, at, side, side));
        match self.goal {
            Goal::Round(r) => b.circle(MID, MID, r, goal),
            Goal::Square(x, y, side) => b.rect(x, y, side, side, goal),
        }
        for (r, from, span) in &self.rounds {
            if *r < RIM {
                let color = if *r < HOME + 0.01 { home } else { wall };
                b.arc(MID, MID, *r, (*from, *span), WALL + 0.03, color);
            }
        }
        for w in &self.straights {
            // The square board's own picture has the plastic frame.
            let out = |v: f32| !(0.6..11.4).contains(&v);
            let frame = (w[0] == w[2] && out(w[0])) || (w[1] == w[3] && out(w[1]));
            if !(self.square && frame) || self.wood {
                b.line((w[0], w[1]), (w[2], w[3]), WALL, wall);
            }
        }
        let r = self.r;
        for ball in &self.balls {
            let (x, y) = (ball.x, ball.y);
            b.circle(x + r * 0.25, y + r * 0.3, r, shadow);
            b.circle(x, y, r, 0xFF7E_878E);
            b.circle(x - r * 0.18, y - r * 0.2, r * 0.72, 0xFFAE_B7BE);
            b.circle(x - r * 0.35, y - r * 0.38, r * 0.28, 0xFFF4_F7F9);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Whether a ball could pass from one place to another in a straight line.
    fn clear(g: &Maze, a: (f32, f32), b: (f32, f32)) -> bool {
        (0..=8).all(|i| {
            let t = i as f32 / 8.0;
            let at = Ball {
                x: a.0 + (b.0 - a.0) * t,
                y: a.1 + (b.1 - a.1) * t,
                ..Ball::default()
            };
            let mut moved = at;
            g.off_walls(&mut moved);
            (moved.x - at.x).hypot(moved.y - at.y) < 1e-4
        })
    }

    /// Every ball has a way home: found on a fine grid, with a ball's width.
    #[test]
    fn every_maze_can_be_done() {
        const N: usize = 121;
        let at = |i: usize| ((i % N) as f32 * 0.1, (i / N) as f32 * 0.1);
        for seed in 0..6 {
            for (level, plan) in LEVELS.iter().enumerate() {
                for square in [false, true] {
                    let mut g = Maze::new(Rng::new(seed));
                    g.square = square;
                    g.option(level);
                    assert_eq!(g.balls.len(), plan.balls);
                    let mut seen = vec![false; N * N];
                    let start = 60 * N + 60;
                    seen[start] = true;
                    let mut todo = vec![start];
                    while let Some(i) = todo.pop() {
                        for next in [i - 1, i + 1, i - N, i + N] {
                            let (x, y) = at(next);
                            let on = (0.3..11.7).contains(&x) && (0.3..11.7).contains(&y);
                            if on && !seen[next] && clear(&g, at(i), at(next)) {
                                seen[next] = true;
                                todo.push(next);
                            }
                        }
                    }
                    for b in &g.balls {
                        let near = (0..N * N).any(|i| {
                            let (x, y) = at(i);
                            seen[i] && (x - b.x).hypot(y - b.y) < 0.2
                        });
                        assert!(near, "seed {seed} level {level} square {square}");
                    }
                }
            }
        }
    }

    #[test]
    fn no_ball_gets_through_a_wall() {
        for square in [false, true] {
            let mut g = Maze::new(Rng::new(5));
            g.square = square;
            g.option(3);
            let mut rng = Rng::new(7);
            for i in 0..6000 {
                if i % 20 == 0 {
                    g.tilt(rng.range(-0.5, 0.5), rng.range(-0.5, 0.5));
                }
                g.tick(0.016);
                g.done = false;
                for b in &g.balls {
                    let out = if square {
                        (b.x - MID).abs().max((b.y - MID).abs())
                    } else {
                        (b.x - MID).hypot(b.y - MID)
                    };
                    assert!(out < 5.5, "a ball at {} {}", b.x, b.y);
                    assert!(b.vx.hypot(b.vy) < 40.0);
                }
            }
        }
    }

    #[test]
    fn all_of_them_home_at_once_wins() {
        let mut g = Maze::new(Rng::new(5));
        g.balls = vec![Ball {
            x: MID,
            y: MID,
            ..Ball::default()
        }];
        g.tick(0.016);
        assert!(g.done);
    }
}
