//! Teen Patti: three cards each, for practice chips that are worth nothing.

use super::cards::{self, Card, Edge, Style, Table, SLIDE, THINK};
use crate::canvas::{text, Canvas, Paint, Rect, GOLD, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;
use crate::store;

const KEEP: &str = "teenpatti";
const PLAYERS: usize = 4;
const BOOT: i32 = 20;
const START: i32 = 1000;
const MOST: i32 = BOOT * 32;
/// The others stop raising each other after this many moves.
const LONGEST: u32 = 200;

#[derive(Clone, Copy, Debug, PartialEq)]
enum Act {
    Chaal,
    Raise,
    Show,
    Pack,
}
const ACTS: [Act; 4] = [Act::Chaal, Act::Raise, Act::Show, Act::Pack];

pub struct TeenPatti {
    table: Table,
    hands: Vec<Vec<Card>>,
    chips: Vec<i32>,
    seen: [bool; PLAYERS],
    packed: [bool; PLAYERS],
    did: [String; PLAYERS],
    pot: i32,
    stake: i32,
    turn: usize,
    moves: u32,
    winner: Option<usize>,
    shown: bool,
    note: String,
}

/// What a hand of three is worth: a trail over a pure sequence, a sequence, a
/// colour, a pair and the high cards.
fn worth(hand: &[Card]) -> (u32, [u32; 3]) {
    let mut ranks: Vec<u8> = hand.iter().map(|c| c.rank).collect();
    ranks.sort_unstable();
    let mut high: Vec<u32> = hand.iter().map(|c| c.high()).collect();
    high.sort_unstable_by(|a, b| b.cmp(a));
    let by_height = [high[0], high[1], high[2]];
    let colour = hand.iter().all(|c| c.suit == hand[0].suit);
    let run = match ranks[..] {
        [1, 12, 13] => 15,
        [1, 2, 3] => 14,
        [a, b, c] if b == a + 1 && c == b + 1 => u32::from(c),
        _ => 0,
    };
    if ranks[0] == ranks[2] {
        (6, by_height)
    } else if run > 0 {
        (if colour { 5 } else { 4 }, [run, 0, 0])
    } else if colour {
        (3, by_height)
    } else if high[0] == high[1] || high[1] == high[2] {
        let other = if high[0] == high[1] { high[2] } else { high[0] };
        (2, [high[1], other, 0])
    } else {
        (1, by_height)
    }
}

fn kind(hand: &[Card]) -> &'static str {
    [
        "",
        "a high card",
        "a pair",
        "a colour",
        "a sequence",
        "a pure sequence",
        "a trail",
    ][worth(hand).0 as usize]
}

impl TeenPatti {
    pub fn new(rng: Rng) -> Self {
        let mut game = Self {
            table: Table::new(rng, PLAYERS),
            hands: Vec::new(),
            chips: vec![START; PLAYERS],
            seen: [false; PLAYERS],
            packed: [false; PLAYERS],
            did: Default::default(),
            pot: 0,
            stake: BOOT,
            turn: 0,
            moves: 0,
            winner: None,
            shown: false,
            note: String::new(),
        };
        if let Some(chips) = store::read(KEEP).and_then(|t| t.trim().parse().ok()) {
            game.chips[0] = chips;
        }
        game.deal();
        game
    }

    fn deal(&mut self) {
        let mut pack = cards::pack(&mut self.table.rng, 1, 0);
        self.hands = (0..PLAYERS).map(|_| cards::deal(&mut pack, 3)).collect();
        for chips in &mut self.chips {
            // Whoever is nearly out gets a fresh stack.
            if *chips < BOOT * 4 {
                *chips = START;
            }
            *chips -= BOOT;
        }
        self.pot = BOOT * PLAYERS as i32;
        self.stake = BOOT;
        self.seen = [false; PLAYERS];
        self.packed = [false; PLAYERS];
        self.did = Default::default();
        self.turn = self.table.rng.below(PLAYERS);
        self.moves = 0;
        self.winner = None;
        self.shown = false;
        self.note.clear();
        self.table.at = 0;
        self.table.wait = THINK;
        self.table.since = 9.0;
    }

    fn cost(&self, p: usize) -> i32 {
        self.stake * if self.seen[p] { 2 } else { 1 }
    }
    fn left(&self) -> Vec<usize> {
        (0..PLAYERS).filter(|p| !self.packed[*p]).collect()
    }
    fn can(&self, p: usize, act: Act) -> bool {
        if self.winner.is_some() || self.turn != p {
            return false;
        }
        match act {
            Act::Pack => true,
            Act::Chaal => self.chips[p] >= self.cost(p),
            Act::Raise => self.stake * 2 <= MOST && self.chips[p] >= self.cost(p) * 2,
            Act::Show => self.left().len() == 2 && self.chips[p] >= self.cost(p),
        }
    }
    fn pay(&mut self, p: usize) -> i32 {
        let cost = self.cost(p);
        self.chips[p] -= cost;
        self.pot += cost;
        self.table.since = 0.0;
        cost
    }
    fn go(&mut self, p: usize, act: Act) {
        if !self.can(p, act) {
            return;
        }
        self.moves = if p == 0 { 0 } else { self.moves + 1 };
        self.note.clear();
        match act {
            Act::Pack => {
                self.packed[p] = true;
                self.did[p] = "packed".into();
                if let [last] = self.left()[..] {
                    return self.win(last, false);
                }
            }
            Act::Chaal => self.did[p] = format!("chaal {}", self.pay(p)),
            Act::Raise => {
                self.stake *= 2;
                self.did[p] = format!("raised, paid {}", self.pay(p));
            }
            Act::Show => {
                self.pay(p);
                self.did[p] = "asked for a show".into();
                let other = self.left().into_iter().find(|o| *o != p).unwrap_or(p);
                // Whoever asks loses when they are the same.
                let mine = worth(&self.hands[p]) > worth(&self.hands[other]);
                return self.win(if mine { p } else { other }, true);
            }
        }
        while {
            self.turn = (self.turn + 1) % PLAYERS;
            self.packed[self.turn]
        } {}
        self.table.wait = THINK;
        self.table.at = 0;
    }
    fn win(&mut self, p: usize, shown: bool) {
        self.chips[p] += self.pot;
        self.winner = Some(p);
        self.shown = shown;
        let with = if shown {
            format!(" {} with {}", self.pot, kind(&self.hands[p]))
        } else {
            format!(" the pot of {}", self.pot)
        };
        self.note = self.table.says(p, "win", "wins") + &with;
        self.keep();
    }
    /// What another player does, from how good the hand is and what it costs.
    fn think(&mut self) {
        let p = self.turn;
        if self.moves >= LONGEST {
            let best = self
                .left()
                .into_iter()
                .max_by_key(|p| worth(&self.hands[*p]));
            return self.win(best.unwrap_or(p), true);
        }
        self.seen[p] = true;
        let good = worth(&self.hands[p]).0 - 1;
        let dear = self.stake / BOOT;
        let rng = &mut self.table.rng;
        let (bluff, keen, bold) = (rng.chance(0.12), rng.chance(0.55), rng.chance(0.2));
        let act = if self.can(p, Act::Show) && (good >= 3 || bluff || (good >= 1 && dear >= 8)) {
            Act::Show
        } else if !self.can(p, Act::Chaal)
            || (good == 0 && dear >= 2 && !bluff)
            || (good == 1 && dear >= 8 && !bluff)
        {
            Act::Pack
        } else if self.can(p, Act::Raise) && ((good >= 3 && keen) || (good == 2 && bold)) {
            Act::Raise
        } else {
            Act::Chaal
        };
        self.go(p, act);
    }
    fn waiting(&self) -> bool {
        self.winner.is_none() && self.turn != 0
    }
    fn look(&mut self) {
        if self.winner.is_none() {
            self.seen[0] = true;
        }
    }
    fn enter(&mut self) {
        if self.winner.is_some() {
            self.deal();
        } else if self.waiting() {
            self.table.wait = 0.0;
        } else {
            self.go(0, ACTS[self.table.at.min(3)]);
        }
    }
    fn mine(&self) -> [Rect; 3] {
        let a = self.table.area;
        let tall = a.h > a.w * 1.2;
        let w = if tall { 78.0 } else { 50.0 };
        let h = w * 1.36;
        [-1.0, 0.0, 1.0].map(|i: f32| {
            let x = a.cx() + i * (w + 5.0) - w / 2.0;
            Rect::new(x, a.bottom() - 40.0 - h, w, h)
        })
    }
}

fn chip(c: &mut Canvas, x: f32, y: f32, r: f32) {
    c.circle(
        x,
        y,
        r,
        Paint::glow(x, y, r, &[0xFFFF_E08A, GOLD, 0xFFB8_8413]),
    );
    c.ring(x, y, r * 0.62, 0xFF8C_1D3F, r * 0.22);
}

impl Game for TeenPatti {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: self.chips[0].to_string(),
            note: "practice chips".into(),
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
                self.think();
            }
        }
    }
    /// The next round; a round left early is lost.
    fn restart(&mut self) {
        self.deal();
    }
    fn keep(&mut self) {
        store::write(KEEP, &self.chips[0].to_string());
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.arrow() {
            self.table.step(dx + dy, 4);
            return true;
        }
        if again {
            return false;
        }
        match key {
            Key::Enter | Key::Space => self.enter(),
            Key::Char('C') => self.go(0, Act::Chaal),
            Key::Char('R') => self.go(0, Act::Raise),
            Key::Char('T') => self.go(0, Act::Show),
            Key::Char('P') => self.go(0, Act::Pack),
            Key::Char('L') => self.look(),
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.winner.is_some() || self.waiting() {
            return self.enter();
        }
        if let Some(i) = self.table.foot(4).iter().position(|r| r.has(x, y)) {
            self.table.at = i;
            self.go(0, ACTS[i]);
        } else if self.mine().iter().any(|r| r.has(x, y)) {
            self.look();
        }
    }

    fn draw(&self, c: &mut Canvas) {
        let t = &self.table;
        t.felt(c);
        for p in 1..PLAYERS {
            let out = self.packed[p];
            let note = if self.did[p].is_empty() {
                format!("{} chips", self.chips[p])
            } else {
                self.did[p].clone()
            };
            let on = self.waiting() && self.turn == p || self.winner == Some(p);
            let seat = t.seat(p);
            if !out {
                let w = if self.shown { 30.0 } else { 20.0 };
                for (i, card) in self.hands[p].iter().enumerate() {
                    let gap = if self.shown { w * 0.72 } else { 8.0 };
                    let x = seat.cx() + (i as f32 - 1.0) * gap - w / 2.0;
                    let r = Rect::new(x, seat.bottom() + 3.0, w, w * 1.36);
                    if self.shown {
                        cards::face(c, r, *card, Edge::None, Style::Plain);
                    } else {
                        cards::back(c, r, false);
                    }
                }
            }
            t.player(c, p, &note, on, out);
        }

        let (x, y) = (t.area.cx(), t.middle().1);
        for (i, dx) in [-9.0, 9.0, 0.0].into_iter().enumerate() {
            let lift = if i == 2 { 7.0 } else { 0.0 };
            chip(c, x - 34.0 + dx, y - lift, 9.0);
        }
        let pot = self.pot.to_string();
        c.text(&pot, x - 8.0, y - 2.0, text(22.0, WHITE).bold());
        if self.turn != 0 && t.since < SLIDE {
            let from = t.seat((self.turn + PLAYERS - 1) % PLAYERS);
            let k = t.since / SLIDE;
            chip(
                c,
                from.cx() + (x - from.cx()) * k,
                from.cy() + (y - from.cy()) * k,
                7.0,
            );
        }

        let mine = self.mine();
        let open = self.seen[0] || (self.shown && !self.packed[0]);
        for (r, card) in mine.iter().zip(&self.hands[0]) {
            if open {
                let edge = if self.packed[0] {
                    Edge::Dim
                } else {
                    Edge::None
                };
                cards::face(c, *r, *card, edge, Style::Plain);
            } else {
                cards::back(c, *r, false);
            }
        }
        let line = Rect::new(t.area.x + 8.0, mine[0].y - 19.0, t.area.w - 16.0, 16.0);
        let says = if !self.note.is_empty() {
            self.note.clone()
        } else if self.waiting() {
            format!("{} is thinking", t.names[self.turn])
        } else {
            "Your turn".into()
        };
        t.note(c, line, &says);
        let small = text(10.0, 0xFFCF_E8DC);
        let left = t.area.x + 12.0;
        c.text(
            &format!("Stake {}", self.stake),
            left,
            mine[0].y + 18.0,
            small,
        );
        let how = if self.packed[0] {
            "You packed"
        } else if self.seen[0] {
            kind(&self.hands[0])
        } else {
            "L to look"
        };
        c.text(
            how,
            left,
            mine[0].y + 34.0,
            small.within(mine[0].x - left - 4.0),
        );

        let foot = t.foot(4);
        if self.winner.is_some() {
            let all = Rect::new(foot[0].x, foot[0].y, t.area.w - 14.0, foot[0].h);
            cards::buttons(c, &[all], &[("Next round, Enter", true)], Some(0));
        } else {
            let chaal = format!("Chaal {}  C", self.cost(0));
            let raise = format!("Raise {}  R", self.cost(0) * 2);
            let labels = [
                (chaal.as_str(), self.can(0, Act::Chaal)),
                (raise.as_str(), self.can(0, Act::Raise)),
                ("Show  T", self.can(0, Act::Show)),
                ("Pack  P", self.can(0, Act::Pack)),
            ];
            let here = (!self.waiting()).then_some(t.at.min(3));
            cards::buttons(c, &foot, &labels, here);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hand(of: [(u8, u8); 3]) -> Vec<Card> {
        of.map(|(rank, suit)| Card { rank, suit }).to_vec()
    }

    #[test]
    fn hands_stand_in_order() {
        let order = [
            hand([(13, 0), (12, 1), (10, 0)]),
            hand([(2, 0), (2, 1), (3, 0)]),
            hand([(1, 0), (1, 1), (13, 0)]),
            hand([(2, 0), (4, 0), (5, 0)]),
            hand([(2, 0), (3, 1), (4, 0)]),
            hand([(1, 0), (2, 1), (3, 0)]),
            hand([(1, 0), (13, 1), (12, 0)]),
            hand([(4, 0), (3, 0), (2, 0)]),
            hand([(2, 0), (2, 1), (2, 2)]),
            hand([(1, 0), (1, 1), (1, 2)]),
        ];
        for pair in order.windows(2) {
            assert!(worth(&pair[0]) < worth(&pair[1]), "{pair:?}");
        }
        assert_eq!(kind(&order[2]), "a pair");
    }

    #[test]
    fn no_chip_is_made_or_lost_in_a_round() {
        for seed in 0..60 {
            let mut g = TeenPatti::new(Rng::new(seed));
            g.chips = vec![START; PLAYERS];
            g.deal();
            let all = START * PLAYERS as i32;
            for _ in 0..1000 {
                if g.winner.is_some() {
                    break;
                }
                if g.waiting() {
                    g.think();
                } else {
                    let act = *g.table.rng.pick(&ACTS);
                    g.go(0, act);
                    if !g.can(0, Act::Chaal) {
                        g.go(0, Act::Pack);
                    }
                }
                let pot = if g.winner.is_some() { 0 } else { g.pot };
                assert_eq!(g.chips.iter().sum::<i32>() + pot, all);
            }
            assert!(g.winner.is_some());
        }
    }

    #[test]
    fn looking_doubles_what_you_pay() {
        let mut g = TeenPatti::new(Rng::new(4));
        g.turn = 0;
        assert_eq!(g.cost(0), BOOT);
        g.look();
        assert_eq!(g.cost(0), BOOT * 2);
        assert!(!g.can(0, Act::Show), "four are still in");
        g.packed = [false, true, true, false];
        assert!(g.can(0, Act::Show));
    }
}
