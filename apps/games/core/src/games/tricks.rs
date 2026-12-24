//! The four games of tricks: Callbreak, Judgement, 2-3-5 and Mendicot.

use super::cards::{self, Card, Edge, Style, Table, BID, HOLD, SLIDE, SPADES, SUITS, THINK};
use super::verdict;
use crate::canvas::{text, Canvas, Rect};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Rules {
    /// Bid the tricks you will win; spades are trump.
    Callbreak,
    /// Bid them exactly; trump changes with the round.
    Judgement,
    /// Three players who must win five, three and two.
    TwoThreeFive,
    /// Partners after the tens, with a trump nobody has seen.
    Mendicot,
}

impl Rules {
    fn players(self) -> usize {
        if self == Rules::TwoThreeFive {
            3
        } else {
            4
        }
    }
    fn rounds(self) -> usize {
        match self {
            Rules::Callbreak => 5,
            Rules::Judgement => 7,
            Rules::TwoThreeFive => 6,
            Rules::Mendicot => 1,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Phase {
    Bid,
    Trump,
    Play,
    RoundOver,
    Over,
}

const TARGETS: [i32; 3] = [5, 3, 2];
const JUDGED: [Option<u8>; 7] = [Some(0), Some(1), Some(2), Some(3), None, Some(0), Some(1)];

pub struct Tricks {
    rules: Rules,
    table: Table,
    hands: Vec<Vec<Card>>,
    /// What 2-3-5 deals once trump is chosen.
    later: Vec<Vec<Card>>,
    phase: Phase,
    trump: Option<u8>,
    hidden: u8,
    trick: Vec<(usize, Card)>,
    turn: usize,
    won: Vec<i32>,
    tens: Vec<i32>,
    bids: Vec<Option<i32>>,
    /// In tenths, for Callbreak's extra tricks.
    scores: Vec<i32>,
    gained: Vec<i32>,
    round: usize,
    size: i32,
    note: String,
    ended: String,
}

impl Tricks {
    pub fn new(rules: Rules, rng: Rng) -> Self {
        let n = rules.players();
        let mut game = Self {
            rules,
            table: Table::new(rng, n),
            hands: Vec::new(),
            later: Vec::new(),
            phase: Phase::Over,
            trump: None,
            hidden: 0,
            trick: Vec::new(),
            turn: 0,
            won: Vec::new(),
            tens: Vec::new(),
            bids: Vec::new(),
            scores: Vec::new(),
            gained: Vec::new(),
            round: 0,
            size: 0,
            note: String::new(),
            ended: String::new(),
        };
        game.restart();
        game
    }
    fn n(&self) -> usize {
        self.rules.players()
    }

    fn deal(&mut self) {
        let n = self.n();
        let mut pack = cards::pack(&mut self.table.rng, 1, 0);
        self.later = vec![Vec::new(); n];
        self.trump = None;
        self.phase = Phase::Play;
        self.turn = (self.round + 1) % n;
        let each = match self.rules {
            Rules::Callbreak => {
                self.trump = Some(SPADES);
                self.phase = Phase::Bid;
                13
            }
            Rules::Judgement => {
                self.trump = JUDGED[self.round % 7];
                self.phase = Phase::Bid;
                7 - self.round % 7
            }
            Rules::TwoThreeFive => {
                // Thirty cards: eights and up, and two sevens to make them even.
                pack.retain(|c| c.high() >= 8 || (c.rank == 7 && c.red()));
                self.phase = Phase::Trump;
                self.turn = (0..n).find(|p| self.aim(*p) == Some(5)).unwrap_or(0);
                self.later = (0..n).map(|_| cards::deal(&mut pack, 5)).collect();
                5
            }
            Rules::Mendicot => {
                self.hidden = self.table.rng.below(4) as u8;
                13
            }
        };
        self.hands = (0..n).map(|_| cards::deal(&mut pack, each)).collect();
        for hand in &mut self.hands {
            cards::sort(hand);
        }
        self.size = (each + self.later[0].len()) as i32;
        self.trick.clear();
        self.won = vec![0; n];
        self.tens = vec![0; n];
        self.bids = vec![None; n];
        self.gained = vec![0; n];
        self.note.clear();
        self.ended.clear();
        self.table.at = 0;
        self.table.since = 9.0;
        self.pace();
    }

    /// What a player is after: the bid made, or 2-3-5's share.
    fn aim(&self, player: usize) -> Option<i32> {
        match self.rules {
            Rules::TwoThreeFive => Some(TARGETS[(player + self.round) % 3]),
            Rules::Mendicot => None,
            _ => self.bids.get(player).copied().flatten(),
        }
    }
    /// Something is to happen without you.
    fn waiting(&self) -> bool {
        match self.phase {
            Phase::Bid | Phase::Trump => self.turn != 0,
            Phase::Play => self.trick.len() == self.n() || self.turn != 0,
            _ => false,
        }
    }
    fn pace(&mut self) {
        self.table.wait = match self.phase {
            Phase::Play if self.trick.len() == self.n() => HOLD,
            Phase::Play => THINK,
            _ => BID,
        };
    }

    fn may_play(&self, player: usize) -> Vec<Card> {
        let hand = &self.hands[player];
        let Some((_, led)) = self.trick.first() else {
            return hand.clone();
        };
        let only = |keep: &dyn Fn(&Card) -> bool| -> Vec<Card> {
            hand.iter().copied().filter(|c| keep(c)).collect()
        };
        let follow = only(&|c| c.suit == led.suit);
        if self.rules != Rules::Callbreak {
            return if follow.is_empty() {
                hand.clone()
            } else {
                follow
            };
        }
        // Callbreak: go over what is there if you can, and trump if you can't follow.
        let top = |suit: u8| {
            let of = self.trick.iter().filter(|(_, c)| c.suit == suit);
            of.map(|(_, c)| c.high()).max().unwrap_or(0)
        };
        let spade = top(SPADES);
        let over = |cards: Vec<Card>, level: u32| {
            let higher: Vec<Card> = cards.iter().copied().filter(|c| c.high() > level).collect();
            if higher.is_empty() {
                cards
            } else {
                higher
            }
        };
        if !follow.is_empty() {
            return if led.suit != SPADES && spade > 0 {
                follow
            } else {
                over(follow, top(led.suit))
            };
        }
        let spades = only(&|c| c.suit == SPADES);
        if spades.is_empty() {
            hand.clone()
        } else {
            over(spades, spade)
        }
    }

    fn may_bid(&self, player: usize, bid: i32) -> bool {
        match self.rules {
            Rules::Callbreak => (1..=8).contains(&bid),
            Rules::Judgement => {
                // The last to bid may not make it come out even.
                let others: Vec<i32> = (0..self.n())
                    .filter(|p| *p != player)
                    .filter_map(|p| self.bids[p])
                    .collect();
                let last = others.len() == self.n() - 1;
                (0..=self.size).contains(&bid)
                    && !(last && others.iter().sum::<i32>() + bid == self.size)
            }
            _ => false,
        }
    }
    /// The bids there are, in order.
    fn choices(&self) -> Vec<i32> {
        match self.rules {
            Rules::Callbreak => (1..=8).collect(),
            _ => (0..=self.size).collect(),
        }
    }
    fn bid(&mut self, player: usize, bid: i32) {
        self.bids[player] = Some(bid);
        self.note = self.table.says(player, "bid", "bids") + &format!(" {bid}");
        if self.bids.iter().all(Option::is_some) {
            self.phase = Phase::Play;
            self.turn = (self.round + 1) % self.n();
        } else {
            self.turn = (player + 1) % self.n();
            if self.turn == 0 {
                self.note.clear();
            }
        }
        self.table.at = 0;
        self.pace();
    }
    fn choose_trump(&mut self, suit: u8) {
        for (hand, more) in self.hands.iter_mut().zip(&mut self.later) {
            hand.append(more);
            cards::sort(hand);
        }
        self.trump = Some(suit);
        self.phase = Phase::Play;
        let does = self.table.says(self.turn, "chose", "chose");
        self.note = format!("{does} {}", SUITS[suit as usize]);
        self.table.at = 0;
        self.pace();
    }

    fn put(&mut self, player: usize, card: Card) {
        if let Some(i) = self.hands[player].iter().position(|c| *c == card) {
            self.hands[player].remove(i);
        }
        self.trick.push((player, card));
        self.table.since = 0.0;
        self.note.clear();
        if self.trick.len() < self.n() {
            self.turn = (player + 1) % self.n();
            self.show_trump();
        } else {
            let by = self.winner(&self.trick);
            self.note = self.table.says(by, "win the trick", "wins the trick");
        }
        self.pace();
    }
    /// Mendicot's trump is turned up when somebody can't follow.
    fn show_trump(&mut self) {
        if self.rules != Rules::Mendicot || self.trump.is_some() {
            return;
        }
        let led = self.trick[0].1.suit;
        if self.hands[self.turn].iter().any(|c| c.suit == led) {
            return;
        }
        self.trump = Some(self.hidden);
        let who = self.table.says(self.turn, "can't follow", "can't follow");
        self.note = format!("{who}: {} are trump", SUITS[self.hidden as usize]);
    }
    fn winner(&self, trick: &[(usize, Card)]) -> usize {
        let led = trick[0].1.suit;
        let worth = |c: Card| {
            if Some(c.suit) == self.trump {
                100 + c.high()
            } else if c.suit == led {
                c.high()
            } else {
                0
            }
        };
        trick
            .iter()
            .max_by_key(|(_, c)| worth(*c))
            .map_or(0, |(p, _)| *p)
    }
    fn collect(&mut self) {
        let by = self.winner(&self.trick);
        self.won[by] += 1;
        self.tens[by] += self.trick.iter().filter(|(_, c)| c.rank == 10).count() as i32;
        self.trick.clear();
        self.turn = by;
        self.pace();
        if self.hands.iter().all(Vec::is_empty) {
            self.count();
        }
    }
    fn count(&mut self) {
        let n = self.n();
        for p in 0..n {
            let (won, aim) = (self.won[p], self.aim(p).unwrap_or(0));
            self.gained[p] = match self.rules {
                Rules::Callbreak if won >= aim => aim * 10 + won - aim,
                Rules::Callbreak => -aim * 10,
                Rules::Judgement if won == aim => 100 + aim * 10,
                Rules::Judgement => 0,
                Rules::TwoThreeFive => (won - aim) * 10,
                Rules::Mendicot => 0,
            };
        }
        if self.rules == Rules::Mendicot {
            let tens = [self.tens[0] + self.tens[2], self.tens[1] + self.tens[3]];
            let won = [self.won[0] + self.won[2], self.won[1] + self.won[3]];
            let side = usize::from(if tens[0] == tens[1] {
                won[1] > won[0]
            } else {
                tens[1] > tens[0]
            });
            let how = if won[side] == 13 {
                ", every trick"
            } else if tens[side] == 4 {
                ", all four tens: Mendicot"
            } else {
                ""
            };
            let pair = format!(
                "{} and {}",
                self.table.names[side],
                self.table.names[side + 2]
            );
            self.ended = format!("{pair} win{how}");
            self.gained[side] = 10;
            self.gained[side + 2] = 10;
        }
        for (score, more) in self.scores.iter_mut().zip(&self.gained) {
            *score += more;
        }
        if self.round + 1 < self.rules.rounds() {
            self.phase = Phase::RoundOver;
            self.ended = format!("Round {} of {}", self.round + 1, self.rules.rounds());
        } else {
            self.phase = Phase::Over;
            if self.ended.is_empty() {
                let best = self.scores.iter().max().copied().unwrap_or(0);
                let first: Vec<usize> = (0..n).filter(|p| self.scores[*p] == best).collect();
                self.ended = if first.len() > 1 {
                    let names: Vec<&str> = first
                        .iter()
                        .map(|p| self.table.names[*p].as_str())
                        .collect();
                    format!("{} share it", names.join(" and "))
                } else {
                    self.table.says(first[0], "win", "wins")
                };
            }
        }
    }

    // How the others play.

    fn guess(&self, player: usize) -> i32 {
        let hand = &self.hands[player];
        let worth: f32 = if self.rules == Rules::Callbreak {
            let spades = hand.iter().filter(|c| c.suit == SPADES);
            let long = (spades.clone().count() as f32 - 3.0).max(0.0) * 0.6;
            let high = spades.filter(|c| c.high() >= 12).count() as f32;
            let side = hand.iter().filter(|c| c.suit != SPADES);
            let side: f32 = side
                .map(|c| match c.high() {
                    14 => 1.0,
                    13 => 0.5,
                    _ => 0.0,
                })
                .sum();
            long + high + side
        } else {
            hand.iter()
                .map(|c| match c.high() {
                    14 => 0.9,
                    h if Some(c.suit) == self.trump && h >= 11 => 0.8,
                    _ if Some(c.suit) == self.trump => 0.3,
                    13 => 0.4,
                    _ => 0.0,
                })
                .sum()
        };
        let mut all = self.choices();
        all.retain(|b| self.may_bid(player, *b));
        let near = |b: &i32| ((*b as f32 - worth).abs() * 10.0) as i32;
        all.into_iter().min_by_key(near).unwrap_or(0)
    }
    fn best_trump(&self, player: usize) -> u8 {
        let worth = |suit: &u8| -> u32 {
            let of = self.hands[player].iter().filter(|c| c.suit == *suit);
            of.map(|c| 10 + c.high()).sum()
        };
        (0..4).max_by_key(worth).unwrap_or(0)
    }
    fn pick(&mut self, player: usize) -> Option<Card> {
        let may = self.may_play(player);
        let power = |c: &Card| c.high() + if Some(c.suit) == self.trump { 20 } else { 0 };
        let low = may.iter().min_by_key(|c| power(c)).copied();
        if self.trick.is_empty() {
            let best = may.iter().max_by_key(|c| power(c)).copied()?;
            let trump = Some(best.suit) == self.trump;
            // Judgement: whoever has enough tricks leads low.
            let full = self.rules == Rules::Judgement && self.aim(player) == Some(self.won[player]);
            let lead = best.high() >= 13 && !full && (!trump || self.table.rng.chance(0.33));
            return if lead { Some(best) } else { low };
        }
        let now = self.winner(&self.trick);
        let partner = self.rules == Rules::Mendicot && now % 2 == player % 2;
        let wins = |c: &&Card| {
            let mut trick = self.trick.clone();
            trick.push((player, **c));
            self.winner(&trick) == player
        };
        if partner {
            let last = self.trick.len() == self.n() - 1;
            return if last {
                may.iter()
                    .max_by_key(|c| (c.rank == 10, c.points()))
                    .copied()
            } else {
                low
            };
        }
        if self.rules == Rules::Judgement && self.aim(player) == Some(self.won[player]) {
            // Enough already: the highest card that loses.
            let lose = may.iter().filter(|c| !wins(c)).max_by_key(|c| power(c));
            return lose.copied().or(low);
        }
        may.iter()
            .filter(wins)
            .min_by_key(|c| power(c))
            .copied()
            .or(low)
    }
    fn go_on(&mut self) {
        let who = self.turn;
        match self.phase {
            Phase::Bid => {
                let bid = self.guess(who);
                self.bid(who, bid);
            }
            Phase::Trump => {
                let suit = self.best_trump(who);
                self.choose_trump(suit);
            }
            Phase::Play if self.trick.len() == self.n() => self.collect(),
            Phase::Play => {
                if let Some(card) = self.pick(who) {
                    self.put(who, card);
                }
            }
            _ => {}
        }
    }

    // What you do.

    fn enter(&mut self) {
        match self.phase {
            Phase::RoundOver => {
                self.round += 1;
                self.deal();
            }
            Phase::Over => self.restart(),
            _ if self.waiting() => self.table.wait = 0.0,
            Phase::Bid => {
                let all = self.choices();
                let bid = all[self.table.at.min(all.len() - 1)];
                if self.may_bid(0, bid) {
                    self.bid(0, bid);
                } else {
                    self.note = format!("The bids may not add up to {}", self.size);
                }
            }
            Phase::Trump => self.choose_trump(self.table.at.min(3) as u8),
            Phase::Play => {
                let hand = &self.hands[0];
                let Some(card) = hand.get(self.table.at.min(hand.len().max(1) - 1)).copied() else {
                    return;
                };
                let may = self.may_play(0);
                if may.contains(&card) {
                    self.put(0, card);
                    self.table.at = self.table.at.min(self.hands[0].len().max(1) - 1);
                } else {
                    let led = self.trick[0].1.suit;
                    self.note = if self.hands[0].iter().any(|c| c.suit == led) {
                        if card.suit == led {
                            "Go over it if you can".into()
                        } else {
                            format!("Follow with {}", SUITS[led as usize])
                        }
                    } else {
                        "Trump it, over the last if you can".into()
                    };
                }
            }
        }
    }
    fn count_here(&self) -> usize {
        match self.phase {
            Phase::Bid if self.turn == 0 => self.choices().len(),
            Phase::Trump if self.turn == 0 => 4,
            _ => self.hands[0].len(),
        }
    }
    fn score(&self, tenths: i32) -> String {
        if self.rules == Rules::Callbreak {
            let sign = if tenths < 0 { "-" } else { "" };
            format!("{sign}{}.{}", tenths.abs() / 10, tenths.abs() % 10)
        } else {
            (tenths / 10).to_string()
        }
    }
    fn stands(&self, player: usize) -> String {
        let won = self.won[player];
        match (self.rules, self.aim(player)) {
            (Rules::Mendicot, _) if player == 2 => format!("partner, won {won}"),
            (Rules::Mendicot, _) => format!("won {won}"),
            (Rules::TwoThreeFive, Some(aim)) => format!("won {won} of {aim}"),
            (_, Some(aim)) => format!("bid {aim}, won {won}"),
            _ => "bidding".into(),
        }
    }
    fn asked(&self) -> String {
        if !self.note.is_empty() {
            return self.note.clone();
        }
        let who = &self.table.names[self.turn];
        match self.phase {
            Phase::Bid if self.turn == 0 => "How many tricks will you win?".into(),
            Phase::Trump if self.turn == 0 => "Choose the trump suit".into(),
            Phase::Bid => format!("{who} is bidding"),
            Phase::Trump => format!("{who} is choosing trump"),
            Phase::Play if self.turn == 0 && self.trick.is_empty() => "You lead".into(),
            Phase::Play if self.turn == 0 => "Your turn".into(),
            _ => String::new(),
        }
    }
}

impl Game for Tricks {
    fn bar(&self) -> Option<Bar> {
        let status = match self.rules {
            Rules::Mendicot => {
                let ours = self.tens[0] + self.tens[2];
                let theirs = self.tens[1] + self.tens[3];
                return Some(Bar {
                    status: format!("Tens {ours} to {theirs}"),
                    note: String::new(),
                });
            }
            _ => self.score(self.scores[0]),
        };
        Some(Bar {
            status,
            note: format!("round {} of {}", self.round + 1, self.rules.rounds()),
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
        self.round = 0;
        self.scores = vec![0; self.n()];
        self.deal();
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.steer() {
            self.table.step(dx - dy, self.count_here());
            return true;
        }
        match key {
            Key::Enter | Key::Space if !again => self.enter(),
            Key::Char(d @ '0'..='9') if self.phase == Phase::Bid && self.turn == 0 && !again => {
                let bid = d as i32 - '0' as i32;
                if let Some(at) = self.choices().iter().position(|b| *b == bid) {
                    self.table.at = at;
                }
            }
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        let mine = self.turn == 0 && !self.waiting();
        let picked = match self.phase {
            Phase::Bid | Phase::Trump if mine => {
                let row = self.table.row(self.count_here(), 40.0);
                row.iter().position(|r| r.has(x, y))
            }
            Phase::Play if mine => {
                let fan = self.table.fan(self.hands[0].len(), 0.0, |_| 0.0);
                let hit = Table::hit(&fan, x, y);
                // The first touch lifts a card, the next plays it.
                if hit.is_some() && hit != Some(self.table.at) {
                    self.table.at = hit.unwrap_or(0);
                    return;
                }
                hit
            }
            _ => return self.enter(),
        };
        if let Some(at) = picked {
            self.table.at = at;
            self.enter();
        }
    }

    fn draw(&self, c: &mut Canvas) {
        let t = &self.table;
        t.felt(c);
        let n = self.n();
        let done = matches!(self.phase, Phase::RoundOver | Phase::Over);
        for p in 1..n {
            let on = self.turn == p && !done && self.trick.len() < n;
            t.player(c, p, &self.stands(p), on, false);
        }
        let none = match self.rules {
            Rules::Judgement => "none",
            Rules::Mendicot => "hidden",
            _ => "to come",
        };
        t.trump(c, self.trump, none);

        let hand = &self.hands[0];
        let fan = t.fan(hand.len(), 0.0, |_| 0.0);
        let mine = self.turn == 0 && self.phase == Phase::Play && !self.waiting();
        let may = if mine { self.may_play(0) } else { hand.clone() };
        for (i, (r, card)) in fan.iter().zip(hand).enumerate() {
            let here = mine && i == t.at.min(hand.len() - 1);
            let mut r = *r;
            if here {
                r.y -= 7.0;
            }
            let edge = if here {
                Edge::Here
            } else if may.contains(card) {
                Edge::None
            } else {
                Edge::Dim
            };
            cards::face(c, r, *card, edge, Style::Plain);
        }

        let best = (self.trick.len() == n).then(|| self.winner(&self.trick));
        for (i, (p, card)) in self.trick.iter().enumerate() {
            let mut r = t.spot(*p);
            if i + 1 == self.trick.len() && t.since < SLIDE {
                let from = t.seat(*p);
                let from = Rect::new(from.cx() - r.w / 2.0, from.cy() - r.h / 2.0, r.w, r.h);
                r = cards::between(from, r, t.since / SLIDE);
            }
            let edge = if best == Some(*p) {
                Edge::Picked
            } else {
                Edge::None
            };
            cards::face(c, r, *card, edge, Style::Plain);
        }

        let first = fan.first().copied().unwrap_or_else(|| t.seat(0));
        let line = t.line(first);
        t.note(c, line, &self.asked());
        let me = Rect::new(line.x, line.y - 14.0, line.w, 14.0);
        if self.aim(0).is_some() || self.rules == Rules::Mendicot {
            let says = self.stands(0);
            let small = text(9.5, 0xFFCF_E8DC);
            c.text(&format!("You {says}"), me.x, me.y + 20.0, small);
        }

        if self.turn == 0 && self.phase == Phase::Bid {
            let all = self.choices();
            let labels: Vec<String> = all.iter().map(ToString::to_string).collect();
            let labels: Vec<(&str, bool)> = labels
                .iter()
                .zip(&all)
                .map(|(l, b)| (l.as_str(), self.may_bid(0, *b)))
                .collect();
            cards::buttons(c, &t.row(all.len(), 40.0), &labels, Some(t.at));
        } else if self.turn == 0 && self.phase == Phase::Trump {
            for (suit, r) in t.row(4, 40.0).into_iter().enumerate() {
                c.round(r, 6.0, 0xFFFB_FCFF);
                let ink = if suit == 1 || suit == 2 {
                    0xFFD6_304A
                } else {
                    0xFF1B_1F2E
                };
                c.suit(suit as u8, r.cx(), r.cy(), 11.0, ink);
                if t.at.min(3) == suit {
                    c.frame(r.inset(-2.0), 8.0, cards::ACCENT, 3.0);
                }
            }
        }

        if done && self.rules == Rules::Mendicot {
            verdict(c, t.area, &self.ended, "Enter deals again", cards::ACCENT);
        } else if done {
            let rows: Vec<(String, String)> = (0..n)
                .map(|p| {
                    let sign = if self.gained[p] > 0 { "+" } else { "" };
                    let gained = self.score(self.gained[p]);
                    let total = self.score(self.scores[p]);
                    let says = format!("{}   {sign}{gained}   total {total}", self.stands(p));
                    (t.names[p].clone(), says)
                })
                .collect();
            let then = if self.phase == Phase::Over {
                "Enter starts a new game"
            } else {
                "Enter deals the next round"
            };
            t.result(c, &self.ended, &rows, then);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn card(rank: u8, suit: u8) -> Card {
        Card { rank, suit }
    }

    /// Plays a whole game, you taking the first thing allowed.
    fn play(rules: Rules, seed: u64) -> Tricks {
        let mut g = Tricks::new(rules, Rng::new(seed));
        for _ in 0..4000 {
            match g.phase {
                Phase::Over => return g,
                Phase::RoundOver => {
                    let tricks: i32 = g.won.iter().sum();
                    assert_eq!(tricks, g.size);
                    g.enter();
                }
                _ if g.waiting() => g.go_on(),
                Phase::Bid => {
                    let bid = g.guess(0);
                    assert!(g.may_bid(0, bid));
                    g.bid(0, bid);
                }
                Phase::Trump => g.choose_trump(2),
                Phase::Play => {
                    let card = g.may_play(0)[0];
                    g.put(0, card);
                }
            }
        }
        panic!("{rules:?} did not end")
    }

    #[test]
    fn every_game_comes_to_an_end() {
        for rules in [
            Rules::Callbreak,
            Rules::Judgement,
            Rules::TwoThreeFive,
            Rules::Mendicot,
        ] {
            for seed in 0..20 {
                let g = play(rules, seed);
                assert_eq!(g.round + 1, rules.rounds());
                assert!(!g.ended.is_empty());
                if rules == Rules::Mendicot {
                    assert_eq!(g.tens.iter().sum::<i32>(), 4);
                    assert!(g.trump.is_some() || g.hidden < 4);
                }
                if rules == Rules::TwoThreeFive {
                    assert_eq!(g.scores.iter().sum::<i32>(), 0);
                }
            }
        }
    }

    #[test]
    fn callbreak_makes_you_go_over_and_trump() {
        let mut g = Tricks::new(Rules::Callbreak, Rng::new(1));
        g.trick = vec![(3, card(9, 1))];
        g.hands[0] = vec![card(4, 1), card(12, 1), card(2, 0)];
        assert_eq!(g.may_play(0), [card(12, 1)]);
        g.hands[0] = vec![card(4, 1), card(5, 1), card(2, 0)];
        assert_eq!(g.may_play(0), [card(4, 1), card(5, 1)]);
        g.hands[0] = vec![card(4, 2), card(5, 0), card(2, 0)];
        assert_eq!(g.may_play(0), [card(5, 0), card(2, 0)]);
        g.trick.push((2, card(4, 0)));
        assert_eq!(g.may_play(0), [card(5, 0)], "over the last trump");
    }

    #[test]
    fn judgement_bids_never_come_out_even() {
        let mut g = Tricks::new(Rules::Judgement, Rng::new(1));
        g.bids = vec![None, Some(3), Some(2), Some(1)];
        assert!(!g.may_bid(0, 1), "3 + 2 + 1 + 1 is all seven");
        assert!(g.may_bid(0, 0) && g.may_bid(0, 2));
    }

    #[test]
    fn trump_beats_the_suit_led() {
        let mut g = Tricks::new(Rules::Mendicot, Rng::new(1));
        let trick = [
            (0, card(1, 1)),
            (1, card(2, 0)),
            (2, card(13, 1)),
            (3, card(1, 3)),
        ];
        assert_eq!(g.winner(&trick), 0);
        g.trump = Some(0);
        assert_eq!(g.winner(&trick), 1);
    }

    #[test]
    fn scores_read_right() {
        let g = Tricks::new(Rules::Callbreak, Rng::new(1));
        assert_eq!(g.score(32), "3.2");
        assert_eq!(g.score(-30), "-3.0");
        assert_eq!(g.score(0), "0.0");
        assert_eq!(g.score(101), "10.1");
    }
}
