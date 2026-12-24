//! Words: find the hidden five-letter word in six guesses.

use super::{verdict, Grid};
use crate::canvas::{text, Canvas, Rect, GOLD, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;
use crate::store;

const KEEP: &str = "words";
const LENGTH: usize = 5;
const GUESSES: usize = 6;
const ACCENT: u32 = 0xFF2F_D0B5;
const FIELD: u32 = 0xFF14_1428;
const ROWS: [&str; 3] = ["QWERTYUIOP", "ASDFGHJKL", "<ZXCVBNM>"];

#[derive(Clone, Copy, PartialEq, Debug)]
enum Mark {
    Absent,
    Elsewhere,
    Right,
}

impl Mark {
    fn fill(self) -> u32 {
        match self {
            Mark::Right => 0xFF2F_D0B5,
            Mark::Elsewhere => 0xFFFF_8A3D,
            Mark::Absent => 0xFF5A_5F70,
        }
    }
    fn ink(self) -> u32 {
        if self == Mark::Absent {
            WHITE
        } else {
            FIELD
        }
    }
}

fn answers() -> Vec<&'static str> {
    include_str!("words.txt").split_whitespace().collect()
}

/// A repeated letter counts as elsewhere only as often as the answer has it.
fn marks(guess: &str, answer: &str) -> [Mark; LENGTH] {
    let (guess, answer) = (guess.as_bytes(), answer.as_bytes());
    let mut out = [Mark::Absent; LENGTH];
    let mut spare = [0i32; 256];
    for i in 0..LENGTH {
        if guess[i] == answer[i] {
            out[i] = Mark::Right;
        } else {
            spare[answer[i] as usize] += 1;
        }
    }
    for i in 0..LENGTH {
        if out[i] == Mark::Absent && spare[guess[i] as usize] > 0 {
            spare[guess[i] as usize] -= 1;
            out[i] = Mark::Elsewhere;
        }
    }
    out
}

pub struct Words {
    answer: String,
    guesses: Vec<String>,
    typing: String,
    /// Words found in a row.
    run: i64,
    rng: Rng,
    area: Rect,
}

impl Words {
    pub fn new(rng: Rng) -> Self {
        let mut w = Self {
            answer: String::new(),
            guesses: Vec::new(),
            typing: String::new(),
            run: store::number("words.run"),
            rng,
            area: Rect::default(),
        };
        if !store::read(KEEP).is_some_and(|t| w.load(&t)) {
            w.restart();
        }
        w
    }
    fn load(&mut self, text: &str) -> bool {
        let mut words = text.split_whitespace().map(String::from);
        let Some(answer) = words.next() else {
            return false;
        };
        let guesses: Vec<String> = words.collect();
        let whole = |w: &String| w.len() == LENGTH && w.bytes().all(|b| b.is_ascii_uppercase());
        if !whole(&answer) || !guesses.iter().all(whole) {
            return false;
        }
        self.answer = answer;
        self.guesses = guesses;
        !self.over()
    }
    fn won(&self) -> bool {
        self.guesses.last() == Some(&self.answer)
    }
    fn over(&self) -> bool {
        self.won() || self.guesses.len() >= GUESSES
    }
    fn type_(&mut self, letter: char) {
        if !self.over() && self.typing.len() < LENGTH {
            self.typing.push(letter);
        }
    }
    fn guess(&mut self) {
        if self.over() {
            return self.restart();
        }
        if self.typing.len() == LENGTH {
            self.guesses.push(std::mem::take(&mut self.typing));
            if self.over() {
                self.run = if self.won() { self.run + 1 } else { 0 };
                store::write("words.run", &self.run.to_string());
            }
        }
    }
    /// The best each letter has done.
    fn known(&self, letter: char) -> Option<Mark> {
        let mut best = None;
        for guess in &self.guesses {
            for (l, mark) in guess.chars().zip(marks(guess, &self.answer)) {
                if l == letter && best.is_none_or(|b| mark as u8 > b as u8) {
                    best = Some(mark);
                }
            }
        }
        best
    }
    /// The tiles, then the keys: under the tiles on a tall screen, beside them
    /// on a square one.
    fn parts(&self) -> (Grid, Rect) {
        let a = self.area;
        if a.h > a.w * 1.2 {
            let side = (a.h - 150.0).min(a.w * 1.15);
            let w = side * LENGTH as f32 / GUESSES as f32;
            let tiles = Rect::new(a.cx() - w / 2.0, a.y, w, side);
            (
                Grid::new(tiles, LENGTH),
                Rect::new(a.x, a.bottom() - 140.0, a.w, 140.0),
            )
        } else {
            let w = a.h * LENGTH as f32 / GUESSES as f32;
            let keys = Rect::new(a.x + w + 8.0, a.y, a.w - w - 8.0, a.h);
            (Grid::new(Rect::new(a.x, a.y, w, a.h), LENGTH), keys)
        }
    }
    fn keys(&self) -> Vec<(Rect, char)> {
        let (_, k) = self.parts();
        let mut out = Vec::new();
        if k.w > 250.0 {
            let (w, h) = (k.w / 10.0, k.h / 3.0);
            for (row, letters) in ROWS.iter().enumerate() {
                let n = letters.len() as f32;
                let x = k.cx() - n * w / 2.0;
                for (i, l) in letters.chars().enumerate() {
                    out.push((
                        Rect::new(x + i as f32 * w, k.y + row as f32 * h, w, h).inset(1.5),
                        l,
                    ));
                }
            }
        } else {
            // A narrow strip: the alphabet in columns, only to look at and tap.
            let across = 4;
            let (w, h) = (k.w / across as f32, k.h / 7.0);
            for (i, l) in ('A'..='Z').chain(['<', '>']).enumerate() {
                let r = Rect::new(
                    k.x + (i % across) as f32 * w,
                    k.y + (i / across) as f32 * h,
                    w,
                    h,
                );
                out.push((r.inset(1.5), l));
            }
        }
        out
    }
}

impl Game for Words {
    fn bar(&self) -> Option<Bar> {
        let status = if self.won() {
            "Got it".into()
        } else if self.over() {
            format!("It was {}", self.answer)
        } else {
            format!("Guess {} of {GUESSES}", self.guesses.len() + 1)
        };
        Some(Bar {
            status,
            note: format!("{} in a row", self.run),
        })
    }
    fn place(&mut self, area: Rect) {
        self.area = area;
    }
    fn letters(&self) -> bool {
        true
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        match key {
            Key::Char(l) if l.is_ascii_uppercase() && !again => self.type_(l),
            Key::Delete => {
                self.typing.pop();
            }
            Key::Enter if !again => self.guess(),
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        match self.keys().into_iter().find(|(r, _)| r.has(x, y)) {
            Some((_, '<')) => {
                self.typing.pop();
            }
            Some((_, '>')) => self.guess(),
            Some((_, l)) => self.type_(l),
            None if self.over() => self.restart(),
            None => {}
        }
    }
    fn restart(&mut self) {
        let all = answers();
        self.answer = (*self.rng.pick(&all)).into();
        self.guesses.clear();
        self.typing.clear();
    }
    fn keep(&mut self) {
        if self.over() || self.guesses.is_empty() {
            store::forget(KEEP);
        } else {
            store::write(KEEP, &format!("{} {}", self.answer, self.guesses.join(" ")));
        }
    }

    fn draw(&self, c: &mut Canvas) {
        let (g, _) = self.parts();
        let h = g.at.h / GUESSES as f32;
        for row in 0..GUESSES {
            let guess = self.guesses.get(row);
            let typing = row == self.guesses.len() && !self.over();
            let letters: Vec<char> = match guess {
                Some(g) => g.chars().collect(),
                None if typing => self.typing.chars().collect(),
                None => Vec::new(),
            };
            let scored = guess.map(|g| marks(g, &self.answer));
            for i in 0..LENGTH {
                let r = Rect::new(
                    g.at.x + i as f32 * g.cell(),
                    g.at.y + row as f32 * h,
                    g.cell(),
                    h,
                )
                .inset(2.0);
                let mark = scored.map(|m| m[i]);
                c.round(r, 5.0, mark.map_or(0xFF26_2B4A, Mark::fill));
                if mark.is_none() {
                    let next = typing && i == self.typing.len();
                    let (color, w) = if next {
                        (GOLD, 2.5)
                    } else {
                        (0xFF33_407A, 1.0)
                    };
                    c.frame(r, 5.0, color, w);
                }
                if let Some(l) = letters.get(i) {
                    let ink = mark.map_or(WHITE, Mark::ink);
                    c.text(
                        &l.to_string(),
                        r.cx(),
                        r.cy(),
                        text(h * 0.5, ink).bold().centre(),
                    );
                }
            }
        }
        for (r, l) in self.keys() {
            let mark = self.known(l);
            c.round(r, 4.0, mark.map_or(0xFF26_2B4A, Mark::fill));
            c.frame(r, 4.0, mark.map_or(0xFF33_407A, Mark::fill), 1.0);
            let ink = mark.map_or(WHITE, Mark::ink);
            let label = match l {
                '<' => "Del".to_string(),
                '>' => "OK".to_string(),
                l => l.to_string(),
            };
            let size = if label.len() > 1 { 9.0 } else { 14.0 };
            c.text(&label, r.cx(), r.cy(), text(size, ink).bold().centre());
        }
        if self.won() {
            verdict(c, g.at, &self.answer, "Enter plays again", ACCENT);
        } else if self.over() {
            let title = format!("It was {}", self.answer);
            verdict(c, g.at, &title, "Enter plays again", 0xFFFF_8A3D);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use Mark::{Absent, Elsewhere, Right};

    #[test]
    fn a_letter_counts_only_as_often_as_the_answer_has_it() {
        assert_eq!(
            marks("ALLOW", "LABEL"),
            [Elsewhere, Elsewhere, Elsewhere, Absent, Absent]
        );
        assert_eq!(
            marks("SPEED", "THREE"),
            [Absent, Absent, Elsewhere, Right, Absent]
        );
        assert_eq!(marks("CRANE", "CRANE"), [Right; 5]);
    }

    #[test]
    fn typing_guessing_and_winning() {
        let mut w = Words::new(Rng::new(1));
        w.answer = "CRANE".into();
        let say = |w: &mut Words, word: &str| {
            for l in word.chars() {
                w.key(Key::Char(l), false);
            }
            w.key(Key::Enter, false);
        };
        say(&mut w, "CAT");
        assert!(w.guesses.is_empty() && w.typing == "CAT");
        w.key(Key::Delete, false);
        w.key(Key::Delete, false);
        say(&mut w, "LOUD");
        assert_eq!(w.guesses, ["CLOUD"]);
        assert_eq!(w.known('C'), Some(Right));
        say(&mut w, "CRANE");
        assert!(w.won());
        w.key(Key::Enter, false);
        assert!(w.guesses.is_empty());
    }

    #[test]
    fn every_answer_has_five_letters() {
        assert!(answers().len() > 300);
        assert!(answers().iter().all(|w| w.len() == LENGTH));
    }
}
