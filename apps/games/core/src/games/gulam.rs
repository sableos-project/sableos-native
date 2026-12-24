//! Gulam Choor: throw pairs, and don't be left with the odd jack.

use super::cards::{self, Card, Edge, Style, Table, SLIDE, THINK};
use super::verdict;
use crate::canvas::{text, Canvas, Rect};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;

const PLAYERS: usize = 4;
const JACK: u8 = 11;

pub struct Gulam {
    table: Table,
    hands: Vec<Vec<Card>>,
    turn: usize,
    /// The last pair thrown, face up in the middle.
    pair: Vec<Card>,
    /// Who took the last card, and from whom.
    took: Option<(usize, usize)>,
    pairs: usize,
    loser: Option<usize>,
    note: String,
}

impl Gulam {
    pub fn new(rng: Rng) -> Self {
        let mut game = Self {
            table: Table::new(rng, PLAYERS),
            hands: Vec::new(),
            turn: 0,
            pair: Vec::new(),
            took: None,
            pairs: 0,
            loser: None,
            note: String::new(),
        };
        game.restart();
        game
    }
    /// The next one round who still has cards.
    fn after(&self, p: usize) -> usize {
        (1..PLAYERS)
            .map(|i| (p + i) % PLAYERS)
            .find(|q| !self.hands[*q].is_empty())
            .unwrap_or(p)
    }
    fn take(&mut self, p: usize, index: usize) {
        let from = self.after(p);
        if from == p || self.loser.is_some() {
            return;
        }
        let index = index.min(self.hands[from].len() - 1);
        let card = self.hands[from].remove(index);
        self.table.rng.shuffle(&mut self.hands[from]);
        self.took = Some((p, from));
        self.table.since = 0.0;
        if let Some(i) = self.hands[p].iter().position(|c| c.rank == card.rank) {
            let other = self.hands[p].remove(i);
            self.pair = vec![other, card];
            self.pairs += 1;
            let throws = self.table.says(p, "throw", "throws");
            self.note = format!("{throws} a pair of {}", cards::ranks(card.rank, true));
        } else {
            self.hands[p].push(card);
            self.note = if p == 0 {
                format!("You took the {}", card.name())
            } else {
                let from = if from == 0 {
                    "you"
                } else {
                    &self.table.names[from]
                };
                format!("{} takes a card from {from}", self.table.names[p])
            };
        }
        cards::sort(&mut self.hands[0]);
        let holders: Vec<usize> = (0..PLAYERS)
            .filter(|p| !self.hands[*p].is_empty())
            .collect();
        if let [last] = holders[..] {
            self.loser = Some(last);
            return;
        }
        self.turn = self.after(p);
        self.table.wait = THINK;
        self.table.at = 0;
    }
    fn waiting(&self) -> bool {
        self.loser.is_none() && self.turn != 0
    }
    fn go_on(&mut self) {
        let from = self.after(self.turn);
        let index = self.table.rng.below(self.hands[from].len());
        self.take(self.turn, index);
    }
    fn enter(&mut self) {
        if self.loser.is_some() {
            self.restart();
        } else if self.waiting() {
            self.table.wait = 0.0;
        } else {
            self.take(0, self.table.at);
        }
    }
    /// The hand you take from, face down across the middle.
    fn theirs(&self) -> Vec<Rect> {
        let n = self.hands[self.after(0)].len();
        let (x, y) = self.table.middle();
        let (w, h) = self.table.lying();
        let step = ((self.table.area.w - 30.0 - w) / (n.max(2) - 1) as f32).min(w + 4.0);
        let left = x - (step * (n as f32 - 1.0) + w) / 2.0;
        (0..n)
            .map(|i| Rect::new(left + i as f32 * step, y - 4.0, w, h))
            .collect()
    }
}

impl Game for Gulam {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: format!("{} pairs out", self.pairs),
            note: String::new(),
        })
    }
    fn place(&mut self, area: Rect) {
        self.table.area = area;
    }
    fn live(&self) -> bool {
        self.waiting() || self.table.since < SLIDE
    }
    fn tick(&mut self, dt: f32) {
        self.table.since += dt;
        if self.waiting() {
            self.table.wait -= dt;
            if self.table.wait <= 0.0 {
                self.go_on();
            }
        }
    }
    fn restart(&mut self) {
        let mut pack = cards::pack(&mut self.table.rng, 1, 0);
        pack.retain(|c| (c.rank, c.suit) != (JACK, cards::CLUBS));
        self.hands = vec![Vec::new(); PLAYERS];
        self.pairs = 0;
        for (i, card) in pack.into_iter().enumerate() {
            let hand = &mut self.hands[i % PLAYERS];
            // Pairs go out as they come.
            if let Some(at) = hand.iter().position(|c| c.rank == card.rank) {
                hand.remove(at);
                self.pairs += 1;
            } else {
                hand.push(card);
            }
        }
        cards::sort(&mut self.hands[0]);
        self.pair.clear();
        self.took = None;
        self.loser = None;
        self.note.clear();
        self.table.at = 0;
        self.table.since = 9.0;
        self.table.wait = THINK;
        self.turn = if self.hands[0].is_empty() {
            self.after(0)
        } else {
            0
        };
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.steer() {
            self.table.step(dx + dy, self.theirs().len());
            return true;
        }
        if again || !key.go() {
            return false;
        }
        self.enter();
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.waiting() || self.loser.is_some() {
            self.enter();
        } else if let Some(i) = Table::hit(&self.theirs(), x, y) {
            self.take(0, i);
        }
    }

    fn draw(&self, c: &mut Canvas) {
        let t = &self.table;
        t.felt(c);
        let mine = !self.waiting() && self.loser.is_none();
        for p in 1..PLAYERS {
            let n = self.hands[p].len();
            let note = match n {
                0 => "safe".into(),
                1 => "1 card".into(),
                n => format!("{n} cards"),
            };
            t.player(c, p, &note, self.waiting() && self.turn == p, n == 0);
        }
        let (x, y) = t.middle();
        let (w, h) = t.lying();
        if mine {
            let from = &t.names[self.after(0)];
            let says = format!("Take one from {from}");
            c.text(&says, x, y - 16.0, text(11.0, 0xFFCF_E8DC).centre());
            for (i, r) in self.theirs().into_iter().enumerate() {
                let here = i == t.at;
                let r = if here {
                    Rect::new(r.x, r.y + 5.0, r.w, r.h)
                } else {
                    r
                };
                cards::back(c, r, here);
            }
        } else {
            for (i, card) in self.pair.iter().enumerate() {
                let r = Rect::new(x + (i as f32 - 1.0) * (w + 3.0), y - h * 0.3, w, h);
                cards::face(c, r, *card, Edge::None, Style::Plain);
            }
        }
        if let (Some((to, from)), true) = (self.took, t.since < SLIDE) {
            let at = |p: usize| {
                let s = t.seat(p);
                Rect::new(s.cx() - w / 2.0, s.cy() - h / 2.0, w, h)
            };
            cards::back(c, cards::between(at(from), at(to), t.since / SLIDE), false);
        }
        let fan = t.fan(self.hands[0].len(), 0.0, |_| 0.0);
        for (r, card) in fan.iter().zip(&self.hands[0]) {
            let lone = card.rank == JACK;
            cards::face(c, *r, *card, Edge::of(false, lone), Style::Plain);
        }
        let line = t.line(fan.first().copied().unwrap_or_else(|| t.seat(0)));
        let says = if self.hands[0].is_empty() && self.loser.is_none() {
            format!("You are out and safe. {}", self.note)
        } else {
            self.note.clone()
        };
        t.note(c, line, &says);
        if let Some(p) = self.loser {
            let says = t.says(p, "are the Gulam Choor", "is the Gulam Choor");
            verdict(c, t.area, &says, "Enter deals again", cards::ACCENT);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_last_card_is_always_a_jack() {
        for seed in 0..40 {
            let mut g = Gulam::new(Rng::new(seed));
            for _ in 0..5000 {
                if g.loser.is_some() {
                    break;
                }
                let held: usize = g.hands.iter().map(Vec::len).sum();
                assert_eq!(held + g.pairs * 2, 51);
                g.go_on();
            }
            let Some(p) = g.loser else {
                panic!("seed {seed} did not end")
            };
            assert_eq!(g.hands[p].len(), 1);
            assert_eq!(g.hands[p][0].rank, JACK);
            assert_eq!(g.pairs, 25);
        }
    }
}
