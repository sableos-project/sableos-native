//! Minesweeper on a 9 by 9 field with 10 mines, or more of both.

use super::{along, verdict};
use crate::canvas::{pen, text, Canvas, Path, Rect, CORAL, FILL, GOLD, WHITE};
use crate::game::{Bar, Extra, Game, Key};
use crate::rng::Rng;
use crate::store;

const KEEP: &str = "minesweeper";
const ACCENT: u32 = 0xFFFF_8A3D;
/// Columns, rows and mines.
const FIELDS: [(usize, usize, usize); 3] = [(9, 9, 10), (12, 10, 20), (16, 12, 36)];
const NUMBERS: [u32; 5] = [0xFF7A_A2FF, 0xFF8B_E04E, CORAL, 0xFFC5_8BFF, GOLD];

pub struct Mines {
    cols: usize,
    rows: usize,
    count: usize,
    mine: Vec<bool>,
    open: Vec<bool>,
    flag: Vec<bool>,
    /// Mines are laid at the first cell opened, never under it.
    laid: bool,
    burst: Option<usize>,
    at: (usize, usize),
    flagging: bool,
    level: usize,
    rng: Rng,
    area: Rect,
    felt: f32,
}

impl Mines {
    pub fn new(rng: Rng) -> Self {
        let mut m = Self {
            cols: 9,
            rows: 9,
            count: 10,
            mine: Vec::new(),
            open: Vec::new(),
            flag: Vec::new(),
            laid: false,
            burst: None,
            at: (4, 4),
            flagging: false,
            level: 0,
            rng,
            area: Rect::default(),
            felt: 0.0,
        };
        if !store::read(KEEP).is_some_and(|t| m.load(&t)) {
            m.restart();
        }
        m
    }
    fn load(&mut self, text: &str) -> bool {
        let Some((level, cells)) = text.trim().split_once('|') else {
            return false;
        };
        let level = level.parse().unwrap_or(9);
        let Some((cols, rows, count)) = FIELDS.get(level).copied() else {
            return false;
        };
        let bits: Vec<u8> = cells.bytes().map(|b| b.wrapping_sub(b'0')).collect();
        if bits.len() != cols * rows {
            return false;
        }
        (self.cols, self.rows, self.count, self.level) = (cols, rows, count, level);
        self.mine = bits.iter().map(|b| b & 1 != 0).collect();
        self.open = bits.iter().map(|b| b & 2 != 0).collect();
        self.flag = bits.iter().map(|b| b & 4 != 0).collect();
        self.laid = self.mine.contains(&true);
        self.laid && !self.won()
    }
    fn index(&self) -> usize {
        self.at.1 * self.cols + self.at.0
    }
    fn around(&self, at: usize) -> Vec<usize> {
        let (col, row) = ((at % self.cols) as i32, (at / self.cols) as i32);
        let mut out = Vec::with_capacity(8);
        for dy in -1..=1 {
            for dx in -1..=1 {
                let (x, y) = (col + dx, row + dy);
                let inside =
                    (0..self.cols as i32).contains(&x) && (0..self.rows as i32).contains(&y);
                if (dx, dy) != (0, 0) && inside {
                    out.push(y as usize * self.cols + x as usize);
                }
            }
        }
        out
    }
    fn near(&self, at: usize) -> usize {
        self.around(at).iter().filter(|i| self.mine[**i]).count()
    }
    fn won(&self) -> bool {
        self.laid && self.burst.is_none() && self.open.iter().zip(&self.mine).all(|(o, m)| *o != *m)
    }
    fn over(&self) -> bool {
        self.burst.is_some() || self.won()
    }
    fn lay(&mut self, first: usize) {
        let clear = self.around(first);
        let mut spots: Vec<usize> = (0..self.cols * self.rows)
            .filter(|i| *i != first && !clear.contains(i))
            .collect();
        self.rng.shuffle(&mut spots);
        for at in spots.into_iter().take(self.count) {
            self.mine[at] = true;
        }
        self.laid = true;
    }
    fn reveal(&mut self, at: usize) {
        if self.over() || self.flag[at] {
            return;
        }
        if !self.laid {
            self.lay(at);
        }
        if self.open[at] {
            // Around a number whose mines are all flagged, the rest open at once.
            let around = self.around(at);
            let flagged = around.iter().filter(|i| self.flag[**i]).count();
            if flagged == self.near(at) {
                for i in around {
                    if !self.open[i] {
                        self.dig(i);
                    }
                }
            }
        } else {
            self.dig(at);
        }
        if self.won() {
            self.felt = 0.5;
        }
    }
    fn dig(&mut self, at: usize) {
        let mut todo = vec![at];
        while let Some(at) = todo.pop() {
            if self.open[at] || self.flag[at] {
                continue;
            }
            if self.mine[at] {
                self.burst = Some(at);
                self.felt = 1.0;
                return;
            }
            self.open[at] = true;
            if self.near(at) == 0 {
                todo.extend(self.around(at));
            }
        }
    }
    fn mark(&mut self, at: usize) {
        if !self.over() && !self.open[at] {
            self.flag[at] = !self.flag[at];
        }
    }
    fn cell(&self) -> f32 {
        (self.area.w / self.cols as f32).min(self.area.h / self.rows as f32)
    }
    fn field(&self) -> Rect {
        let s = self.cell();
        let (w, h) = (s * self.cols as f32, s * self.rows as f32);
        Rect::new(self.area.cx() - w / 2.0, self.area.cy() - h / 2.0, w, h)
    }
}

impl Game for Mines {
    fn bar(&self) -> Option<Bar> {
        let flags = self.flag.iter().filter(|f| **f).count();
        Some(Bar {
            status: if self.won() {
                "Cleared!".into()
            } else if self.burst.is_some() {
                "Boom!".into()
            } else {
                format!("{} mines left", self.count as i32 - flags as i32)
            },
            note: if self.flagging {
                "tap flags".into()
            } else {
                String::new()
            },
        })
    }
    fn place(&mut self, area: Rect) {
        self.area = area;
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.steer() {
            self.at = (
                along(self.at.0, dx, self.cols),
                along(self.at.1, dy, self.rows),
            );
        } else if again {
            return false;
        } else if key.go() {
            if self.over() {
                self.restart();
            } else {
                self.reveal(self.index());
            }
        } else if matches!(key, Key::Char('F' | 'G')) {
            self.mark(self.index());
        } else {
            return false;
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.over() {
            return self.restart();
        }
        let f = self.field();
        if f.has(x, y) {
            let s = self.cell();
            self.at = (
                (((x - f.x) / s) as usize).min(self.cols - 1),
                (((y - f.y) / s) as usize).min(self.rows - 1),
            );
            if self.flagging && !self.open[self.index()] {
                self.mark(self.index());
            } else {
                self.reveal(self.index());
            }
        }
    }
    fn restart(&mut self) {
        (self.cols, self.rows, self.count) = FIELDS[self.level];
        let n = self.cols * self.rows;
        self.mine = vec![false; n];
        self.open = vec![false; n];
        self.flag = vec![false; n];
        self.laid = false;
        self.burst = None;
        self.at = (self.cols / 2, self.rows / 2);
    }
    fn option(&mut self, value: usize) {
        let value = value.min(FIELDS.len() - 1);
        if value != self.level {
            self.level = value;
            self.restart();
        }
    }
    fn extras(&self) -> Vec<Extra> {
        vec![(
            if self.flagging {
                "Tapping reveals"
            } else {
                "Tapping flags"
            },
            1,
        )]
    }
    fn act(&mut self, _id: u32) {
        self.flagging = !self.flagging;
    }
    fn keep(&mut self) {
        if self.over() || !self.laid {
            return store::forget(KEEP);
        }
        let cells: String = (0..self.mine.len())
            .map(|i| {
                let bits = u8::from(self.mine[i])
                    | u8::from(self.open[i]) << 1
                    | u8::from(self.flag[i]) << 2;
                (b'0' + bits) as char
            })
            .collect();
        store::write(KEEP, &format!("{}|{cells}", self.level));
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.felt)
    }

    fn draw(&self, c: &mut Canvas) {
        let f = self.field();
        let s = self.cell();
        for i in 0..self.mine.len() {
            let r = Rect::new(
                f.x + (i % self.cols) as f32 * s,
                f.y + (i / self.cols) as f32 * s,
                s,
                s,
            );
            let shown = self.over() && self.mine[i];
            if self.open[i] {
                c.rect(r, 0xFF0F_1528);
                c.shape(r, 0.0, 0xFF3A_4A80, pen(0.5));
                let n = self.near(i);
                if n > 0 {
                    let ink = NUMBERS[(n - 1).min(4)];
                    c.text(
                        &n.to_string(),
                        r.cx(),
                        r.cy(),
                        text(s * 0.6, ink).bold().centre(),
                    );
                }
            } else {
                let fill = if self.burst == Some(i) {
                    CORAL
                } else {
                    0xFF3A_4A80
                };
                c.round(r.inset(0.5), 3.0, fill);
                c.frame(r.inset(0.5), 3.0, 0xFF52_66A8, 1.0);
                if shown {
                    mine(c, r, if self.won() { 0xFF8B_E04E } else { 0xFF0F_1528 });
                } else if self.flag[i] {
                    pennant(c, r);
                }
            }
        }
        if !self.over() {
            let r = Rect::new(f.x + self.at.0 as f32 * s, f.y + self.at.1 as f32 * s, s, s);
            c.frame(r, 3.0, GOLD, 2.5);
        }
        if self.won() {
            verdict(c, f, "Field cleared!", "Space lays another", ACCENT);
        } else if self.burst.is_some() {
            verdict(c, f, "That was a mine", "Space lays another field", CORAL);
        }
    }
}

fn mine(c: &mut Canvas, r: Rect, color: u32) {
    let d = r.w * 0.22;
    c.circle(r.cx(), r.cy(), d, color);
    for i in 0..4 {
        let a = (i as f32 * 45.0).to_radians();
        let (x, y) = (a.cos() * d * 1.55, a.sin() * d * 1.55);
        c.line(
            r.cx() - x,
            r.cy() - y,
            r.cx() + x,
            r.cy() + y,
            color,
            pen(d * 0.35),
        );
    }
    c.circle(r.cx() - d * 0.3, r.cy() - d * 0.3, d * 0.22, WHITE);
}

fn pennant(c: &mut Canvas, r: Rect) {
    let s = r.w;
    c.line(
        r.x + s * 0.38,
        r.y + s * 0.2,
        r.x + s * 0.38,
        r.y + s * 0.8,
        WHITE,
        pen(s * 0.07),
    );
    let mut p = Path::new();
    p.to(r.x + s * 0.38, r.y + s * 0.2)
        .line(r.x + s * 0.78, r.y + s * 0.37)
        .line(r.x + s * 0.38, r.y + s * 0.54)
        .close();
    c.path(&p, ACCENT, FILL);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_first_cell_is_never_a_mine() {
        for seed in 0..30 {
            let mut m = Mines::new(Rng::new(seed));
            m.reveal(m.index());
            assert!(m.burst.is_none());
            assert_eq!(m.mine.iter().filter(|b| **b).count(), 10);
            // Nothing is near the first, so its neighbours open too.
            assert!(m.open.iter().filter(|o| **o).count() >= 9);
        }
    }

    #[test]
    fn opening_every_safe_cell_wins() {
        let mut m = Mines::new(Rng::new(3));
        m.reveal(0);
        for i in 0..81 {
            if !m.mine[i] && !m.open[i] {
                m.reveal(i);
            }
        }
        assert!(m.won());
        assert!(m.key(Key::Enter, false));
        assert!(!m.laid);
    }

    #[test]
    fn a_flag_holds_a_cell_shut_and_a_mine_ends_it() {
        let mut m = Mines::new(Rng::new(3));
        m.reveal(0);
        let bad = m.mine.iter().position(|b| *b).unwrap_or(0);
        m.mark(bad);
        m.reveal(bad);
        assert!(m.burst.is_none());
        m.mark(bad);
        m.reveal(bad);
        assert_eq!(m.burst, Some(bad));
    }

    #[test]
    fn a_number_with_its_mines_flagged_opens_the_rest() {
        let mut m = Mines::new(Rng::new(3));
        m.reveal(0);
        let at = (0..81)
            .find(|i| m.open[*i] && m.near(*i) > 0)
            .unwrap_or_default();
        for i in m.around(at) {
            if m.mine[i] {
                m.mark(i);
            }
        }
        m.reveal(at);
        assert!(m.burst.is_none());
        assert!(m.around(at).iter().all(|i| m.open[*i] || m.mine[*i]));
    }
}
