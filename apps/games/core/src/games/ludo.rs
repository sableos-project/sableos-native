//! Ludo for four colours, with one roll to bring a token out: a six.

use super::boards::{act, die, names, said, token, Die, Room, COLORS, JUMP, PICK, STEP, THINK};
use crate::canvas::{fade, pen, text, Canvas, Color, Rect, BLACK, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;
use crate::store;

const KEEP: &str = "ludo";
const ACCENT: Color = 0xFFFF_5A6A;
const PAPER: Color = 0xFFFB_F7EC;
const LINE: Color = 0xFFCB_BFA6;
const INK: Color = 0xFF3A_3326;

/// How far a token is: in its yard, round the track, up its own column, home.
const YARD: i32 = -1;
const LAST_TRACK: i32 = 50;
const HOME: i32 = 56;
const TRACK: i32 = 52;

/// The track's squares on the 15 by 15 board, (row, column), from red's start.
#[rustfmt::skip]
const PATH: [(i32, i32); 52] = [
    (6, 1), (6, 2), (6, 3), (6, 4), (6, 5), (5, 6), (4, 6), (3, 6), (2, 6), (1, 6), (0, 6), (0, 7), (0, 8),
    (1, 8), (2, 8), (3, 8), (4, 8), (5, 8), (6, 9), (6, 10), (6, 11), (6, 12), (6, 13), (6, 14), (7, 14), (8, 14),
    (8, 13), (8, 12), (8, 11), (8, 10), (8, 9), (9, 8), (10, 8), (11, 8), (12, 8), (13, 8), (14, 8), (14, 7), (14, 6),
    (13, 6), (12, 6), (11, 6), (10, 6), (9, 6), (8, 5), (8, 4), (8, 3), (8, 2), (8, 1), (8, 0), (7, 0), (6, 0),
];
/// Each colour's corner: its top row and left column.
const YARDS: [(i32, i32); 4] = [(0, 0), (0, 9), (9, 9), (9, 0)];

/// The track square a colour's token stands on.
fn square(color: usize, at: i32) -> i32 {
    (color as i32 * 13 + at) % TRACK
}

fn on_track(at: i32) -> bool {
    (0..=LAST_TRACK).contains(&at)
}

/// Start squares and stars: nobody is sent back from there.
fn safe(color: usize, at: i32) -> bool {
    on_track(at) && matches!(square(color, at) % 13, 0 | 8)
}

/// The middle of a token's place, in squares from the board's corner.
fn spot(color: usize, token: usize, at: i32) -> (f32, f32) {
    let middle = |(r, c): (i32, i32)| (c as f32 + 0.5, r as f32 + 0.5);
    if at < 0 {
        let (r, c) = YARDS[color];
        let (dx, dy) = ((token % 2) as f32 * 2.0, (token / 2) as f32 * 2.0);
        (c as f32 + 2.0 + dx, r as f32 + 2.0 + dy)
    } else if at <= LAST_TRACK {
        middle(PATH[square(color, at) as usize])
    } else if at < HOME {
        middle(column(color, at - LAST_TRACK - 1))
    } else {
        let nudge = (token as f32 - 1.5) * 0.5;
        match color {
            0 => (6.6, 7.5 + nudge),
            1 => (7.5 + nudge, 6.6),
            2 => (8.4, 7.5 + nudge),
            _ => (7.5 + nudge, 8.4),
        }
    }
}

/// The `k`th square of a colour's own column.
fn column(color: usize, k: i32) -> (i32, i32) {
    match color {
        0 => (7, 1 + k),
        1 => (1 + k, 7),
        2 => (7, 13 - k),
        _ => (13 - k, 7),
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Phase {
    Wait,
    Tumble,
    /// The token that walks, and the step it is on.
    Walk(usize, i32),
    /// Those just landed on light up, then go back.
    Flash,
    Back,
}

pub struct Ludo {
    names: Vec<String>,
    tokens: [[i32; 4]; 4],
    turn: usize,
    roll: Option<i32>,
    sixes: u32,
    winner: Option<usize>,
    choice: usize,
    die: Die,
    phase: Phase,
    t: f32,
    /// The last move: whose, which token, and its steps.
    trail: Option<(usize, usize, Vec<i32>)>,
    sent: Vec<(usize, usize, i32)>,
    line: (String, usize),
    rng: Rng,
    room: Room,
    felt: f32,
}

impl Ludo {
    pub fn new(mut rng: Rng) -> Self {
        let mut g = Self {
            names: names(&mut rng, 3),
            tokens: [[YARD; 4]; 4],
            turn: 0,
            roll: None,
            sixes: 0,
            winner: None,
            choice: 0,
            die: Die::default(),
            phase: Phase::Wait,
            t: 0.0,
            trail: None,
            sent: Vec::new(),
            line: (String::new(), 0),
            rng,
            room: Room::default(),
            felt: 0.0,
        };
        if let Some(t) = store::read(KEEP) {
            g.load(&t);
        }
        g
    }
    fn load(&mut self, text: &str) {
        let mut lines = text.lines();
        let n: Vec<i32> = lines
            .next()
            .unwrap_or("")
            .split(' ')
            .filter_map(|v| v.parse().ok())
            .collect();
        let named: Vec<String> = lines.map(String::from).collect();
        if n.len() != 17 || named.len() != 4 || !(0..4).contains(&n[0]) {
            return;
        }
        if n[1..].iter().any(|at| !(YARD..=HOME).contains(at)) {
            return;
        }
        self.turn = n[0] as usize;
        for (i, at) in n[1..].iter().enumerate() {
            self.tokens[i / 4][i % 4] = *at;
        }
        self.names = named;
    }
    fn movable(&self) -> Vec<usize> {
        let Some(r) = self.roll else {
            return Vec::new();
        };
        (0..4)
            .filter(|t| {
                let at = self.tokens[self.turn][*t];
                if at < 0 {
                    r == 6
                } else {
                    at + r <= HOME
                }
            })
            .collect()
    }
    fn landing(&self, token: usize) -> i32 {
        let at = self.tokens[self.turn][token];
        if at < 0 {
            0
        } else {
            at + self.roll.unwrap_or(0)
        }
    }
    fn next(&mut self) {
        self.turn = (self.turn + 1) % 4;
        self.sixes = 0;
    }
    fn throw(&mut self) {
        let n = 1 + self.rng.below(6) as u32;
        self.die.throw(self.turn, n);
        self.phase = Phase::Tumble;
    }
    fn rolled(&mut self, n: i32) {
        self.phase = Phase::Wait;
        self.t = 0.0;
        let who = self.names[self.turn].clone();
        self.line.1 = self.turn;
        self.sixes = if n == 6 { self.sixes + 1 } else { 0 };
        if self.sixes >= 3 {
            self.line.0 = format!("{who} rolled three sixes and lost the turn");
            return self.next();
        }
        self.roll = Some(n);
        let can = self.movable();
        if can.is_empty() {
            self.line.0 = format!("{who} rolled {n} and could not move");
            self.roll = None;
            self.next();
        } else {
            self.line.0 = format!("{who} rolled {n}");
            if !can.contains(&self.choice) {
                self.choice = can[0];
            }
        }
    }
    fn set_off(&mut self, token: usize) {
        if !self.movable().contains(&token) {
            return;
        }
        let from = self.tokens[self.turn][token];
        let steps = if from < 0 {
            vec![0]
        } else {
            (from..=self.landing(token)).collect()
        };
        self.trail = Some((self.turn, token, steps));
        self.phase = Phase::Walk(token, from);
        self.t = 0.0;
    }
    /// The walk is over: who is sent back, and whose turn it is.
    fn arrive(&mut self, token: usize) {
        let p = self.turn;
        let to = self.landing(token);
        self.tokens[p][token] = to;
        self.t = 0.0;
        self.sent.clear();
        if on_track(to) && !safe(p, to) {
            for c in (0..4).filter(|c| *c != p) {
                for t in 0..4 {
                    let at = self.tokens[c][t];
                    if on_track(at) && square(c, at) == square(p, to) {
                        self.sent.push((c, t, at));
                    }
                }
            }
        }
        if self.sent.is_empty() {
            self.settle(token, to);
        } else {
            self.phase = Phase::Flash;
            self.felt = 0.7;
        }
    }
    fn settle(&mut self, token: usize, to: i32) {
        let p = self.turn;
        let r = self.roll.take().unwrap_or(0);
        let who = &self.names[p];
        let won = self.tokens[p].iter().all(|at| *at == HOME);
        let brought_out = self
            .trail
            .as_ref()
            .is_some_and(|t| t.1 == token && t.2 == [0]);
        let line = if won {
            format!("{who} won!")
        } else if !self.sent.is_empty() {
            let mut whose: Vec<String> = Vec::new();
            for (c, _, _) in &self.sent {
                let name = if *c == 0 {
                    "your".into()
                } else {
                    format!("{}'s", self.names[*c])
                };
                if !whose.contains(&name) {
                    whose.push(name);
                }
            }
            let tokens = if self.sent.len() == 1 {
                "token"
            } else {
                "tokens"
            };
            format!("{who} sent {} {tokens} back", whose.join(" and "))
        } else if to == HOME {
            format!("{who} got a token home")
        } else if brought_out {
            format!("{who} brought a token out")
        } else {
            format!("{who} moved a token {r}")
        };
        self.line = (line, p);
        self.phase = Phase::Wait;
        let again = r == 6 || !self.sent.is_empty() || to == HOME;
        self.sent.clear();
        if won {
            self.winner = Some(p);
            self.felt = 1.0;
        } else if !again {
            self.next();
        } else if r != 6 {
            self.sixes = 0;
        }
    }
    /// What another player moves.
    fn pick(&self) -> usize {
        let p = self.turn;
        let near = |at: i32| {
            (0..4).filter(|c| *c != p).any(|c| {
                self.tokens[c].iter().any(|v| {
                    on_track(*v)
                        && (1..=6).contains(&((square(p, at) - square(c, *v) + TRACK) % TRACK))
                })
            })
        };
        let worth = |t: usize| {
            let from = self.tokens[p][t];
            let to = self.landing(t);
            let mut score = to;
            if from < 0 {
                score += 60;
            }
            if to == HOME {
                score += 80;
            }
            let takes = on_track(to)
                && !safe(p, to)
                && (0..4).filter(|c| *c != p).any(|c| {
                    self.tokens[c]
                        .iter()
                        .any(|v| on_track(*v) && square(c, *v) == square(p, to))
                });
            if takes {
                score += 100;
            }
            if on_track(from) && !safe(p, from) && near(from) {
                score += 25;
            }
            if safe(p, to) {
                score += 15;
            }
            score
        };
        self.movable()
            .into_iter()
            .max_by_key(|t| (worth(*t), std::cmp::Reverse(*t)))
            .unwrap_or(0)
    }
    fn mine(&self) -> bool {
        self.winner.is_none() && self.turn == 0 && self.phase == Phase::Wait
    }
    fn press(&mut self) {
        if self.winner.is_some() {
            self.restart();
        } else if self.mine() {
            if self.roll.is_none() {
                self.throw();
            } else {
                self.set_off(self.choice);
            }
        }
    }
    fn unit(&self) -> f32 {
        self.room.board.w / 15.0
    }
    fn point(&self, at: (f32, f32)) -> (f32, f32) {
        let (b, s) = (self.room.board, self.unit());
        (b.x + at.0 * s, b.y + at.1 * s)
    }

    fn draw_board(&self, c: &mut Canvas) {
        let (b, s) = (self.room.board, self.unit());
        c.rect(b, PAPER);
        let cell = |c: &mut Canvas, (row, col): (i32, i32), color: Color| {
            let r = Rect::new(b.x + col as f32 * s, b.y + row as f32 * s, s, s);
            c.rect(r, color);
            c.shape(r, 0.0, LINE, pen(0.6));
        };
        for (i, (row, col)) in YARDS.iter().enumerate() {
            let r = Rect::new(
                b.x + *col as f32 * s,
                b.y + *row as f32 * s,
                s * 6.0,
                s * 6.0,
            );
            c.rect(r, fade(COLORS[i], 0.9));
            let inside = Rect::new(r.x + s, r.y + s, s * 4.0, s * 4.0);
            c.round(inside, s * 0.4, PAPER);
            let on = self.winner.map_or(self.turn == i, |w| w == i);
            if on {
                c.shape(r.inset(s * 0.07), 0.0, INK, pen(s * 0.16));
            } else {
                c.rect(r, fade(BLACK, 0.16));
            }
            let home = self.tokens[i].iter().filter(|t| **t == HOME).count();
            let label = if self.winner == Some(i) {
                format!("{} won", self.names[i])
            } else {
                format!("{}, {home} of 4 home", self.names[i])
            };
            let y = if *row == 0 {
                r.y + s * 0.53
            } else {
                r.bottom() - s * 0.5
            };
            c.text(
                &label,
                r.cx(),
                y,
                text(s * 0.56, WHITE).bold().centre().within(s * 5.7),
            );
        }
        for at in PATH {
            cell(c, at, PAPER);
        }
        for (i, color) in COLORS.iter().enumerate() {
            for k in 0..5 {
                cell(c, column(i, k), *color);
            }
            cell(c, PATH[i * 13], fade(*color, 0.7));
            let (row, col) = PATH[i * 13 + 8];
            let (x, y) = self.point((col as f32 + 0.5, row as f32 + 0.5));
            c.star(x, y, s * 0.36, fade(INK, 0.5), true);
        }
        let corner = [(6.0, 6.0), (9.0, 6.0), (9.0, 9.0), (6.0, 9.0)];
        // Red comes home from the left, green from the top, and so on round.
        for (i, (a, z)) in [(3, 0), (0, 1), (1, 2), (2, 3)].into_iter().enumerate() {
            c.poly(
                &[
                    self.point(corner[a]),
                    self.point(corner[z]),
                    self.point((7.5, 7.5)),
                ],
                COLORS[i],
            );
        }
    }

    /// Where every token is now, with the size that lets a shared square show all.
    fn placed(&self) -> Vec<(usize, usize, f32, f32, f32)> {
        let s = self.unit();
        let mut out = Vec::with_capacity(16);
        let walking = match self.phase {
            Phase::Walk(t, _) => Some((self.turn, t)),
            _ => None,
        };
        let t = self.t.clamp(0.0, 1.0);
        let glide = |a: (f32, f32), b: (f32, f32)| (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t);
        for c in 0..4 {
            for k in 0..4 {
                let at = self.tokens[c][k];
                let here = spot(c, k, at);
                let mut size = s * 0.38;
                let back =
                    self.phase == Phase::Back && self.sent.iter().any(|v| (v.0, v.1) == (c, k));
                let (x, y) = if let (Some((p, w)), Phase::Walk(_, step)) = (walking, self.phase) {
                    if (p, w) == (c, k) {
                        self.point(glide(spot(c, k, step), spot(c, k, step + 1)))
                    } else {
                        self.point(here)
                    }
                } else if back {
                    self.point(glide(here, spot(c, k, YARD)))
                } else {
                    self.point(here)
                };
                let (mut x, mut y) = (x, y);
                let moving = walking == Some((c, k)) || back;
                if (0..HOME).contains(&at) && !moving {
                    let mut with =
                        (0..4)
                            .flat_map(|c| (0..4).map(move |k| (c, k)))
                            .filter(|(c, k)| {
                                (0..HOME).contains(&self.tokens[*c][*k])
                                    && walking != Some((*c, *k))
                                    && spot(*c, *k, self.tokens[*c][*k]) == here
                            });
                    let place = with.clone().position(|v| v == (c, k)).unwrap_or(0);
                    if with.by_ref().count() > 1 {
                        size = s * 0.25;
                        x += ((place % 2) as f32 - 0.5) * s * 0.46;
                        y += ((place / 2) as f32 - 0.5) * s * 0.46;
                    }
                } else if at == HOME {
                    size = s * 0.24;
                }
                out.push((c, k, x, y, size));
            }
        }
        out
    }
}

impl Game for Ludo {
    fn bar(&self) -> Option<Bar> {
        let status = match self.winner {
            Some(0) => "You won!".into(),
            Some(w) => format!("{} won", self.names[w]),
            None if self.turn != 0 => format!("{}'s turn", self.names[self.turn]),
            None if self.roll.is_some() => "Pick a token".into(),
            None => "Your roll".into(),
        };
        Some(Bar {
            status,
            note: String::new(),
        })
    }
    fn place(&mut self, area: Rect) {
        self.room = Room::new(area);
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if key.go() {
            if !again {
                self.press();
            }
            return true;
        }
        if let Some((dx, dy)) = key.steer() {
            if self.mine() {
                let can = self.movable();
                if !can.is_empty() {
                    let at = can.iter().position(|t| *t == self.choice).unwrap_or(0) as i32;
                    let n = can.len() as i32;
                    self.choice = can[(at + dx + dy).rem_euclid(n) as usize];
                }
            }
            return true;
        }
        if let Key::Char(n @ '1'..='4') = key {
            let t = n as usize - '1' as usize;
            if self.mine() && self.movable().contains(&t) {
                self.choice = t;
                self.set_off(t);
            }
            return true;
        }
        false
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.mine() && self.roll.is_some() {
            let reach = self.unit() * 0.9;
            let can = self.movable();
            let hit = self
                .placed()
                .into_iter()
                .filter(|p| p.0 == 0 && can.contains(&p.1))
                .map(|p| (p.1, (p.2 - x).hypot(p.3 - y)))
                .filter(|p| p.1 < reach)
                .min_by(|a, b| a.1.total_cmp(&b.1));
            if let Some((t, _)) = hit {
                self.choice = t;
                self.set_off(t);
            } else if self.room.button.has(x, y) {
                self.press();
            }
        } else {
            self.press();
        }
    }
    fn live(&self) -> bool {
        let choosing = self.mine() && (self.roll.is_none() || self.movable().len() > 1);
        self.winner.is_none() && !choosing
    }
    fn tick(&mut self, dt: f32) {
        if self.winner.is_some() {
            return;
        }
        match self.phase {
            Phase::Wait => {
                self.t += dt;
                if self.roll.is_none() {
                    if self.turn != 0 && self.t >= THINK {
                        self.throw();
                    }
                } else if self.t >= PICK {
                    let can = self.movable();
                    if self.turn != 0 {
                        self.set_off(self.pick());
                    } else if can.len() == 1 {
                        self.set_off(can[0]);
                    }
                }
            }
            Phase::Tumble => {
                if let Some(n) = self.die.tick(dt, &mut self.rng) {
                    self.rolled(n as i32);
                }
            }
            Phase::Walk(token, at) => {
                self.t += dt / if at < 0 { JUMP } else { STEP };
                if self.t >= 1.0 {
                    self.t = 0.0;
                    if at + 1 < self.landing(token) {
                        self.phase = Phase::Walk(token, at + 1);
                    } else {
                        self.arrive(token);
                    }
                }
            }
            Phase::Flash => {
                self.t += dt / (STEP * 2.0);
                if self.t >= 1.0 {
                    self.t = 0.0;
                    self.phase = Phase::Back;
                }
            }
            Phase::Back => {
                self.t += dt / JUMP;
                if self.t >= 1.0 {
                    for (c, t, _) in &self.sent {
                        self.tokens[*c][*t] = YARD;
                    }
                    if let Some((p, token, _)) = self.trail.clone() {
                        self.settle(token, self.tokens[p][token]);
                    }
                }
            }
        }
    }
    fn restart(&mut self) {
        self.tokens = [[YARD; 4]; 4];
        self.turn = 0;
        self.roll = None;
        self.sixes = 0;
        self.winner = None;
        self.die = Die::default();
        self.phase = Phase::Wait;
        self.t = 0.0;
        self.trail = None;
        self.sent.clear();
        self.line = (String::new(), 0);
    }
    fn keep(&mut self) {
        let begun = self.tokens.iter().flatten().any(|t| *t != YARD);
        if self.winner.is_some() || !begun {
            return store::forget(KEEP);
        }
        let at: Vec<String> = self
            .tokens
            .iter()
            .flatten()
            .map(ToString::to_string)
            .collect();
        store::write(
            KEEP,
            &format!("{} {}\n{}", self.turn, at.join(" "), self.names.join("\n")),
        );
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.felt)
    }

    fn draw(&self, c: &mut Canvas) {
        self.draw_board(c);
        let s = self.unit();
        if let Some((p, token, steps)) = &self.trail {
            for at in steps {
                let (x, y) = self.point(spot(*p, *token, *at));
                c.circle(x, y, s * 0.12, fade(COLORS[*p], 0.35));
            }
        }
        let can = if self.mine() {
            self.movable()
        } else {
            Vec::new()
        };
        // A ghost where each token you may move would land.
        for t in &can {
            let (x, y) = self.point(spot(0, *t, self.landing(*t)));
            let alpha = if *t == self.choice { 0.55 } else { 0.22 };
            token(c, x, y, s * 0.36, COLORS[0], true, alpha);
        }
        for (p, k, x, y, size) in self.placed() {
            let lit = self.phase == Phase::Flash && self.sent.iter().any(|v| (v.0, v.1) == (p, k));
            if lit {
                c.circle(x, y, size * 1.5, WHITE);
            }
            token(c, x, y, size, COLORS[p], p == 0, 1.0);
            if p == 0 && can.contains(&k) {
                let width = if k == self.choice { 0.13 } else { 0.05 };
                c.ring(x, y, size * 1.3, INK, s * width);
            }
        }
        // The die and the keys beside the board.
        let side = self.room.side;
        let tall = side.h > side.w;
        let d = if tall { side.w.min(56.0) } else { 48.0 };
        let r = if tall {
            Rect::new(side.cx() - d / 2.0, side.y + 14.0, d, d)
        } else {
            Rect::new(side.x + 14.0, side.y + 30.0, d, d)
        };
        if let Some(n) = self.die.shown {
            die(c, r, n, COLORS[self.die.by]);
        } else {
            c.frame(r, d * 0.2, 0x55FF_FFFF, 1.5);
        }
        let words = if tall {
            Rect::new(
                side.x,
                r.bottom() + 12.0,
                side.w,
                self.room.button.y - r.bottom() - 30.0,
            )
        } else {
            Rect::new(r.right() + 10.0, side.y + 34.0, side.w - d - 125.0, 50.0)
        };
        if self.line.0.is_empty() {
            let hint = "Your tokens carry a star. Roll a six to bring one out.";
            c.paragraph(hint, words, text(10.5, 0xFFC3_CBE0).centre());
        } else {
            said(c, words, &self.line.0, self.line.1);
        }
        let label = if self.winner.is_some() {
            "Again"
        } else if self.mine() && self.roll.is_some() {
            "Move"
        } else {
            "Roll"
        };
        act(
            c,
            &self.room,
            label,
            self.mine() || self.winner.is_some(),
            ACCENT,
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(g: &mut Ludo) {
        while !matches!(g.phase, Phase::Wait) {
            g.tick(0.05);
        }
    }

    #[test]
    fn the_track_goes_round_without_a_break() {
        for (i, a) in PATH.iter().enumerate() {
            let b = PATH[(i + 1) % PATH.len()];
            let far = (a.0 - b.0).abs().max((a.1 - b.1).abs());
            assert_eq!(far, 1, "{a:?} to {b:?}");
        }
    }

    #[test]
    fn a_six_brings_a_token_out_and_rolls_again() {
        let mut g = Ludo::new(Rng::new(1));
        g.rolled(4);
        assert_eq!((g.turn, g.roll), (1, None));
        g.turn = 0;
        g.rolled(6);
        g.set_off(0);
        run(&mut g);
        assert_eq!((g.tokens[0][0], g.turn, g.roll), (0, 0, None));
    }

    #[test]
    fn landing_on_another_sends_it_back_but_not_from_a_star() {
        let mut g = Ludo::new(Rng::new(1));
        g.tokens[0][0] = 10;
        // Green's token at 0 stands on track square 13; at 1, on 14.
        g.tokens[1][2] = 1;
        g.rolled(4);
        g.set_off(0);
        run(&mut g);
        assert_eq!((g.tokens[0][0], g.tokens[1][2]), (14, YARD));
        assert_eq!(g.turn, 0);
        g.tokens[0][0] = 20;
        g.tokens[1][2] = 8;
        g.rolled(1);
        g.set_off(0);
        run(&mut g);
        assert_eq!((g.tokens[0][0], g.tokens[1][2]), (21, 8));
    }

    #[test]
    fn home_needs_the_exact_roll_and_three_sixes_lose_the_turn() {
        let mut g = Ludo::new(Rng::new(1));
        g.tokens[0] = [HOME, HOME, HOME, 53];
        g.rolled(4);
        assert_eq!(g.turn, 1);
        g.turn = 0;
        g.rolled(3);
        g.set_off(3);
        run(&mut g);
        assert_eq!(g.winner, Some(0));
        let mut g = Ludo::new(Rng::new(1));
        g.sixes = 2;
        g.rolled(6);
        assert_eq!(g.turn, 1);
    }

    #[test]
    fn every_game_ends() {
        for seed in 0..8 {
            let mut g = Ludo::new(Rng::new(seed));
            for _ in 0..400_000 {
                g.tick(0.05);
                if g.mine() {
                    g.press();
                }
                if g.winner.is_some() {
                    break;
                }
            }
            assert!(g.winner.is_some(), "{:?}", g.tokens);
        }
    }
}
