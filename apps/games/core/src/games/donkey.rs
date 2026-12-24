//! Donkey: pass cards round until somebody has four alike, then grab a spoon.

use super::cards::{self, Card, Edge, Style, Table, SLIDE};
use super::{button, verdict};
use crate::canvas::{fade, pen, round_pen, text, Canvas, Paint, Rect, BLACK, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;

const PLAYERS: usize = 4;
const WORD: &str = "DONKEY";

#[derive(Clone, Copy, Debug, PartialEq)]
enum Phase {
    Pass,
    Grab,
    RoundOver,
    Over,
}

pub struct Donkey {
    table: Table,
    hands: Vec<Vec<Card>>,
    letters: [usize; PLAYERS],
    grabbed: Vec<usize>,
    /// When each of the others gets to a spoon.
    quick: [f32; PLAYERS],
    since_four: f32,
    phase: Phase,
    note: String,
    trembled: f32,
}

fn four(hand: &[Card]) -> bool {
    hand.iter().all(|c| c.rank == hand[0].rank)
}

impl Donkey {
    pub fn new(rng: Rng) -> Self {
        let mut game = Self {
            table: Table::new(rng, PLAYERS),
            hands: Vec::new(),
            letters: [0; PLAYERS],
            grabbed: Vec::new(),
            quick: [0.0; PLAYERS],
            since_four: 0.0,
            phase: Phase::Pass,
            note: String::new(),
            trembled: 0.0,
        };
        game.deal();
        game
    }
    fn deal(&mut self) {
        let mut ranks: Vec<u8> = (1..=13).collect();
        loop {
            self.table.rng.shuffle(&mut ranks);
            let four_each = ranks[..PLAYERS].iter();
            let mut pack: Vec<Card> = four_each
                .flat_map(|rank| (0..4).map(|suit| Card { rank: *rank, suit }))
                .collect();
            self.table.rng.shuffle(&mut pack);
            self.hands = (0..PLAYERS).map(|_| cards::deal(&mut pack, 4)).collect();
            if !self.hands.iter().any(|h| four(h)) {
                break;
            }
        }
        cards::sort(&mut self.hands[0]);
        self.grabbed.clear();
        self.phase = Phase::Pass;
        self.note.clear();
        self.table.at = 0;
        self.table.since = 9.0;
    }

    fn give(&mut self, p: usize) -> usize {
        // Keep the rank there is most of, and pass the one there is least of.
        let hand = &self.hands[p];
        let count = |i: usize| hand.iter().filter(|c| c.rank == hand[i].rank).count();
        let fewest = (0..4).map(count).min().unwrap_or(1);
        let of: Vec<usize> = (0..4).filter(|i| count(*i) == fewest).collect();
        *self.table.rng.pick(&of)
    }
    fn pass(&mut self, mine: usize) {
        let which: Vec<usize> = (0..PLAYERS)
            .map(|p| if p == 0 { mine } else { self.give(p) })
            .collect();
        let given: Vec<Card> = which
            .iter()
            .enumerate()
            .map(|(p, i)| self.hands[p].remove(*i))
            .collect();
        for (p, card) in given.into_iter().enumerate() {
            self.hands[(p + 1) % PLAYERS].push(card);
        }
        cards::sort(&mut self.hands[0]);
        self.table.since = 0.0;
        self.note.clear();
        if self.hands.iter().any(|h| four(h)) {
            self.phase = Phase::Grab;
            self.since_four = 0.0;
            for p in 1..PLAYERS {
                self.quick[p] = if four(&self.hands[p]) {
                    self.table.rng.range(0.6, 1.1)
                } else {
                    self.table.rng.range(1.4, 2.8)
                };
            }
            if four(&self.hands[0]) {
                self.note = "Four alike! Grab a spoon".into();
            }
        }
    }
    fn letter(&mut self, p: usize, over: Phase) {
        self.letters[p] += 1;
        self.trembled = if p == 0 { 1.0 } else { 0.4 };
        self.phase = if self.letters[p] >= WORD.len() {
            Phase::Over
        } else {
            over
        };
    }
    fn grab(&mut self, p: usize) {
        if self.grabbed.contains(&p) || matches!(self.phase, Phase::RoundOver | Phase::Over) {
            return;
        }
        if !four(&self.hands[p]) && self.grabbed.is_empty() {
            let phase = self.phase;
            self.note = self.table.says(p, "grabbed", "grabbed") + " too soon: a letter";
            return self.letter(p, phase);
        }
        self.grabbed.push(p);
        self.trembled = 0.3;
        self.note = self.table.says(p, "have a spoon", "has a spoon");
        if self.grabbed.len() == PLAYERS - 1 {
            let left = (0..PLAYERS)
                .find(|p| !self.grabbed.contains(p))
                .unwrap_or(0);
            self.letter(left, Phase::RoundOver);
            self.note = self.table.says(left, "have no spoon", "has no spoon");
        }
    }
    fn enter(&mut self) {
        match self.phase {
            Phase::Pass => self.pass(self.table.at.min(3)),
            Phase::Grab => self.grab(0),
            Phase::RoundOver => self.deal(),
            Phase::Over => self.restart(),
        }
    }
    fn fan(&self) -> Vec<Rect> {
        self.table.fan(4, 0.0, |_| 0.0)
    }
    fn spoon_button(&self) -> Rect {
        let (x, y) = self.table.middle();
        Rect::new(x - 68.0, y + 25.0, 136.0, 25.0)
    }
    fn spelt(&self, p: usize) -> String {
        match self.letters[p] {
            0 => "no letters".into(),
            n => WORD[..n].into(),
        }
    }
}

fn spoon(c: &mut Canvas, x: f32, y: f32, s: f32) {
    let steel = [0xFFF4_F7FB, 0xFFB7_C2D0, 0xFF7E_8A9C];
    c.line(
        x + s * 0.06,
        y,
        x + s * 0.06,
        y + s * 1.1,
        fade(BLACK, 0.25),
        round_pen(s * 0.16),
    );
    c.line(x, y, x, y + s * 1.05, 0xFFC4_CEDA, round_pen(s * 0.15));
    let bowl = Rect::new(x - s * 0.3, y - s * 0.85, s * 0.6, s * 0.95);
    c.oval(
        bowl,
        Paint::line(bowl.x, bowl.y, bowl.right(), bowl.bottom(), &steel),
        crate::canvas::FILL,
    );
    c.oval(bowl, 0xFF6D_7889, pen(0.8));
}

impl Game for Donkey {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: self.spelt(0),
            note: String::new(),
        })
    }
    fn place(&mut self, area: Rect) {
        self.table.area = area;
    }
    fn live(&self) -> bool {
        self.phase == Phase::Grab || self.table.since < SLIDE
    }
    fn tick(&mut self, dt: f32) {
        self.table.since += dt;
        if self.phase == Phase::Grab {
            self.since_four += dt;
            for p in 1..PLAYERS {
                let first = four(&self.hands[p]) || !self.grabbed.is_empty();
                if self.phase == Phase::Grab && first && self.since_four >= self.quick[p] {
                    self.grab(p);
                }
            }
        }
    }
    fn restart(&mut self) {
        self.letters = [0; PLAYERS];
        self.deal();
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.trembled)
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.steer() {
            self.table.step(dx + dy, 4);
            return true;
        }
        if again {
            return false;
        }
        match key {
            Key::Space if matches!(self.phase, Phase::Pass | Phase::Grab) => self.grab(0),
            Key::Enter | Key::Space => self.enter(),
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if matches!(self.phase, Phase::RoundOver | Phase::Over) {
            return self.enter();
        }
        let (mx, my) = self.table.middle();
        let spoons = Rect::new(mx - 60.0, my - 34.0, 120.0, 90.0);
        if spoons.has(x, y) {
            self.grab(0);
        } else if let Some(i) = Table::hit(&self.fan(), x, y) {
            if self.phase == Phase::Pass {
                if self.table.at == i {
                    self.pass(i);
                } else {
                    self.table.at = i;
                }
            }
        }
    }

    fn draw(&self, c: &mut Canvas) {
        let t = &self.table;
        t.felt(c);
        let done = matches!(self.phase, Phase::RoundOver | Phase::Over);
        for p in 1..PLAYERS {
            t.player(c, p, &self.spelt(p), self.grabbed.contains(&p), false);
            let seat = t.seat(p);
            if self.grabbed.contains(&p) {
                spoon(c, seat.cx(), seat.bottom() + 20.0, 17.0);
            } else if done && four(&self.hands[p]) {
                c.text(
                    "four alike",
                    seat.cx(),
                    seat.bottom() + 10.0,
                    text(10.0, WHITE).centre(),
                );
            }
        }
        let (x, y) = t.middle();
        let left = PLAYERS - 1 - self.grabbed.len().min(PLAYERS - 1);
        for i in 0..left {
            let dx = (i as f32 - (left as f32 - 1.0) / 2.0) * 30.0;
            spoon(c, x + dx, y - 6.0, 26.0);
        }
        if !done {
            let hot = self.phase == Phase::Grab
                && (four(&self.hands[0]) || !self.grabbed.is_empty())
                && !self.grabbed.contains(&0);
            button(
                c,
                self.spoon_button(),
                "Grab a spoon  Space",
                cards::ACCENT,
                hot,
            );
        }

        let fan = self.fan();
        for (i, (r, card)) in fan.iter().zip(&self.hands[0]).enumerate() {
            let here = self.phase == Phase::Pass && i == t.at.min(3);
            let mut r = *r;
            if here {
                r.y -= 7.0;
            }
            cards::face(c, r, *card, Edge::of(here, false), Style::Plain);
        }
        if t.since < SLIDE {
            // Each one's card on its way to the left.
            let (w, h) = (24.0, 33.0);
            for p in 0..PLAYERS {
                let at = |p: usize| {
                    let s = t.seat(p);
                    Rect::new(s.cx() - w / 2.0, s.cy() - h / 2.0, w, h)
                };
                let r = cards::between(at(p), at((p + 1) % PLAYERS), t.since / SLIDE);
                cards::back(c, r, false);
            }
        }
        let line = t.line(fan[0]);
        let says = match self.phase {
            _ if !self.note.is_empty() => self.note.clone(),
            Phase::Pass => format!("Pick a card to pass to {}", t.names[1]),
            _ => String::new(),
        };
        t.note(c, line, &says);
        if let Phase::Over = self.phase {
            let who = self.letters.iter().position(|n| *n >= WORD.len());
            let says = t.says(who.unwrap_or(0), "are the donkey", "is the donkey");
            verdict(c, t.area, &says, "Enter starts again", cards::ACCENT);
        } else if done {
            let r = Rect::new(t.area.cx() - 80.0, fan[0].y - 58.0, 160.0, 26.0);
            button(c, r, "Next round  Enter", cards::ACCENT, true);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn passing_and_grabbing_ends_with_a_donkey() {
        for seed in 0..20 {
            let mut g = Donkey::new(Rng::new(seed));
            for _ in 0..60_000 {
                match g.phase {
                    Phase::Over => break,
                    Phase::RoundOver => g.enter(),
                    Phase::Grab => {
                        if g.table.rng.chance(0.02) && !g.grabbed.is_empty() {
                            g.grab(0);
                        }
                        if four(&g.hands[0]) {
                            g.grab(0);
                        }
                        g.tick(0.05);
                    }
                    Phase::Pass => {
                        let i = g.give(0);
                        g.pass(i);
                        assert!(g.hands.iter().all(|h| h.len() == 4));
                    }
                }
            }
            assert_eq!(g.phase, Phase::Over);
            assert_eq!(g.letters.iter().filter(|n| **n == 6).count(), 1);
        }
    }

    #[test]
    fn grabbing_too_soon_costs_a_letter() {
        let mut g = Donkey::new(Rng::new(1));
        g.grab(0);
        assert_eq!((g.letters[0], g.phase), (1, Phase::Pass));
        assert_eq!(g.spelt(0), "D");
    }

    #[test]
    fn the_one_without_a_spoon_gets_a_letter() {
        let mut g = Donkey::new(Rng::new(1));
        g.phase = Phase::Grab;
        g.hands[2] = (0..4).map(|suit| Card { rank: 5, suit }).collect();
        g.grab(2);
        g.grab(0);
        g.grab(3);
        assert_eq!(g.letters, [0, 1, 0, 0]);
        assert_eq!(g.phase, Phase::RoundOver);
    }
}
