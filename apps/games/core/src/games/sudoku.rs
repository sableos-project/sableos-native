//! Sudoku. Every puzzle is made here, and has one answer.

use super::{along, button, verdict, Grid};
use crate::canvas::{fade, pen, text, Canvas, Rect, GOLD, WHITE};
use crate::game::{Bar, Extra, Game, Key};
use crate::rng::Rng;
use crate::store;

const KEEP: &str = "sudoku";
const ACCENT: u32 = 0xFF7A_D7FF;
/// How many digits an easy, a medium and a hard puzzle give.
const CLUES: [usize; 3] = [40, 33, 27];
const NAMES: [&str; 3] = ["Easy", "Medium", "Hard"];
/// The phone's number keys lie under these letters.
const LETTERS: &str = "WERSDFZXC";

type Board = [u8; 81];

fn peers(at: usize) -> impl Iterator<Item = usize> {
    let (row, col) = (at / 9, at % 9);
    (0..81).filter(move |i| {
        let (r, c) = (i / 9, i % 9);
        *i != at && (r == row || c == col || (r / 3 == row / 3 && c / 3 == col / 3))
    })
}

/// How many ways `board` can be finished, counting no further than two.
fn answers(board: &mut Board, found: &mut u32) {
    // The empty cell with the fewest digits left to try.
    let mut spot: Option<(usize, u16)> = None;
    for at in 0..81 {
        if board[at] != 0 {
            continue;
        }
        let used = peers(at).fold(0u16, |m, i| m | 1 << board[i]);
        let free = !used & 0x3FE;
        if spot.is_none_or(|(_, m)| free.count_ones() < m.count_ones()) {
            spot = Some((at, free));
        }
    }
    let Some((at, free)) = spot else {
        *found += 1;
        return;
    };
    for digit in 1..=9u8 {
        if free & (1 << digit) != 0 {
            board[at] = digit;
            answers(board, found);
            if *found > 1 {
                break;
            }
        }
    }
    board[at] = 0;
}

fn make(clues: usize, rng: &mut Rng) -> (Board, Board) {
    // A pattern that works, with its digits, rows, columns and bands mixed.
    let mut digits: Vec<u8> = (1..=9).collect();
    rng.shuffle(&mut digits);
    let mut lines = || {
        let mut bands = [0, 1, 2];
        rng.shuffle(&mut bands);
        let mut out = Vec::new();
        for b in bands {
            let mut three = [0, 1, 2];
            rng.shuffle(&mut three);
            out.extend(three.map(|i| b * 3 + i));
        }
        out
    };
    let (rows, cols) = (lines(), lines());
    let mut full = [0; 81];
    for (i, cell) in full.iter_mut().enumerate() {
        let (r, c) = (rows[i / 9], cols[i % 9]);
        *cell = digits[(r * 3 + r / 3 + c) % 9];
    }
    let mut puzzle = full;
    let mut order: Vec<usize> = (0..81).collect();
    rng.shuffle(&mut order);
    let mut left = 81;
    for at in order {
        if left <= clues {
            break;
        }
        let old = std::mem::take(&mut puzzle[at]);
        let mut found = 0;
        answers(&mut puzzle.clone(), &mut found);
        if found == 1 {
            left -= 1;
        } else {
            puzzle[at] = old;
        }
    }
    (puzzle, full)
}

pub struct Sudoku {
    puzzle: Board,
    answer: Board,
    board: Board,
    /// Small digits, a bit each.
    notes: [u16; 81],
    noting: bool,
    past: Vec<(usize, u8, u16)>,
    at: (usize, usize),
    level: usize,
    said: &'static str,
    rng: Rng,
    grid: Grid,
    pad: Rect,
}

impl Sudoku {
    pub fn new(rng: Rng) -> Self {
        let mut s = Self {
            puzzle: [0; 81],
            answer: [0; 81],
            board: [0; 81],
            notes: [0; 81],
            noting: false,
            past: Vec::new(),
            at: (4, 4),
            level: 1,
            said: "",
            rng,
            grid: Grid::default(),
            pad: Rect::default(),
        };
        if !store::read(KEEP).is_some_and(|t| s.load(&t)) {
            s.restart();
        }
        s
    }
    fn load(&mut self, text: &str) -> bool {
        let mut parts = text.trim().split('|');
        let mut board = || -> Option<Board> {
            let digits: Vec<u8> = parts
                .next()?
                .bytes()
                .map(|b| b.wrapping_sub(b'0'))
                .collect();
            digits
                .iter()
                .all(|d| *d <= 9)
                .then(|| digits.try_into().ok())
                .flatten()
        };
        let (Some(puzzle), Some(answer), Some(now)) = (board(), board(), board()) else {
            return false;
        };
        self.level = parts
            .next()
            .and_then(|l| l.parse().ok())
            .unwrap_or(1)
            .min(2);
        for (note, text) in self
            .notes
            .iter_mut()
            .zip(parts.next().unwrap_or("").split(','))
        {
            *note = text.parse().unwrap_or(0);
        }
        self.puzzle = puzzle;
        self.answer = answer;
        self.board = now;
        now != answer
    }
    fn index(&self) -> usize {
        self.at.1 * 9 + self.at.0
    }
    fn solved(&self) -> bool {
        self.board == self.answer
    }
    fn clashes(&self, at: usize) -> bool {
        self.board[at] != 0 && peers(at).any(|i| self.board[i] == self.board[at])
    }
    fn left(&self) -> usize {
        self.board.iter().filter(|d| **d == 0).count()
    }
    fn set(&mut self, digit: u8) {
        let at = self.index();
        if self.solved() {
            return;
        }
        if self.puzzle[at] != 0 {
            self.said = "That digit is given";
            return;
        }
        self.past.push((at, self.board[at], self.notes[at]));
        self.said = "";
        if self.noting && digit != 0 {
            self.board[at] = 0;
            self.notes[at] ^= 1 << digit;
            return;
        }
        self.notes[at] = 0;
        self.board[at] = if self.board[at] == digit { 0 } else { digit };
        if digit != 0 {
            // It can't be any of its neighbours now.
            for i in peers(at) {
                self.notes[i] &= !(1 << digit);
            }
        }
    }
    fn undo(&mut self) {
        match self.past.pop() {
            Some((at, digit, notes)) => {
                self.board[at] = digit;
                self.notes[at] = notes;
                self.at = (at % 9, at / 9);
                self.said = "";
            }
            None => self.said = "Nothing to undo",
        }
    }
    /// Fills in the cell under the cursor.
    fn hint(&mut self) {
        let at = self.index();
        if self.puzzle[at] == 0 && !self.solved() {
            self.past.push((at, self.board[at], self.notes[at]));
            self.board[at] = self.answer[at];
            self.notes[at] = 0;
        }
    }
    fn pad_keys(&self) -> Vec<(Rect, u8)> {
        if self.pad.w < 50.0 && self.pad.h < 50.0 {
            return Vec::new();
        }
        let p = self.pad;
        let tall = p.h > p.w;
        let mut keys = Vec::with_capacity(12);
        if tall {
            // Digits three across, and a wide button for each of the rest.
            let (w, h) = (p.w / 3.0, (p.h / 6.6).min(52.0));
            for i in 0..9 {
                let at = (p.x + (i % 3) as f32 * w, p.y + (i / 3) as f32 * h);
                keys.push((Rect::new(at.0, at.1, w, h).inset(1.5), i as u8 + 1));
            }
            let y = p.y + h * 3.0 + 4.0;
            for i in 0..3 {
                let r = Rect::new(p.x, y + i as f32 * h, p.w, h);
                keys.push((r.inset(1.5), i as u8 + 10));
            }
        } else {
            let (w, h) = (p.w / 9.0, (p.h / 2.0).min(44.0));
            for i in 0..9 {
                let r = Rect::new(p.x + i as f32 * w, p.y, w, h);
                keys.push((r.inset(1.5), i as u8 + 1));
            }
            for i in 0..3 {
                let r = Rect::new(p.x + i as f32 * w * 3.0, p.y + h, w * 3.0, h);
                keys.push((r.inset(1.5), i as u8 + 10));
            }
        }
        keys
    }
}

impl Game for Sudoku {
    fn bar(&self) -> Option<Bar> {
        let status = if self.solved() {
            "Solved".into()
        } else if !self.said.is_empty() {
            self.said.into()
        } else {
            format!("{} left", self.left())
        };
        Some(Bar {
            status,
            note: if self.noting {
                "Notes".into()
            } else {
                NAMES[self.level].into()
            },
        })
    }
    fn place(&mut self, area: Rect) {
        let side = area.w.min(area.h);
        if area.w > area.h {
            let spare = area.w - side;
            let x = if spare >= 60.0 {
                area.x
            } else {
                area.cx() - side / 2.0
            };
            self.grid = Grid::new(Rect::new(x, area.y, side, side), 9);
            self.pad = Rect::new(x + side + 6.0, area.y, (spare - 6.0).max(0.0), side);
        } else {
            self.grid = Grid::new(Rect::new(area.x, area.y, side, side), 9);
            self.pad = Rect::new(area.x, area.y + side + 6.0, side, area.h - side - 6.0);
        }
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.arrow() {
            self.at = (along(self.at.0, dx, 9), along(self.at.1, dy, 9));
            self.said = "";
            return true;
        }
        if again {
            return false;
        }
        match key {
            Key::Char(d) if d.is_ascii_digit() => self.set(d as u8 - b'0'),
            Key::Char('U') => self.undo(),
            Key::Char('T') | Key::Space => self.noting = !self.noting,
            Key::Char('H') => self.hint(),
            Key::Char(l) => match LETTERS.find(l) {
                Some(i) => self.set(i as u8 + 1),
                None => return false,
            },
            Key::Delete => self.set(0),
            Key::Enter if self.solved() => self.restart(),
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.solved() {
            self.restart();
        } else if let Some(at) = self.grid.hit(x, y) {
            self.at = at;
            self.said = "";
        } else if let Some((_, k)) = self.pad_keys().into_iter().find(|(r, _)| r.has(x, y)) {
            match k {
                10 => self.set(0),
                11 => self.noting = !self.noting,
                12 => self.undo(),
                digit => self.set(digit),
            }
        }
    }
    fn restart(&mut self) {
        (self.puzzle, self.answer) = make(CLUES[self.level], &mut self.rng);
        self.board = self.puzzle;
        self.notes = [0; 81];
        self.past.clear();
        self.noting = false;
        self.said = "";
    }
    fn option(&mut self, value: usize) {
        // A puzzle in progress stays; an untouched one is made again.
        let value = value.min(2);
        if value != self.level {
            self.level = value;
            if self.board == self.puzzle {
                self.restart();
            }
        }
    }
    fn extras(&self) -> Vec<Extra> {
        vec![("Undo", 1), ("Fill this cell", 2), ("Notes on or off", 3)]
    }
    fn act(&mut self, id: u32) {
        match id {
            1 => self.undo(),
            2 => self.hint(),
            _ => self.noting = !self.noting,
        }
    }
    fn keep(&mut self) {
        let line = |b: &Board| b.iter().map(|d| (b'0' + d) as char).collect::<String>();
        let notes: Vec<String> = self.notes.iter().map(u16::to_string).collect();
        store::write(
            KEEP,
            &format!(
                "{}|{}|{}|{}|{}",
                line(&self.puzzle),
                line(&self.answer),
                line(&self.board),
                self.level,
                notes.join(",")
            ),
        );
    }

    fn draw(&self, c: &mut Canvas) {
        let g = self.grid;
        let s = g.cell();
        c.rect(g.at, 0xFF18_223F);
        let here = self.board[self.index()];
        for at in 0..81 {
            let (col, row) = (at % 9, at / 9);
            let r = g.rect(col, row);
            let peer = row == self.at.1
                || col == self.at.0
                || (row / 3 == self.at.1 / 3 && col / 3 == self.at.0 / 3);
            let clash = self.clashes(at);
            let same = here != 0 && self.board[at] == here;
            if clash {
                c.rect(r, 0xFF3A_2430);
            } else if same {
                c.rect(r, 0xFF3A_5096);
            } else if peer {
                c.rect(r, 0xFF2C_3D75);
            }
            c.shape(r, 0.0, 0xFF2C_3A66, pen(0.5));
            let digit = self.board[at];
            if digit != 0 {
                let given = self.puzzle[at] != 0;
                let ink = if clash {
                    0xFFFF_7A6B
                } else if given {
                    WHITE
                } else {
                    ACCENT
                };
                let mut t = text(s * 0.56, ink).centre();
                t.bold = given;
                c.text(&digit.to_string(), r.cx(), r.cy(), t);
            } else if self.notes[at] != 0 {
                for d in 1..=9u16 {
                    if self.notes[at] & (1 << d) != 0 {
                        let (i, j) = ((d - 1) % 3, (d - 1) / 3);
                        c.text(
                            &d.to_string(),
                            r.x + s * (i as f32 + 0.5) / 3.0,
                            r.y + s * (j as f32 + 0.5) / 3.0,
                            text(s * 0.27, 0xFFC3_CBE0).centre(),
                        );
                    }
                }
            }
        }
        for i in 0..9 {
            let r = g.rect(i % 3 * 3, i / 3 * 3);
            c.shape(
                Rect::new(r.x, r.y, s * 3.0, s * 3.0),
                0.0,
                0xFF7A_8BC0,
                pen(1.5),
            );
        }
        if !self.solved() {
            c.frame(g.rect(self.at.0, self.at.1), 0.0, GOLD, 2.5);
        }
        for (r, k) in self.pad_keys() {
            match k {
                10 => button(c, r, "Erase", ACCENT, false),
                11 => button(c, r, "Notes", ACCENT, self.noting),
                12 => button(c, r, "Undo", ACCENT, false),
                digit => {
                    let used = self.board.iter().filter(|d| **d == digit).count();
                    c.round(r, 6.0, 0xFF18_223F);
                    c.frame(r, 6.0, 0xFF2C_3A66, 1.0);
                    let ink = if used >= 9 { fade(WHITE, 0.25) } else { WHITE };
                    c.text(
                        &digit.to_string(),
                        r.cx(),
                        r.cy(),
                        text(18.0, ink).bold().centre(),
                    );
                }
            }
        }
        if self.solved() {
            verdict(c, g.at, "Solved!", "Enter makes another", ACCENT);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_puzzle_has_one_answer_and_enough_digits() {
        for (level, clues) in CLUES.iter().enumerate() {
            let (puzzle, full) = make(*clues, &mut Rng::new(level as u64 + 11));
            let mut found = 0;
            answers(&mut puzzle.clone(), &mut found);
            assert_eq!(found, 1);
            assert!(puzzle.iter().filter(|d| **d != 0).count() >= *clues);
            for at in 0..81 {
                assert!(peers(at).all(|i| full[i] != full[at]));
                assert!(puzzle[at] == 0 || puzzle[at] == full[at]);
            }
        }
    }

    #[test]
    fn digits_go_in_and_come_out() {
        let mut s = Sudoku::new(Rng::new(2));
        let empty = s.puzzle.iter().position(|d| *d == 0).unwrap_or(0);
        s.at = (empty % 9, empty / 9);
        let right = s.answer[empty];
        s.key(Key::Char((b'0' + right) as char), false);
        assert_eq!(s.board[empty], right);
        s.key(Key::Char('U'), false);
        assert_eq!(s.board[empty], 0);
        // The number keys work without Alt.
        s.key(Key::Char('W'), false);
        assert_eq!(s.board[empty], 1);
        let given = s.puzzle.iter().position(|d| *d != 0).unwrap_or(0);
        s.at = (given % 9, given / 9);
        let before = s.board;
        s.key(Key::Delete, false);
        assert_eq!(s.board, before);
        assert_eq!(s.said, "That digit is given");
    }

    #[test]
    fn notes_clear_when_a_neighbour_takes_the_digit() {
        let mut s = Sudoku::new(Rng::new(2));
        s.puzzle = [0; 81];
        s.board = [0; 81];
        s.at = (0, 0);
        s.noting = true;
        s.set(5);
        s.set(6);
        s.noting = false;
        s.at = (5, 0);
        s.set(5);
        assert_eq!(s.notes[0], 1 << 6);
    }

    #[test]
    fn hints_can_finish_it() {
        let mut s = Sudoku::new(Rng::new(4));
        for i in 0..81 {
            s.at = (i % 9, i / 9);
            s.hint();
        }
        assert!(s.solved());
    }
}
