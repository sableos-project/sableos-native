//! Rummy's sets and sequences: what a group of cards makes, and the best way
//! to split a hand of up to fourteen.

use super::cards::{sort, Card};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Meld {
    /// In order in one suit, with nothing standing in.
    Pure,
    /// In order in one suit, with a joker or wild card in it.
    Sequence,
    /// One rank in different suits.
    Set,
}

impl Meld {
    pub fn name(self) -> &'static str {
        match self {
            Meld::Pure => "pure sequence",
            Meld::Sequence => "sequence",
            Meld::Set => "set",
        }
    }
}

fn sequence(cards: &[Card], wild: u8, pure: bool) -> bool {
    let n = cards.len() as i32;
    if n < 3 || (pure && cards.iter().any(|c| c.joker())) {
        return false;
    }
    let stands_in = |c: &Card| !pure && (c.joker() || c.rank == wild);
    let mut suit = None;
    let mut there = 0u32;
    for c in cards.iter().filter(|c| !stands_in(c)) {
        if *suit.get_or_insert(c.suit) != c.suit || there & (1 << c.rank) != 0 {
            return false;
        }
        there |= 1 << c.rank;
    }
    if there == 0 {
        return false;
    }
    // The ace is under the two or over the king.
    [there, (there & !2) | ((there & 2) << 13)]
        .iter()
        .any(|ranks| {
            let low = ranks.trailing_zeros() as i32;
            let high = 31 - ranks.leading_zeros() as i32;
            high - low < n && 1.max(high - n + 1) <= low.min(15 - n)
        })
}

fn set(cards: &[Card], wild: u8) -> bool {
    if !(3..=4).contains(&cards.len()) {
        return false;
    }
    let mut rank = None;
    let mut suits = 0u8;
    for c in cards.iter().filter(|c| !c.joker() && c.rank != wild) {
        if *rank.get_or_insert(c.rank) != c.rank || suits & (1 << c.suit) != 0 {
            return false;
        }
        suits |= 1 << c.suit;
    }
    rank.is_some()
}

pub fn meld(cards: &[Card], wild: u8) -> Option<Meld> {
    if sequence(cards, wild, true) {
        Some(Meld::Pure)
    } else if sequence(cards, wild, false) {
        Some(Meld::Sequence)
    } else if set(cards, wild) {
        Some(Meld::Set)
    } else {
        None
    }
}

const NEVER: u32 = 1_000_000;
const UNKNOWN: u32 = u32::MAX;

/// Every meld in a hand, and the fewest points any split leaves. Groups of
/// cards are the bits of a mask.
pub struct Split {
    hand: Vec<Card>,
    /// The melds whose first card is each one.
    from: Vec<Vec<(usize, Meld)>>,
    left: Vec<u32>,
    settled: Vec<u32>,
}

impl Split {
    pub fn new(hand: &[Card], wild: u8) -> Self {
        let n = hand.len();
        let mut from = vec![Vec::new(); n];
        let mut group = Vec::with_capacity(n);
        for mask in 1usize..1 << n {
            if mask.count_ones() < 3 {
                continue;
            }
            group.clear();
            group.extend((0..n).filter(|i| mask >> i & 1 == 1).map(|i| hand[i]));
            if let Some(kind) = meld(&group, wild) {
                from[mask.trailing_zeros() as usize].push((mask, kind));
            }
        }
        Self {
            hand: hand.to_vec(),
            from,
            left: vec![UNKNOWN; 1 << n],
            settled: vec![UNKNOWN; 1 << (n + 3)],
        }
    }
    pub fn all(&self) -> usize {
        (1 << self.hand.len()) - 1
    }
    fn cost(&self, i: usize) -> u32 {
        let card = self.hand[i];
        if card.joker() {
            0
        } else {
            card.points()
        }
    }
    pub fn cards(&self, mask: usize) -> Vec<Card> {
        let has = (0..self.hand.len()).filter(|i| mask >> i & 1 == 1);
        has.map(|i| self.hand[i]).collect()
    }
    /// The fewest points in no meld, however `mask` is split.
    pub fn left(&mut self, mask: usize) -> u32 {
        if mask == 0 {
            return 0;
        }
        if self.left[mask] != UNKNOWN {
            return self.left[mask];
        }
        let low = mask.trailing_zeros() as usize;
        let mut best = self.cost(low) + self.left(mask & !(1 << low));
        for i in 0..self.from[low].len() {
            let group = self.from[low][i].0;
            if group & mask == group {
                best = best.min(self.left(mask & !group));
            }
        }
        self.left[mask] = best;
        best
    }
    /// The melds of the best split of `mask`.
    pub fn melds(&mut self, mask: usize) -> Vec<(usize, Meld)> {
        let mut out = Vec::new();
        let mut rest = mask;
        while rest != 0 {
            let low = rest.trailing_zeros() as usize;
            let aim = self.left(rest);
            let from = self.from[low].clone();
            let fits = from
                .into_iter()
                .find(|(g, _)| g & rest == *g && self.left(rest & !g) == aim);
            match fits {
                Some(found) => {
                    rest &= !found.0;
                    out.push(found);
                }
                None => rest &= !(1 << low),
            }
        }
        out
    }
    /// The card to throw, and what is left over without it.
    pub fn throw(&mut self) -> (usize, u32) {
        let all = self.all();
        let mut best = (0, u32::MAX, 0);
        for i in 0..self.hand.len() {
            if self.hand[i].joker() {
                continue;
            }
            let left = self.left(all & !(1 << i));
            let cost = self.cost(i);
            if left < best.1 || (left == best.1 && cost > best.2) {
                best = (i, left, cost);
            }
        }
        (best.0, best.1)
    }
    /// Points left with a pure sequence and a second one, as the rules want.
    fn settle(&mut self, mask: usize, pure: bool, runs: usize) -> u32 {
        if mask == 0 {
            return if pure && runs >= 2 { 0 } else { NEVER };
        }
        let n = self.hand.len();
        let key = mask | usize::from(pure) << n | runs.min(2) << (n + 1);
        if self.settled[key] != UNKNOWN {
            return self.settled[key];
        }
        let low = mask.trailing_zeros() as usize;
        let mut best = self.settle(mask & !(1 << low), pure, runs);
        if best < NEVER {
            best += self.cost(low);
        }
        for i in 0..self.from[low].len() {
            let (group, kind) = self.from[low][i];
            if group & mask == group {
                let more = usize::from(kind != Meld::Set);
                let pure = pure || kind == Meld::Pure;
                best = best.min(self.settle(mask & !group, pure, (runs + more).min(2)));
            }
        }
        self.settled[key] = best;
        best
    }
    /// Whether the rest is a winning hand once card `i` is thrown.
    pub fn wins_without(&mut self, i: usize) -> bool {
        self.settle(self.all() & !(1 << i), false, 0) == 0
    }
    /// What a loser's hand counts, at most 80.
    pub fn penalty(&mut self) -> u32 {
        self.settle(self.all(), false, 0).min(80)
    }
    /// The hand with its melds together, and where one ends and the next begins.
    pub fn arranged(&mut self) -> (Vec<Card>, Vec<bool>) {
        let all = self.all();
        let mut melds = self.melds(all);
        melds.sort_by_key(|(_, kind)| *kind);
        let mut out = Vec::new();
        let mut gaps = Vec::new();
        let mut used = 0;
        for (group, _) in melds {
            let mut cards = self.cards(group);
            cards.sort_by_key(|c| (c.joker(), c.rank));
            gaps.extend((0..cards.len()).map(|i| i + 1 == cards.len()));
            out.extend(cards);
            used |= group;
        }
        let mut loose = self.cards(all & !used);
        sort(&mut loose);
        gaps.extend(loose.iter().map(|_| false));
        out.extend(loose);
        if let Some(last) = gaps.last_mut() {
            *last = false;
        }
        (out, gaps)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// "5h" is the five of hearts, "*" a joker.
    fn hand(of: &str) -> Vec<Card> {
        of.split_whitespace()
            .map(|s| {
                if s == "*" {
                    return Card::JOKER;
                }
                let (rank, suit) = s.split_at(s.len() - 1);
                let rank = match rank {
                    "A" => 1,
                    "J" => 11,
                    "Q" => 12,
                    "K" => 13,
                    n => n.parse().unwrap_or(0),
                };
                let suit = "shdc".find(suit).unwrap_or(0) as u8;
                Card { rank, suit }
            })
            .collect()
    }

    #[test]
    fn groups_are_what_the_rules_say() {
        let m = |s: &str| meld(&hand(s), 6);
        assert_eq!(m("3h 4h 5h"), Some(Meld::Pure));
        assert_eq!(m("Ah 2h 3h"), Some(Meld::Pure));
        assert_eq!(m("Qh Kh Ah"), Some(Meld::Pure));
        assert_eq!(m("Kh Ah 2h"), None);
        assert_eq!(m("5h 6h 7h"), Some(Meld::Pure), "a wild card as itself");
        assert_eq!(m("9h * Jh"), Some(Meld::Sequence));
        assert_eq!(m("9h 6c Jh"), Some(Meld::Sequence));
        assert_eq!(m("9h 9c 9d"), Some(Meld::Set));
        assert_eq!(m("9h 9h 9d"), None);
        assert_eq!(m("9h 9d *"), Some(Meld::Set));
        assert_eq!(m("9h 9s 9d 9c *"), None);
        assert_eq!(m("3h 5h 9h"), None);
    }

    #[test]
    fn a_winning_hand_needs_a_pure_and_a_second_sequence() {
        let won = hand("3h 4h 5h 7c 8c * Jd Js Jc 2s 2d 2h 2c Kd");
        assert!(Split::new(&won, 6).wins_without(13));
        assert!(!Split::new(&won, 6).wins_without(0));
        // Two sequences, but a joker in each.
        let not = hand("3h * 5h 7c 8c * Jd Js Jc 2s 2d 2h 2c Kd");
        assert!(!Split::new(&not, 6).wins_without(13));
    }

    #[test]
    fn a_loser_pays_for_what_is_in_no_meld() {
        let one = hand("3h 4h 5h 7c 8c * Jd Js Jc 2s 2d 9h Kc");
        assert_eq!(Split::new(&one, 6).penalty(), 23);
        let none = hand("3h 4s 5h 7c 8d 9s Jd Qs 2c 2s 2d 9h Kc");
        assert_eq!(Split::new(&none, 6).penalty(), 80);
    }

    #[test]
    fn a_hand_is_put_in_order_by_its_melds() {
        let (out, gaps) = Split::new(&hand("9h Kc 4h 9c 3h 9d 5h"), 6).arranged();
        assert_eq!(out, hand("3h 4h 5h 9h 9c 9d Kc"));
        assert_eq!(gaps, [false, false, true, false, false, true, false]);
        let mut split = Split::new(&hand("9h Kc 4h 9c 3h 9d 5h"), 6);
        assert_eq!(split.throw(), (1, 0));
    }
}
