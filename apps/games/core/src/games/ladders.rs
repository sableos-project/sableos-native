//! Snakes and Ladders for two to four, on the classic hundred squares.

use super::boards::{
    act, darker, die, lighter, names, place, said, seat, token, Die, Room, COLORS, JUMP, STEP,
    THINK,
};
use crate::canvas::{fade, pen, text, Canvas, Color, Path, Rect, BLACK, FILL, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;
use crate::store;

const KEEP: &str = "snakesladders";
const ACCENT: Color = 0xFF8B_E04E;
const SIDE: usize = 10;
const LAST: usize = 100;
const LADDERS: [(usize, usize); 8] = [
    (3, 22),
    (8, 30),
    (28, 55),
    (36, 44),
    (51, 67),
    (58, 77),
    (71, 92),
    (80, 99),
];
const SNAKES: [(usize, usize); 8] = [
    (97, 78),
    (95, 56),
    (88, 24),
    (74, 53),
    (62, 18),
    (48, 26),
    (32, 10),
    (17, 4),
];
const SKINS: [Color; 5] = [
    0xFF6E_8B3D,
    0xFFB5_583F,
    0xFF3F_7F7B,
    0xFF8A_5A9E,
    0xFFC0_8A2E,
];

fn jump(from: usize) -> Option<usize> {
    LADDERS
        .iter()
        .chain(&SNAKES)
        .find(|j| j.0 == from)
        .map(|j| j.1)
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum Phase {
    /// Waiting for whose turn it is.
    Wait,
    Tumble,
    /// From this square, on to the one the die gives.
    Walk(usize, usize),
    Slide(usize, usize),
    /// The roll was too high.
    Shake,
}

pub struct Ladders {
    names: Vec<String>,
    pos: Vec<usize>,
    turn: usize,
    winner: Option<usize>,
    rolled: usize,
    /// Another roll is due, after a six.
    again: bool,
    die: Die,
    phase: Phase,
    t: f32,
    trail: (usize, Vec<usize>),
    line: (String, usize),
    count: usize,
    rng: Rng,
    room: Room,
    felt: f32,
}

impl Ladders {
    pub fn new(mut rng: Rng) -> Self {
        let mut g = Self {
            names: names(&mut rng, 3),
            pos: Vec::new(),
            turn: 0,
            winner: None,
            rolled: 0,
            again: false,
            die: Die::default(),
            phase: Phase::Wait,
            t: 0.0,
            trail: (0, Vec::new()),
            line: (String::new(), 0),
            count: 3,
            rng,
            room: Room::default(),
            felt: 0.0,
        };
        if !store::read(KEEP).is_some_and(|t| g.load(&t)) {
            g.restart();
        }
        g
    }
    fn load(&mut self, text: &str) -> bool {
        let mut lines = text.lines();
        let Some(numbers) = lines.next() else {
            return false;
        };
        let n: Vec<usize> = numbers.split(' ').filter_map(|v| v.parse().ok()).collect();
        let named: Vec<String> = lines.map(String::from).collect();
        if !(3..=5).contains(&n.len()) || named.len() != 4 || n[0] >= n.len() - 1 {
            return false;
        }
        if n[1..].iter().any(|p| *p >= LAST) {
            return false;
        }
        self.restart();
        self.turn = n[0];
        self.pos = n[1..].to_vec();
        self.count = self.pos.len();
        self.names = named;
        true
    }
    fn roll(&mut self) {
        let n = 1 + self.rng.below(6);
        self.throw(n);
    }
    fn throw(&mut self, n: usize) {
        self.rolled = n;
        self.die.throw(self.turn, n as u32);
        self.phase = Phase::Tumble;
    }
    /// The die lies still: set off.
    fn go(&mut self) {
        let from = self.pos[self.turn];
        self.t = 0.0;
        self.phase = if from + self.rolled > LAST {
            Phase::Shake
        } else {
            Phase::Walk(from, from + self.rolled)
        };
    }
    fn settle(&mut self, land: usize, end: usize) {
        let p = self.turn;
        let from = self.pos[p];
        let (who, n) = (&self.names[p], self.rolled);
        let line = if land == from {
            format!("{who} rolled {n} but needed exactly {}", LAST - from)
        } else if end > land {
            format!("{who} rolled {n} and climbed a ladder: {land} to {end}")
        } else if end < land {
            format!("{who} rolled {n} and slid down a snake: {land} to {end}")
        } else if end == LAST {
            format!("{who} rolled {n}, reached {LAST} and won!")
        } else {
            format!("{who} rolled {n}: {from} to {end}")
        };
        self.line = (line, p);
        self.trail = (p, (from..=land).collect());
        self.pos[p] = end;
        self.t = 0.0;
        self.phase = Phase::Wait;
        self.again = n == 6 && end != LAST;
        if end == LAST {
            self.winner = Some(p);
            self.felt = if p == 0 { 1.0 } else { 0.4 };
        } else if !self.again {
            self.turn = (p + 1) % self.pos.len();
        }
        if p == 0 && end != land {
            self.felt = 0.5;
        }
    }
    fn mine(&self) -> bool {
        self.winner.is_none() && self.turn == 0 && self.phase == Phase::Wait
    }
    fn press(&mut self) {
        if self.winner.is_some() {
            self.restart();
        } else if self.mine() {
            self.roll();
        }
    }
    fn cell(&self) -> f32 {
        self.room.board.w * 0.94 / SIDE as f32
    }
    /// The middle of a square; before the first roll tokens wait on the first.
    fn centre(&self, n: usize) -> (f32, f32) {
        let i = n.max(1) - 1;
        let row = i / SIDE;
        let col = if row.is_multiple_of(2) {
            i % SIDE
        } else {
            SIDE - 1 - i % SIDE
        };
        let (b, s) = (self.room.board, self.cell());
        let edge = b.w * 0.03;
        (
            b.x + edge + (col as f32 + 0.5) * s,
            b.y + edge + ((SIDE - 1 - row) as f32 + 0.5) * s,
        )
    }
    fn between(&self, a: usize, b: usize) -> (f32, f32) {
        let ((ax, ay), (bx, by)) = (self.centre(a), self.centre(b));
        let t = self.t.clamp(0.0, 1.0);
        (ax + (bx - ax) * t, ay + (by - ay) * t)
    }
    fn draw_board(&self, c: &mut Canvas) {
        let b = self.room.board;
        let s = self.cell();
        c.round(b, b.w * 0.045, 0xFF9C_7A4E);
        c.rect(b.inset(b.w * 0.03), 0xFFE9_DCC0);
        for n in 1..=LAST {
            let (x, y) = self.centre(n);
            let row = (n - 1) / SIDE;
            let col = ((x - b.x) / s) as usize;
            let fill = match n {
                1 => fade(COLORS[1], 0.28),
                LAST => 0x73D9_A62E,
                _ if (row + col).is_multiple_of(2) => 0xFFF7_EFDD,
                _ => 0xFFE2_CCA0,
            };
            let r = Rect::new(x - s / 2.0, y - s / 2.0, s, s).inset(0.5);
            c.round(r, s * 0.12, fill);
            let label = if n == 1 {
                "1 START".into()
            } else {
                n.to_string()
            };
            c.text(
                &label,
                r.x + s * 0.06,
                r.y + s * 0.15,
                text(s * 0.23, 0xFF7A_6142).bold(),
            );
        }
        let (x, y) = self.centre(LAST);
        c.star(x, y, s * 0.3, 0xFFD9_A62E, true);
        for (from, to) in LADDERS {
            ladder(c, self.centre(from), self.centre(to), s);
        }
        for (i, (from, to)) in SNAKES.iter().enumerate() {
            snake(
                c,
                self.centre(*from),
                self.centre(*to),
                s,
                SKINS[i % SKINS.len()],
            );
        }
    }
}

fn ladder(c: &mut Canvas, from: (f32, f32), to: (f32, f32), s: f32) {
    let (wood, dark) = (0xFFA9_773F, 0xFF6E_4A22);
    let (dx, dy) = (to.1 - from.1, from.0 - to.0);
    let len = dx.hypot(dy).max(1.0);
    let (ox, oy) = (dx / len * s * 0.16, dy / len * s * 0.16);
    let rail = s * 0.075;
    for k in [-1.0, 1.0] {
        let (ax, ay) = (from.0 + ox * k, from.1 + oy * k);
        let (bx, by) = (to.0 + ox * k, to.1 + oy * k);
        let (sx, sy) = (s * 0.04, s * 0.06);
        c.line(
            ax + sx,
            ay + sy,
            bx + sx,
            by + sy,
            fade(BLACK, 0.2),
            pen(rail),
        );
        c.line(ax, ay, bx, by, dark, pen(rail));
        c.line(ax, ay, bx, by, wood, pen(rail * 0.55));
    }
    let rungs = ((len / (s * 0.4)) as usize).max(2);
    for i in 1..rungs {
        let t = i as f32 / rungs as f32;
        let (x, y) = (from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t);
        c.line(x - ox, y - oy, x + ox, y + oy, dark, pen(s * 0.06));
        c.line(x - ox, y - oy, x + ox, y + oy, wood, pen(s * 0.03));
    }
}

fn snake(c: &mut Canvas, head: (f32, f32), tail: (f32, f32), s: f32, color: Color) {
    let (dx, dy) = (tail.1 - head.1, head.0 - tail.0);
    let len = dx.hypot(dy).max(1.0);
    let steps = ((len / (s * 0.09)) as usize).clamp(24, 90);
    let body: Vec<(f32, f32, f32)> = (0..=steps)
        .map(|i| {
            let t = i as f32 / steps as f32;
            let wave = (t * std::f32::consts::PI * 3.0).sin() * s * 0.24 * (1.0 - t * 0.4);
            (
                head.0 + (tail.0 - head.0) * t + dx / len * wave,
                head.1 + (tail.1 - head.1) * t + dy / len * wave,
                s * (0.13 - 0.1 * t),
            )
        })
        .collect();
    for (x, y, r) in &body {
        c.circle(x + s * 0.04, y + s * 0.06, *r, fade(BLACK, 0.12));
    }
    let dark = darker(color, 0.2);
    for (i, (x, y, r)) in body.iter().enumerate() {
        let band = (i / (steps / 6 + 1)).is_multiple_of(2);
        c.circle(*x, *y, *r, if band { color } else { dark });
        c.circle(
            x - r * 0.3,
            y - r * 0.3,
            r * 0.35,
            fade(lighter(color, 0.35), 0.5),
        );
    }
    let h = s * 0.19;
    let mut tongue = Path::new();
    tongue
        .to(head.0, head.1 - h * 0.8)
        .line(head.0, head.1 - h * 1.35)
        .line(head.0 - h * 0.2, head.1 - h * 1.6)
        .to(head.0, head.1 - h * 1.35)
        .line(head.0 + h * 0.2, head.1 - h * 1.6);
    c.path(&tongue, 0xFFC0_392B, pen(s * 0.03));
    c.oval(
        Rect::new(head.0 - h, head.1 - h * 0.85, h * 2.0, h * 1.7),
        color,
        FILL,
    );
    for k in [-1.0, 1.0] {
        let (x, y) = (head.0 + k * h * 0.45, head.1 - h * 0.2);
        c.circle(x, y, h * 0.28, WHITE);
        c.circle(x, y, h * 0.14, BLACK);
    }
}

impl Game for Ladders {
    fn bar(&self) -> Option<Bar> {
        let status = match self.winner {
            Some(0) => "You won!".into(),
            Some(w) => format!("{} won", self.names[w]),
            None if self.turn == 0 => "Your roll".into(),
            None => format!("{}'s turn", self.names[self.turn]),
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
        if let Key::Char(n @ '2'..='4') = key {
            self.count = n as usize - '0' as usize;
            self.restart();
            return true;
        }
        key.arrow().is_some()
    }
    fn tap(&mut self, _x: f32, _y: f32) {
        self.press();
    }
    fn live(&self) -> bool {
        self.winner.is_none() && !self.mine()
    }
    fn tick(&mut self, dt: f32) {
        if self.winner.is_some() {
            return;
        }
        match self.phase {
            Phase::Wait => {
                if self.turn != 0 {
                    self.t += dt;
                    if self.t >= THINK {
                        self.roll();
                    }
                }
            }
            Phase::Tumble => {
                if self.die.tick(dt, &mut self.rng).is_some() {
                    self.go();
                }
            }
            Phase::Walk(at, land) => {
                self.t += dt / STEP;
                if self.t >= 1.0 {
                    self.t = 0.0;
                    if at + 1 < land {
                        self.phase = Phase::Walk(at + 1, land);
                    } else if let Some(end) = jump(land) {
                        self.phase = Phase::Slide(land, end);
                    } else {
                        self.settle(land, land);
                    }
                }
            }
            Phase::Slide(land, end) => {
                self.t += dt / JUMP;
                if self.t >= 1.0 {
                    self.settle(land, end);
                }
            }
            Phase::Shake => {
                self.t += dt / JUMP;
                if self.t >= 1.0 {
                    let at = self.pos[self.turn];
                    self.settle(at, at);
                }
            }
        }
    }
    fn restart(&mut self) {
        self.pos = vec![0; self.count];
        self.turn = 0;
        self.winner = None;
        self.again = false;
        self.die = Die::default();
        self.phase = Phase::Wait;
        self.t = 0.0;
        self.trail = (0, Vec::new());
        self.line = (String::new(), 0);
    }
    fn option(&mut self, value: usize) {
        let count = value.min(2) + 2;
        if count != self.count {
            self.count = count;
            self.restart();
        }
    }
    fn keep(&mut self) {
        if self.winner.is_some() || self.pos.iter().all(|p| *p == 0) {
            return store::forget(KEEP);
        }
        let pos: Vec<String> = self.pos.iter().map(ToString::to_string).collect();
        store::write(
            KEEP,
            &format!("{} {}\n{}", self.turn, pos.join(" "), self.names.join("\n")),
        );
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.felt)
    }

    fn draw(&self, c: &mut Canvas) {
        self.draw_board(c);
        let s = self.cell();
        for at in &self.trail.1 {
            let (x, y) = self.centre(*at);
            c.circle(x, y, s * 0.08, fade(COLORS[self.trail.0], 0.35));
        }
        for (i, at) in self.pos.iter().enumerate() {
            let moving = i == self.turn && self.phase != Phase::Wait;
            let (x, y) = match self.phase {
                Phase::Walk(a, _) if moving => self.between(a, a + 1),
                Phase::Slide(a, b) if moving => self.between(a, b),
                _ => {
                    // Four share a square without hiding each other.
                    let (x, y) = self.centre(*at);
                    let mut x = x + ((i % 2) as f32 - 0.5) * s * 0.42;
                    if moving && self.phase == Phase::Shake {
                        x += (self.t * 6.0 * std::f32::consts::PI).sin() * s * 0.12;
                    }
                    (x, y + ((i / 2) as f32 - 0.5) * s * 0.42)
                }
            };
            token(c, x, y, s * 0.24, COLORS[i], i == 0, 1.0);
        }
        let mut order: Vec<usize> = (0..self.pos.len()).collect();
        order.sort_by_key(|p| std::cmp::Reverse(self.pos[*p]));
        for p in 0..self.pos.len() {
            let on = self.winner.map_or(self.turn == p, |w| w == p);
            let note = if self.winner.is_some() {
                place(order.iter().position(|o| *o == p).unwrap_or(3)).into()
            } else if p == self.turn && self.again && self.phase == Phase::Wait {
                "Rolls again".into()
            } else {
                format!("On {}", self.pos[p])
            };
            seat(
                c,
                self.room.seat(p, self.pos.len()),
                p,
                &self.names[p],
                &note,
                on,
            );
        }
        let b = self.room.button;
        if let Some(n) = self.die.shown {
            let size = 38.0;
            let r = Rect::new(b.cx() - size / 2.0, b.y - size - 20.0, size, size);
            die(c, r, n, COLORS[self.die.by]);
        }
        let side = self.room.side;
        if side.h > side.w {
            let y = side.y + self.pos.len() as f32 * 36.0 + 4.0;
            let room = b.y - 62.0 - y;
            said(
                c,
                Rect::new(side.x, y, side.w, room),
                &self.line.0,
                self.line.1,
            );
        } else {
            let r = Rect::new(side.x, side.y + 74.0, side.w - 96.0, 30.0);
            said(c, r, &self.line.0, self.line.1);
        }
        let label = if self.winner.is_some() {
            "Again"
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

    fn settle(g: &mut Ladders) {
        while g.phase != Phase::Wait {
            g.tick(0.05);
        }
    }

    #[test]
    fn ladders_climb_snakes_slide_and_a_six_rolls_again() {
        let mut g = Ladders::new(Rng::new(1));
        g.throw(3);
        settle(&mut g);
        assert_eq!((g.pos[0], g.turn), (22, 1));
        g.pos[1] = 11;
        g.throw(6);
        settle(&mut g);
        assert_eq!((g.pos[1], g.turn), (4, 1));
        assert!(g.again);
    }

    #[test]
    fn the_last_square_needs_the_exact_roll() {
        let mut g = Ladders::new(Rng::new(1));
        g.pos[0] = 98;
        g.throw(3);
        settle(&mut g);
        assert_eq!((g.pos[0], g.turn, g.winner), (98, 1, None));
        g.turn = 0;
        g.throw(2);
        settle(&mut g);
        assert_eq!(g.winner, Some(0));
        assert!(!g.live());
    }

    #[test]
    fn every_game_ends() {
        for seed in 0..12 {
            let mut g = Ladders::new(Rng::new(seed));
            for _ in 0..200_000 {
                g.tick(0.05);
                if g.mine() {
                    g.press();
                }
                if g.winner.is_some() {
                    break;
                }
            }
            assert!(g.winner.is_some());
        }
    }
}
