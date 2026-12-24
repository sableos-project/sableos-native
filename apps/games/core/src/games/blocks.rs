//! Blocks: falling pieces, full rows clear.

use super::{verdict, Grid};
use crate::canvas::{dashed, fade, text, Canvas, Rect, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;
use crate::store;

const SIZE: usize = 16;
const SCORES: [i64; 5] = [0, 100, 300, 500, 800];
/// I, O, T, S, Z, J and L, as cells around a middle.
const SHAPES: [[(i32, i32); 4]; 7] = [
    [(-1, 0), (0, 0), (1, 0), (2, 0)],
    [(0, 0), (1, 0), (0, 1), (1, 1)],
    [(-1, 0), (0, 0), (1, 0), (0, -1)],
    [(-1, 0), (0, 0), (0, -1), (1, -1)],
    [(-1, -1), (0, -1), (0, 0), (1, 0)],
    [(-1, -1), (-1, 0), (0, 0), (1, 0)],
    [(1, -1), (-1, 0), (0, 0), (1, 0)],
];
const COLORS: [u32; 7] = [
    0xFF7A_A2FF,
    0xFFFF_C72C,
    0xFFFF_5A8A,
    0xFF8B_E04E,
    0xFF2F_D0B5,
    0xFFC5_8BFF,
    0xFFFF_8A3D,
];
const ACCENT: u32 = 0xFF7A_A2FF;

#[derive(Clone, Copy)]
struct Piece {
    kind: usize,
    cells: [(i32, i32); 4],
    x: i32,
    y: i32,
}

impl Piece {
    fn new(kind: usize) -> Self {
        Self {
            kind,
            cells: SHAPES[kind],
            x: SIZE as i32 / 2 - 1,
            y: 1,
        }
    }
    fn cells(&self) -> [(i32, i32); 4] {
        self.cells.map(|(x, y)| (x + self.x, y + self.y))
    }
}

pub struct Blocks {
    /// 0 for empty, or a piece's kind and one.
    well: Vec<[u8; SIZE]>,
    piece: Piece,
    next: usize,
    /// The seven kinds in a mixed order, dealt before any comes again.
    bag: Vec<usize>,
    score: i64,
    lines: usize,
    over: bool,
    clock: f32,
    carried: f32,
    best: i64,
    rng: Rng,
    grid: Grid,
    side: Rect,
    felt: f32,
}

impl Blocks {
    pub fn new(rng: Rng) -> Self {
        let mut b = Self {
            well: Vec::new(),
            piece: Piece::new(0),
            next: 0,
            bag: Vec::new(),
            score: 0,
            lines: 0,
            over: false,
            clock: 0.0,
            carried: 0.0,
            best: store::number("blocks.best"),
            rng,
            grid: Grid::default(),
            side: Rect::default(),
            felt: 0.0,
        };
        b.restart();
        b
    }
    fn deal(&mut self) -> usize {
        if self.bag.is_empty() {
            self.bag = (0..SHAPES.len()).collect();
            self.rng.shuffle(&mut self.bag);
        }
        self.bag.pop().unwrap_or(0)
    }
    fn level(&self) -> usize {
        1 + self.lines / 10
    }
    /// 700 ms a row at level 1, 60 less each level, never under 100.
    fn wait(&self) -> f32 {
        (0.7 - (self.level() - 1) as f32 * 0.06).max(0.1)
    }
    fn fits(&self, p: &Piece) -> bool {
        p.cells().iter().all(|&(x, y)| {
            (0..SIZE as i32).contains(&x)
                && y < SIZE as i32
                && (y < 0 || self.well[y as usize][x as usize] == 0)
        })
    }
    fn shift(&mut self, dx: i32) {
        let to = Piece {
            x: self.piece.x + dx,
            ..self.piece
        };
        if !self.over && self.fits(&to) {
            self.piece = to;
        }
    }
    fn rotate(&mut self) {
        if self.over || self.piece.kind == 1 {
            return;
        }
        let cells = self.piece.cells.map(|(x, y)| (-y, x));
        // Beside a wall or a block it steps aside to make the turn.
        for nudge in [0, -1, 1, -2, 2] {
            let to = Piece {
                cells,
                x: self.piece.x + nudge,
                ..self.piece
            };
            if self.fits(&to) {
                self.piece = to;
                return;
            }
        }
    }
    fn lowest(&self) -> Piece {
        let mut p = self.piece;
        loop {
            let under = Piece { y: p.y + 1, ..p };
            if !self.fits(&under) {
                return p;
            }
            p = under;
        }
    }
    fn fall(&mut self) {
        if self.over {
            return;
        }
        let under = Piece {
            y: self.piece.y + 1,
            ..self.piece
        };
        self.clock = 0.0;
        if self.fits(&under) {
            self.piece = under;
        } else {
            self.lock();
        }
    }
    fn drop(&mut self) {
        if !self.over {
            self.piece = self.lowest();
            self.clock = 0.0;
            self.felt = 0.2;
            self.lock();
        }
    }
    fn lock(&mut self) {
        let mut out = false;
        for (x, y) in self.piece.cells() {
            if y < 0 {
                out = true;
            } else {
                self.well[y as usize][x as usize] = self.piece.kind as u8 + 1;
            }
        }
        self.well.retain(|row| row.contains(&0));
        let cleared = SIZE - self.well.len();
        for _ in 0..cleared {
            self.well.insert(0, [0; SIZE]);
        }
        self.score += SCORES[cleared] * self.level() as i64;
        self.lines += cleared;
        if cleared > 0 {
            self.felt = 0.4;
        }
        self.piece = Piece::new(self.next);
        self.next = self.deal();
        if out || !self.fits(&self.piece) {
            self.over = true;
            self.felt = 0.8;
            self.best = store::best("blocks.best", self.score);
        }
    }
}

impl Game for Blocks {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: self.score.to_string(),
            note: format!("level {}", self.level()),
        })
    }
    fn place(&mut self, area: Rect) {
        let side = area.w.min(area.h);
        let spare = area.w - side;
        // Beside the well, where the screen is wider than it is tall.
        let x = if spare >= 60.0 {
            area.x
        } else {
            area.cx() - side / 2.0
        };
        self.grid = Grid::new(Rect::new(x, area.y, side, side), SIZE);
        self.side = Rect::new(x + side + 6.0, area.y, (spare - 6.0).max(0.0), side);
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if self.over {
            if key.go() && !again {
                self.restart();
            }
            return key.go() || key.steer().is_some();
        }
        match key.steer() {
            Some((0, -1)) if !again => self.rotate(),
            Some((0, 1)) => self.fall(),
            Some((dx, 0)) => self.shift(dx),
            Some(_) => {}
            None if key == Key::Space => {
                if !again {
                    self.drop();
                }
            }
            None if key == Key::Enter => self.rotate(),
            None => return false,
        }
        true
    }
    fn tap(&mut self, _x: f32, _y: f32) {
        if self.over {
            self.restart();
        } else {
            self.rotate();
        }
    }
    fn press(&mut self, _x: f32, _y: f32) {
        self.carried = 0.0;
    }
    fn drag(&mut self, _x: f32, _y: f32, dx: f32, _dy: f32) {
        // The piece goes a column for every column the finger does.
        self.carried += dx;
        let col = self.grid.cell();
        while self.carried.abs() >= col {
            let way = self.carried.signum();
            self.shift(way as i32);
            self.carried -= way * col;
        }
    }
    fn swipe(&mut self, dx: f32, dy: f32) {
        if dy > 40.0 && dy > dx.abs() * 2.0 {
            self.drop();
        }
    }
    fn live(&self) -> bool {
        !self.over
    }
    fn tick(&mut self, dt: f32) {
        self.clock += dt;
        if self.clock >= self.wait() {
            self.fall();
        }
    }
    fn restart(&mut self) {
        self.well = vec![[0; SIZE]; SIZE];
        self.bag.clear();
        let first = self.deal();
        self.piece = Piece::new(first);
        self.next = self.deal();
        self.score = 0;
        self.lines = 0;
        self.over = false;
        self.clock = 0.0;
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.felt)
    }

    fn draw(&self, c: &mut Canvas) {
        let g = self.grid;
        let s = g.cell();
        c.rect(g.at, 0xFF14_1C40);
        for i in 1..SIZE {
            let d = i as f32 * s;
            let p = crate::canvas::pen(0.5);
            c.line(
                g.at.x + d,
                g.at.y,
                g.at.x + d,
                g.at.bottom(),
                0xFF1D_2650,
                p,
            );
            c.line(g.at.x, g.at.y + d, g.at.right(), g.at.y + d, 0xFF1D_2650, p);
        }
        for (y, row) in self.well.iter().enumerate() {
            for (x, v) in row.iter().enumerate() {
                if *v > 0 {
                    block(c, g.rect(x, y), COLORS[*v as usize - 1]);
                }
            }
        }
        let color = COLORS[self.piece.kind];
        if !self.over {
            for (x, y) in self.lowest().cells() {
                if y >= 0 {
                    let r = g.rect(x as usize, y as usize).inset(1.0);
                    c.shape(r, s / 6.0, fade(color, 0.75), dashed(1.0, 3.0, 2.0));
                }
            }
            for (x, y) in self.piece.cells() {
                if y >= 0 {
                    block(c, g.rect(x as usize, y as usize), color);
                }
            }
        }
        if self.side.w > 50.0 {
            self.draw_side(c);
        }
        if self.over {
            let title = format!("{} points", self.score);
            verdict(c, g.at, &title, "Space plays again", ACCENT);
        }
    }
}

impl Blocks {
    fn draw_side(&self, c: &mut Canvas) {
        let r = self.side;
        c.round(r, 8.0, 0xFF0A_0E22);
        let label = text(10.0, 0xFFC3_CBE0).centre();
        let value = text(17.0, WHITE).bold().centre().within(r.w - 6.0);
        c.text("NEXT", r.cx(), r.y + 14.0, label);
        let s = 13.0;
        let cells = SHAPES[self.next];
        let wide = |f: fn(&(i32, i32)) -> i32| {
            let low = cells.iter().map(f).min().unwrap_or(0) as f32;
            let high = cells.iter().map(f).max().unwrap_or(0) as f32;
            (low + high + 1.0) / 2.0
        };
        let (mx, my) = (wide(|p| p.0), wide(|p| p.1));
        for (x, y) in cells {
            let at = Rect::new(
                r.cx() + (x as f32 - mx) * s,
                r.y + 42.0 + (y as f32 - my) * s,
                s,
                s,
            );
            block(c, at, COLORS[self.next]);
        }
        let rows = [
            ("LEVEL", self.level().to_string()),
            ("ROWS", self.lines.to_string()),
            ("BEST", self.best.max(self.score).to_string()),
        ];
        for (i, (name, text_)) in rows.iter().enumerate() {
            let y = r.y + 86.0 + i as f32 * 46.0;
            c.text(name, r.cx(), y, label);
            c.text(text_, r.cx(), y + 18.0, value);
        }
    }
}

fn block(c: &mut Canvas, r: Rect, color: u32) {
    let at = r.inset(0.5);
    c.round(at, r.w / 6.0, color);
    c.round(
        Rect::new(at.x + 1.5, at.y + 1.5, at.w - 3.0, at.h * 0.22),
        r.w / 10.0,
        fade(WHITE, 0.3),
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_full_row_clears_and_scores() {
        let mut b = Blocks::new(Rng::new(1));
        b.well[SIZE - 1] = [1; SIZE];
        b.well[SIZE - 1][6..10].fill(0);
        b.piece = Piece::new(0);
        b.drop();
        assert_eq!((b.score, b.lines, b.over), (100, 1, false));
        assert!(b.well.iter().all(|r| r.iter().all(|v| *v == 0)));
    }

    #[test]
    fn a_turn_beside_the_wall_steps_aside() {
        let mut b = Blocks::new(Rng::new(1));
        b.piece = Piece::new(0);
        b.piece.y = 5;
        b.rotate();
        for _ in 0..SIZE {
            b.shift(-1);
        }
        assert!(b.piece.cells().iter().all(|p| p.0 == 0));
        b.rotate();
        assert!(b.piece.cells().iter().any(|p| p.0 == 3));
    }

    #[test]
    fn it_ends_when_a_piece_has_no_room() {
        let mut b = Blocks::new(Rng::new(3));
        for _ in 0..40 {
            b.drop();
        }
        assert!(b.over && !b.live());
        b.key(Key::Space, false);
        assert!(!b.over);
    }

    #[test]
    fn every_kind_comes_before_any_comes_again() {
        let mut b = Blocks::new(Rng::new(5));
        b.bag.clear();
        let mut seen: Vec<_> = (0..7).map(|_| b.deal()).collect();
        seen.sort_unstable();
        assert_eq!(seen, (0..7).collect::<Vec<_>>());
    }
}
