//! Bluff: put cards face down and say what they are.

use super::cards::{self, Card, Edge, Style, Table, SLIDE, THINK};
use super::{button, verdict};
use crate::canvas::{text, Canvas, Rect, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;

const PLAYERS: usize = 4;
/// How long turned-over cards lie for all to see.
const SEEN: f32 = 3.2;

#[derive(Clone, Copy)]
struct Claim {
    by: usize,
    count: usize,
    rank: u8,
}

pub struct Bluff {
    table: Table,
    hands: Vec<Vec<Card>>,
    picked: Vec<bool>,
    pile: Vec<Card>,
    /// What the next player must say.
    rank: u8,
    turn: usize,
    last: Option<Claim>,
    /// Cards a call turned over.
    open: Vec<Card>,
    winner: Option<usize>,
    note: String,
}

fn by_rank(hand: &mut [Card]) {
    hand.sort_by_key(|c| (c.rank, c.suit));
}

impl Bluff {
    pub fn new(rng: Rng) -> Self {
        let mut game = Self {
            table: Table::new(rng, PLAYERS),
            hands: Vec::new(),
            picked: Vec::new(),
            pile: Vec::new(),
            rank: 1,
            turn: 0,
            last: None,
            open: Vec::new(),
            winner: None,
            note: String::new(),
        };
        game.restart();
        game
    }

    fn put(&mut self, p: usize, which: &[usize]) {
        self.open.clear();
        let mut down = Vec::new();
        for i in which.iter().rev() {
            down.push(self.hands[p].remove(*i));
        }
        self.last = Some(Claim {
            by: p,
            count: down.len(),
            rank: self.rank,
        });
        self.pile.extend(down);
        let what = if which.len() == 1 {
            format!("one {}", cards::ranks(self.rank, false))
        } else {
            let count = ["", "", "two", "three", "four"][which.len()];
            format!("{count} {}", cards::ranks(self.rank, true))
        };
        self.note = self.table.says(p, "say", "says") + &format!(" {what}");
        self.rank = self.rank % 13 + 1;
        self.next(p);
    }
    fn next(&mut self, p: usize) {
        self.turn = (p + 1) % PLAYERS;
        self.table.wait = THINK;
        self.table.since = 0.0;
        self.picked = vec![false; self.hands[0].len()];
        self.table.step(0, self.hands[0].len());
    }
    /// Whoever put down their last cards has won when nobody calls.
    fn let_go(&mut self) -> bool {
        match self.last {
            Some(claim) if self.hands[claim.by].is_empty() => {
                self.winner = Some(claim.by);
                true
            }
            _ => false,
        }
    }
    fn call(&mut self, by: usize) {
        let Some(claim) = self.last.take() else {
            return;
        };
        self.open = self.pile.split_off(self.pile.len() - claim.count);
        let honest = self.open.iter().all(|c| c.rank == claim.rank);
        let takes = if honest { by } else { claim.by };
        let count = self.pile.len() + self.open.len();
        self.hands[takes].append(&mut self.pile);
        self.hands[takes].extend(&self.open);
        by_rank(&mut self.hands[takes]);
        let who = if claim.by == 0 {
            if honest {
                "You told the truth".into()
            } else {
                "You were bluffing".into()
            }
        } else if honest {
            format!("{} told the truth", self.table.names[claim.by])
        } else {
            format!("{} was bluffing", self.table.names[claim.by])
        };
        let takes = self.table.says(takes, "take", "takes");
        self.note = format!("{who}. {takes} {count}");
        if honest && self.hands[claim.by].is_empty() {
            self.winner = Some(claim.by);
        }
        self.turn = by;
        self.table.wait = SEEN;
        self.picked = vec![false; self.hands[0].len()];
        self.table.step(0, self.hands[0].len());
    }
    fn think(&mut self) {
        let p = self.turn;
        if let Some(claim) = self.last {
            let held = self.hands[p]
                .iter()
                .filter(|c| c.rank == claim.rank)
                .count();
            let left = self.hands[claim.by].len();
            let doubt = 0.08 + claim.count as f32 * 0.1 + if left <= 2 { 0.25 } else { 0.0 };
            if left == 0 || held + claim.count > 4 || self.table.rng.chance(doubt) {
                return self.call(p);
            }
        }
        let hand = &self.hands[p];
        let mut which: Vec<usize> = (0..hand.len())
            .filter(|i| hand[*i].rank == self.rank)
            .collect();
        if which.is_empty() {
            // Nothing true to say: one or two of whatever comes up last.
            let ahead =
                |i: &usize| (i32::from(hand[*i].rank) - i32::from(self.rank)).rem_euclid(13);
            let mut all: Vec<usize> = (0..hand.len()).collect();
            all.sort_by_key(|i| -ahead(i));
            let count = if hand.len() > 3 && self.table.rng.chance(0.25) {
                2
            } else {
                1
            };
            which = all.into_iter().take(count).collect();
            which.sort_unstable();
        }
        self.put(p, &which);
    }
    fn waiting(&self) -> bool {
        self.winner.is_none() && (self.turn != 0 || !self.open.is_empty())
    }
    fn may_call(&self) -> bool {
        self.winner.is_none() && self.turn == 0 && self.last.is_some_and(|l| l.by != 0)
    }
    fn go_on(&mut self) {
        if !self.open.is_empty() {
            self.open.clear();
            self.table.wait = THINK;
            self.note.clear();
        } else if self.turn != 0 {
            self.think();
        }
    }
    fn toggle(&mut self) {
        let at = self.table.at;
        let count = self.picked.iter().filter(|p| **p).count();
        if let Some(p) = self.picked.get_mut(at) {
            if *p || count < 4 {
                *p = !*p;
            } else {
                self.note = "Four at most".into();
            }
        }
    }
    fn lay(&mut self) {
        if self.winner.is_some() {
            return self.restart();
        }
        if self.waiting() {
            self.table.wait = 0.0;
            return;
        }
        if self.let_go() {
            return;
        }
        let mut which: Vec<usize> = (0..self.picked.len()).filter(|i| self.picked[*i]).collect();
        if which.is_empty() {
            which.push(self.table.at.min(self.hands[0].len() - 1));
        }
        self.put(0, &which);
    }
    fn fan(&self) -> Vec<Rect> {
        self.table.fan(self.hands[0].len(), 0.0, |_| 0.0)
    }
    /// Beside the pile: put down, and call.
    fn sides(&self) -> [Rect; 2] {
        let a = self.table.area;
        let (_, y) = self.table.middle();
        let y = y + 26.0;
        [
            Rect::new(a.right() - 96.0, y, 88.0, 26.0),
            Rect::new(a.x + 8.0, y, 88.0, 26.0),
        ]
    }
}

impl Game for Bluff {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: format!("{} cards", self.hands[0].len()),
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
        self.hands = (0..PLAYERS).map(|_| cards::deal(&mut pack, 13)).collect();
        for hand in &mut self.hands {
            by_rank(hand);
        }
        self.picked = vec![false; 13];
        self.pile.clear();
        self.open.clear();
        self.rank = 1;
        self.turn = 0;
        self.last = None;
        self.winner = None;
        self.note.clear();
        self.table.at = 0;
        self.table.since = 9.0;
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        let n = self.hands[0].len();
        if let Some((dx, dy)) = key.arrow() {
            // Two rows when there are many.
            let down = if n > 17 { n.div_ceil(2) as i32 } else { 0 };
            self.table.step(dx + dy * down, n);
            return true;
        }
        if again {
            return false;
        }
        match key {
            Key::Enter => self.lay(),
            Key::Space if self.winner.is_none() && !self.waiting() => self.toggle(),
            Key::Space => self.lay(),
            Key::Delete => self.picked.fill(false),
            Key::Char('B') if self.may_call() && self.open.is_empty() => self.call(0),
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.winner.is_some() || self.waiting() {
            return self.lay();
        }
        let [put, call] = self.sides();
        if put.has(x, y) {
            self.lay();
        } else if call.has(x, y) && self.may_call() {
            self.call(0);
        } else if let Some(i) = Table::hit(&self.fan(), x, y) {
            self.table.at = i;
            self.toggle();
        }
    }

    fn draw(&self, c: &mut Canvas) {
        let t = &self.table;
        t.felt(c);
        for p in 1..PLAYERS {
            let on = self.waiting() && self.turn == p && self.open.is_empty();
            t.player(c, p, &format!("{} cards", self.hands[p].len()), on, false);
        }
        let (x, y) = t.middle();
        let (w, h) = t.lying();
        if self.open.is_empty() {
            for i in 0..self.pile.len().min(9) {
                let lean = (i as f32 * 37.0) % 23.0 - 11.0;
                c.keep(|c| {
                    c.turn(lean, x, y);
                    cards::back(c, Rect::new(x - w / 2.0, y - h / 2.0, w, h), false);
                });
            }
            let count = match self.pile.len() {
                0 => String::new(),
                n => format!("{n} in the pile"),
            };
            c.text(&count, x, y + h * 0.5 + 11.0, text(10.0, WHITE).centre());
        } else {
            let n = self.open.len() as f32;
            for (i, card) in self.open.iter().enumerate() {
                let left = x + (i as f32 - n / 2.0) * (w * 0.8);
                let r = Rect::new(left, y - h / 2.0, w, h);
                cards::face(c, r, *card, Edge::None, Style::Plain);
            }
        }

        let fan = self.fan();
        let mine = self.winner.is_none() && !self.waiting();
        for (i, (r, card)) in fan.iter().zip(&self.hands[0]).enumerate() {
            let here = mine && i == t.at;
            let picked = self.picked.get(i) == Some(&true);
            let mut r = *r;
            if picked {
                r.y -= 9.0;
            }
            cards::face(c, r, *card, Edge::of(here, picked), Style::Plain);
        }
        let line = t.line(fan.first().copied().unwrap_or_else(|| t.seat(0)));
        let line = Rect::new(line.x, line.y - 6.0, line.w, line.h);
        let says = if mine {
            let say = cards::ranks(self.rank, true);
            match self.last {
                Some(_) => format!("{}. Call it, or put down {say}", self.note),
                None => format!("Put down {say}, or say you do"),
            }
        } else {
            self.note.clone()
        };
        t.note(c, line, &says);
        if mine {
            let [put, call] = self.sides();
            let label = format!("As {}  Enter", cards::ranks(self.rank, true));
            button(c, put, &label, cards::ACCENT, true);
            if self.may_call() {
                button(c, call, "Call bluff  B", cards::ACCENT, false);
            }
        }
        if let Some(p) = self.winner {
            let says = t.says(p, "are out and win", "is out and wins");
            verdict(c, t.area, &says, "Enter deals again", cards::ACCENT);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn all(g: &Bluff) -> usize {
        g.hands.iter().map(Vec::len).sum::<usize>() + g.pile.len()
    }

    #[test]
    fn a_game_keeps_every_card_and_ends() {
        let mut ended = 0;
        for seed in 0..20 {
            let mut g = Bluff::new(Rng::new(seed));
            for _ in 0..3000 {
                if g.winner.is_some() {
                    ended += 1;
                    break;
                }
                assert_eq!(all(&g), 52);
                if g.waiting() {
                    g.go_on();
                } else if g.may_call() && g.table.rng.chance(0.3) {
                    g.call(0);
                } else {
                    g.lay();
                }
            }
        }
        assert_eq!(ended, 20);
    }

    #[test]
    fn a_call_makes_the_right_one_take_the_pile() {
        let mut g = Bluff::new(Rng::new(3));
        g.hands[0] = vec![Card { rank: 1, suit: 0 }, Card { rank: 5, suit: 0 }];
        g.picked = vec![true, false];
        g.lay();
        let before = g.hands[1].len();
        g.call(1);
        assert_eq!(g.hands[1].len(), before + 1, "it was an ace");
        g.open.clear();
        g.turn = 0;
        g.rank = 9;
        g.lay();
        g.call(1);
        assert_eq!(g.hands[0].len(), 1, "a five is not a nine");
        assert!(g.winner.is_none());
    }

    #[test]
    fn an_empty_hand_nobody_doubts_wins() {
        let mut g = Bluff::new(Rng::new(3));
        g.hands[3].clear();
        g.last = Some(Claim {
            by: 3,
            count: 1,
            rank: 4,
        });
        g.lay();
        assert_eq!(g.winner, Some(3));
    }
}
