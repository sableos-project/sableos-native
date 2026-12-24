//! Solitaire: Klondike, turning one card at a time.

use super::verdict;
use crate::canvas::{fade, mix, pen, text, Canvas, Rect, GOLD, TEAL, WHITE};
use crate::game::{Bar, Extra, Game, Key};
use crate::rng::Rng;
use crate::store;

const KEEP: &str = "solitaire";
const STOCK: usize = 0;
const WASTE: usize = 1;
const HOME: usize = 2;
const TABLE: usize = 6;
const PILES: usize = 13;
const FELT: u32 = 0xFF17_654A;
const LINE: u32 = 0xFF3F_8F6E;
const ACCENT: u32 = 0xFFFF_C72C;

/// 1 for an ace to 13 for a king; spades, hearts, diamonds, clubs.
#[derive(Clone, Copy, Debug, PartialEq)]
struct Card {
    rank: u8,
    suit: u8,
    up: bool,
}

impl Card {
    fn red(self) -> bool {
        self.suit == 1 || self.suit == 2
    }
}

type Piles = [Vec<Card>; PILES];

pub struct Solitaire {
    piles: Piles,
    past: Vec<(Piles, u32)>,
    moves: u32,
    /// Top row or columns, and which.
    at: (usize, usize),
    picked: Option<usize>,
    said: &'static str,
    rng: Rng,
    area: Rect,
}

fn goes_home(card: Card, pile: &[Card]) -> bool {
    match pile.last() {
        None => card.rank == 1,
        Some(top) => top.suit == card.suit && card.rank == top.rank + 1,
    }
}

fn goes_on(card: Card, column: &[Card]) -> bool {
    match column.last() {
        None => card.rank == 13,
        Some(top) => top.up && top.red() != card.red() && card.rank + 1 == top.rank,
    }
}

impl Solitaire {
    pub fn new(rng: Rng) -> Self {
        let mut s = Self {
            piles: Piles::default(),
            past: Vec::new(),
            moves: 0,
            at: (0, 1),
            picked: None,
            said: "",
            rng,
            area: Rect::default(),
        };
        if !store::read(KEEP).is_some_and(|t| s.load(&t)) {
            s.restart();
        }
        s
    }
    fn load(&mut self, text: &str) -> bool {
        let mut parts = text.trim().split('|');
        let moves = parts.next().and_then(|m| m.parse().ok());
        let mut piles = Piles::default();
        let mut seen = [false; 52];
        for pile in &mut piles {
            for card in parts.next().unwrap_or("").split_whitespace() {
                let Ok(n) = card.parse::<usize>() else {
                    return false;
                };
                let (up, n) = (n >= 100, n % 100);
                if n >= 52 || std::mem::replace(&mut seen[n], true) {
                    return false;
                }
                pile.push(Card {
                    rank: n as u8 % 13 + 1,
                    suit: n as u8 / 13,
                    up,
                });
            }
        }
        self.piles = piles;
        self.moves = moves.unwrap_or(0);
        seen.iter().all(|s| *s) && !self.won()
    }
    fn won(&self) -> bool {
        self.piles[HOME..TABLE].iter().all(|p| p.len() == 13)
    }
    /// The top row is the stock, the waste, a gap and the four homes.
    fn pile_at(&self) -> usize {
        match self.at {
            (col, 1) => TABLE + col,
            (0, _) => STOCK,
            (1 | 2, _) => WASTE,
            (col, _) => HOME + col - 3,
        }
    }
    fn mark(&mut self) {
        self.past.push((self.piles.clone(), self.moves));
        self.said = "";
    }
    fn turn(&mut self) {
        self.picked = None;
        if self.piles[STOCK].is_empty() && self.piles[WASTE].is_empty() {
            return;
        }
        self.mark();
        if let Some(mut card) = self.piles[STOCK].pop() {
            card.up = true;
            self.piles[WASTE].push(card);
        } else {
            let mut back = std::mem::take(&mut self.piles[WASTE]);
            back.reverse();
            for card in &mut back {
                card.up = false;
            }
            self.piles[STOCK] = back;
        }
    }
    /// Moves the longest run that fits, or the top card home.
    fn shift(&mut self, from: usize, to: usize) -> bool {
        if from == to || to <= WASTE || from == STOCK {
            return false;
        }
        let source = &self.piles[from];
        let up = source.iter().rev().take_while(|c| c.up).count();
        let longest = if from < TABLE || to < TABLE {
            up.min(1)
        } else {
            up
        };
        let fits = |n: &usize| {
            let card = source[source.len() - n];
            if to < TABLE {
                goes_home(card, &self.piles[to])
            } else {
                goes_on(card, &self.piles[to])
            }
        };
        let Some(n) = (1..=longest).rev().find(fits) else {
            return false;
        };
        self.mark();
        let cut = self.piles[from].len() - n;
        let run = self.piles[from].split_off(cut);
        self.piles[to].extend(run);
        if let Some(top) = self.piles[from].last_mut() {
            top.up = true;
        }
        self.moves += 1;
        true
    }
    fn send_home(&mut self, from: usize) -> bool {
        (HOME..TABLE).any(|to| self.shift(from, to))
    }
    fn choose(&mut self, pile: usize) {
        self.said = "";
        match self.picked.take() {
            _ if pile == STOCK => self.turn(),
            None => {
                if self.piles[pile].last().is_some_and(|c| c.up) {
                    self.picked = Some(pile);
                }
            }
            Some(from) if from == pile => {
                // The same pile again: home if it can, else put back.
                self.send_home(pile);
            }
            Some(from) => {
                if !self.shift(from, pile) {
                    self.said = "It can't go there";
                }
            }
        }
    }
    fn undo(&mut self) {
        if let Some((piles, moves)) = self.past.pop() {
            self.piles = piles;
            self.moves = moves;
            self.picked = None;
        } else {
            self.said = "Nothing to undo";
        }
    }
    /// Every card that can go home, does.
    fn finish(&mut self) {
        self.picked = None;
        while (WASTE..PILES)
            .filter(|p| !(HOME..TABLE).contains(p))
            .any(|p| self.send_home(p))
        {}
    }
    fn card_size(&self) -> (f32, f32) {
        let w = ((self.area.w - 8.0) / 7.0 - 3.0).min(52.0);
        (w, w * 1.32)
    }
    fn slot(&self, pile: usize) -> Rect {
        let (w, h) = self.card_size();
        let step = w + 3.0;
        let x0 = self.area.cx() - step * 3.5 + 1.5;
        let (col, y) = match pile {
            STOCK => (0, self.area.y + 4.0),
            WASTE => (1, self.area.y + 4.0),
            p if p < TABLE => (p + 1, self.area.y + 4.0),
            p => (p - TABLE, self.area.y + h + 10.0),
        };
        Rect::new(x0 + col as f32 * step, y, w, h)
    }
    /// How far each card of a column sits under the one before it.
    fn steps(&self, pile: usize) -> (f32, f32) {
        let (_, h) = self.card_size();
        let cards = &self.piles[pile];
        let up = cards.iter().filter(|c| c.up).count().max(1) as f32 - 1.0;
        let down = cards.iter().filter(|c| !c.up).count() as f32;
        let room = self.area.bottom() - self.slot(pile).y - h - 3.0;
        let (a, b) = (h * 0.13, h * 0.34);
        let squeeze = (room / (down * a + up * b).max(1.0)).min(1.0);
        (a * squeeze, b * squeeze)
    }
}

impl Game for Solitaire {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: if self.said.is_empty() {
                format!("{} moves", self.moves)
            } else {
                self.said.into()
            },
            note: if self.picked.is_some() {
                "pick where".into()
            } else {
                String::new()
            },
        })
    }
    fn place(&mut self, area: Rect) {
        self.area = area;
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.arrow() {
            self.at = (
                super::along(self.at.0, dx, 7),
                super::along(self.at.1, dy, 2),
            );
            // Over the gap between the waste and the homes.
            if self.at == (2, 0) && dx != 0 {
                self.at.0 = if dx > 0 { 3 } else { 1 };
            }
            return true;
        }
        if again {
            return false;
        }
        match key {
            Key::Enter if self.won() => self.restart(),
            Key::Enter => self.choose(self.pile_at()),
            Key::Space => self.turn(),
            Key::Char('A') => {
                let from = self.picked.take().unwrap_or_else(|| self.pile_at());
                self.send_home(from);
            }
            Key::Char('F') => self.finish(),
            Key::Char('U') => self.undo(),
            Key::Delete => self.picked = None,
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.won() {
            return self.restart();
        }
        let (_, h) = self.card_size();
        let hit = (0..PILES).find(|p| {
            let mut r = self.slot(*p);
            if *p >= TABLE {
                r.h = (self.area.bottom() - r.y).max(h);
            }
            r.has(x, y)
        });
        if let Some(pile) = hit {
            self.at = match pile {
                STOCK => (0, 0),
                WASTE => (1, 0),
                p if p < TABLE => (p + 1, 0),
                p => (p - TABLE, 1),
            };
            self.choose(pile);
        }
    }
    fn restart(&mut self) {
        let mut deck: Vec<Card> = (0..52)
            .map(|n| Card {
                rank: n % 13 + 1,
                suit: n / 13,
                up: false,
            })
            .collect();
        self.rng.shuffle(&mut deck);
        self.piles = Piles::default();
        for col in 0..7 {
            let cut = deck.len() - col - 1;
            self.piles[TABLE + col] = deck.split_off(cut);
            if let Some(top) = self.piles[TABLE + col].last_mut() {
                top.up = true;
            }
        }
        self.piles[STOCK] = deck;
        self.past.clear();
        self.moves = 0;
        self.picked = None;
        self.said = "";
    }
    fn extras(&self) -> Vec<Extra> {
        vec![("Undo", 1), ("Send all home", 2)]
    }
    fn act(&mut self, id: u32) {
        if id == 1 {
            self.undo();
        } else {
            self.finish();
        }
    }
    fn keep(&mut self) {
        if self.won() {
            return store::forget(KEEP);
        }
        let piles: Vec<String> = self
            .piles
            .iter()
            .map(|p| {
                let cards: Vec<String> = p
                    .iter()
                    .map(|c| {
                        let n = u32::from(c.suit) * 13 + u32::from(c.rank) - 1;
                        (n + if c.up { 100 } else { 0 }).to_string()
                    })
                    .collect();
                cards.join(" ")
            })
            .collect();
        store::write(KEEP, &format!("{}|{}", self.moves, piles.join("|")));
    }

    fn draw(&self, c: &mut Canvas) {
        c.round(self.area, 8.0, FELT);
        let here = self.pile_at();
        for pile in 0..PILES {
            let slot = self.slot(pile);
            let cards = &self.piles[pile];
            let edge = |top: bool| {
                if top && self.picked == Some(pile) {
                    Some(GOLD)
                } else if top && here == pile && !self.won() {
                    Some(TEAL)
                } else {
                    None
                }
            };
            if cards.is_empty() {
                c.shape(slot.inset(0.5), 4.0, LINE, pen(1.0));
                let mark = slot.w * 0.26;
                match pile {
                    STOCK => c.ring(slot.cx(), slot.cy(), mark, LINE, 2.0),
                    WASTE => {}
                    p if p < TABLE => {
                        c.text("A", slot.cx(), slot.cy(), text(20.0, LINE).bold().centre())
                    }
                    _ => c.text("K", slot.cx(), slot.cy(), text(20.0, LINE).bold().centre()),
                }
                if let Some(color) = edge(true) {
                    c.frame(slot, 4.0, color, 2.0);
                }
            } else if pile < TABLE {
                let top = cards[cards.len() - 1];
                draw_card(c, slot, top, edge(true));
                if pile == STOCK {
                    c.text(
                        &cards.len().to_string(),
                        slot.cx(),
                        slot.cy(),
                        text(13.0, WHITE).bold().centre(),
                    );
                }
            } else {
                let (down, up) = self.steps(pile);
                let mut r = slot;
                for (i, card) in cards.iter().enumerate() {
                    draw_card(c, r, *card, edge(i + 1 == cards.len()));
                    r.y += if card.up { up } else { down };
                }
            }
        }
        if self.won() {
            let title = "All 52 are home";
            let note = format!("{} moves. Enter deals again", self.moves);
            verdict(c, self.area, title, &note, ACCENT);
        }
    }
}

const RANKS: [&str; 13] = [
    "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K",
];

fn draw_card(c: &mut Canvas, r: Rect, card: Card, edge: Option<u32>) {
    let r = r.inset(0.25);
    if card.up {
        let picked = edge == Some(GOLD);
        c.round(
            r,
            4.0,
            if picked {
                mix(WHITE, GOLD, 0.25)
            } else {
                WHITE
            },
        );
        c.frame(r, 4.0, 0xFF9A_B8AA, 0.7);
        let ink = if card.red() { 0xFFD6_304A } else { 0xFF1B_1F2E };
        let size = r.w * 0.36;
        let y = r.y + size * 0.62;
        c.text(
            RANKS[card.rank as usize - 1],
            r.x + 3.0,
            y,
            text(size, ink).bold(),
        );
        c.suit(card.suit, r.right() - size * 0.55, y, size * 0.38, ink);
        c.suit(card.suit, r.cx(), r.y + r.h * 0.64, r.w * 0.24, ink);
    } else {
        c.round(r, 4.0, 0xFF2D_4A8A);
        c.frame(r, 4.0, WHITE, 1.0);
        c.shape(r.inset(4.0), 2.0, fade(WHITE, 0.25), pen(1.0));
    }
    if let Some(color) = edge {
        c.frame(r, 4.0, color, 2.2);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn card(rank: u8, suit: u8) -> Card {
        Card {
            rank,
            suit,
            up: true,
        }
    }

    #[test]
    fn the_deal_has_every_card_once() {
        let s = Solitaire::new(Rng::new(9));
        assert_eq!(s.piles.iter().map(Vec::len).sum::<usize>(), 52);
        assert_eq!(s.piles[STOCK].len(), 24);
        for col in 0..7 {
            assert_eq!(s.piles[TABLE + col].len(), col + 1);
            assert_eq!(s.piles[TABLE + col].iter().filter(|c| c.up).count(), 1);
        }
    }

    #[test]
    fn runs_move_together_and_turn_what_they_leave() {
        let mut s = Solitaire::new(Rng::new(9));
        s.piles = Piles::default();
        s.piles[TABLE] = vec![
            Card {
                up: false,
                ..card(4, 0)
            },
            card(9, 1),
            card(8, 0),
        ];
        s.piles[TABLE + 1] = vec![card(10, 3)];
        assert!(s.shift(TABLE, TABLE + 1));
        assert_eq!(s.piles[TABLE + 1].len(), 3);
        assert!(s.piles[TABLE][0].up);
        assert!(!s.shift(TABLE, TABLE + 2), "only a king starts a column");
        s.undo();
        assert_eq!(s.piles[TABLE].len(), 3);
        assert!(!s.piles[TABLE][0].up);
    }

    #[test]
    fn the_waste_goes_back_under_the_stock_in_order() {
        let mut s = Solitaire::new(Rng::new(9));
        let before = s.piles[STOCK].clone();
        for _ in 0..25 {
            s.turn();
        }
        assert_eq!(s.piles[STOCK], before);
    }

    #[test]
    fn finishing_sends_every_card_that_can_go() {
        let mut s = Solitaire::new(Rng::new(9));
        s.piles = Piles::default();
        for suit in 0..4 {
            s.piles[TABLE + suit as usize] = (1..=13).rev().map(|r| card(r, suit)).collect();
        }
        s.finish();
        assert!(s.won());
    }
}
