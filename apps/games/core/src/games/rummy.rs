//! Indian Rummy, thirteen cards; Filmi Rummy is the same with film-set cards.

use super::cards::{self, Card, Edge, Style, Table, SLIDE, THINK};
use super::melds::{meld, Meld, Split};
use crate::canvas::{text, Canvas, Rect, GOLD, TEAL};
use crate::game::{Bar, Extra, Game, Key};
use crate::rng::Rng;

const PLAYERS: usize = 3;
const HAND: usize = 13;
const WRONG: u32 = 80;

pub struct Rummy {
    table: Table,
    style: Style,
    hands: Vec<Vec<Card>>,
    /// Your groups: true where one ends.
    gaps: Vec<bool>,
    stock: Vec<Card>,
    open: Vec<Card>,
    wild: u8,
    turn: usize,
    drawn: bool,
    /// The card you are carrying along your hand.
    held: bool,
    over: bool,
    winner: Option<usize>,
    points: [u32; PLAYERS],
    /// Points left in your hand, and whether it can be declared.
    left: u32,
    ready: bool,
    note: String,
    hint: String,
    /// Asked once before a wrong declaration.
    sure: bool,
}

impl Rummy {
    pub fn new(style: Style, rng: Rng) -> Self {
        let mut game = Self {
            table: Table::new(rng, PLAYERS),
            style,
            hands: Vec::new(),
            gaps: Vec::new(),
            stock: Vec::new(),
            open: Vec::new(),
            wild: 1,
            turn: 0,
            drawn: false,
            held: false,
            over: false,
            winner: None,
            points: [0; PLAYERS],
            left: 0,
            ready: false,
            note: String::new(),
            hint: String::new(),
            sure: false,
        };
        game.restart();
        game
    }

    fn weigh(&mut self) {
        let mut split = Split::new(&self.hands[0], self.wild);
        self.left = split.left(split.all());
        self.ready = self.drawn && (0..self.hands[0].len()).any(|i| split.wins_without(i));
        self.hint.clear();
        self.sure = false;
    }
    /// The open pile, all but its top card, is shuffled into an empty stock.
    fn refill(&mut self) {
        if self.stock.is_empty() {
            if let Some(top) = self.open.pop() {
                self.stock = std::mem::take(&mut self.open);
                self.table.rng.shuffle(&mut self.stock);
                self.open.push(top);
            }
        }
    }
    fn draw_card(&mut self, from_open: bool) {
        if self.over || self.turn != 0 || self.drawn {
            return;
        }
        self.refill();
        let card = if from_open {
            self.open.pop()
        } else {
            self.stock.pop()
        };
        let Some(card) = card else { return };
        self.note = format!("You drew the {}", self.style.name(card));
        if let Some(last) = self.gaps.last_mut() {
            *last = true;
        }
        self.hands[0].push(card);
        self.gaps.push(false);
        self.drawn = true;
        self.held = false;
        self.table.at = self.hands[0].len() - 1;
        self.weigh();
    }
    /// Takes a card out of your hand; its group keeps its end.
    fn pull(&mut self, at: usize) -> Card {
        let card = self.hands[0].remove(at);
        let ended = self.gaps.remove(at);
        if ended && at > 0 {
            self.gaps[at - 1] = true;
        }
        if let Some(last) = self.gaps.last_mut() {
            *last = false;
        }
        self.table.step(0, self.hands[0].len());
        self.held = false;
        card
    }
    fn throw(&mut self) {
        if self.over || self.turn != 0 {
            return;
        }
        if !self.drawn {
            self.note = "Draw a card first: Z the stock, X the open pile".into();
            return;
        }
        let card = self.pull(self.table.at);
        self.open.push(card);
        self.drawn = false;
        self.turn = 1;
        self.note = format!("You threw the {}", self.style.name(card));
        self.table.wait = THINK;
        self.table.since = 0.0;
        self.weigh();
    }
    fn declare(&mut self) {
        if self.over || self.turn != 0 {
            return;
        }
        if !self.drawn {
            self.note = "Draw a card first, then declare".into();
            return;
        }
        let at = self.table.at;
        let mut split = Split::new(&self.hands[0], self.wild);
        if split.wins_without(at) {
            let card = self.pull(at);
            self.open.push(card);
            return self.finish(0);
        }
        if let Some(other) = (0..self.hands[0].len()).find(|i| split.wins_without(*i)) {
            // It is a winning hand, only with another card to finish on.
            self.table.at = other;
            let card = self.style.name(self.hands[0][other]);
            self.note = format!("Finish on the {card}: M again");
            return;
        }
        if !self.sure {
            self.sure = true;
            self.note = format!("It isn't complete. M again costs {WRONG} points");
            return;
        }
        self.over = true;
        self.points[0] = WRONG;
        self.note = format!("Declared wrongly: {WRONG} points");
    }
    fn finish(&mut self, p: usize) {
        for q in 0..PLAYERS {
            self.points[q] = if q == p {
                0
            } else {
                Split::new(&self.hands[q], self.wild).penalty()
            };
        }
        self.winner = Some(p);
        self.over = true;
        self.note = self.table.says(p, "declared and win", "declared and wins");
    }
    /// Another player's whole turn.
    fn think(&mut self) {
        let p = self.turn;
        self.refill();
        let mut now = Split::new(&self.hands[p], self.wild);
        let before = now.left(now.all());
        let useful = self.open.last().copied().filter(|top| {
            let mut with = self.hands[p].clone();
            with.push(*top);
            Split::new(&with, self.wild).throw().1 < before
        });
        let (card, how) = match useful {
            Some(card) => {
                self.open.pop();
                (card, format!("took the {}", self.style.name(card)))
            }
            None => match self.stock.pop() {
                Some(card) => (card, "drew".into()),
                None => return self.finish(p),
            },
        };
        self.hands[p].push(card);
        let mut split = Split::new(&self.hands[p], self.wild);
        let n = self.hands[p].len();
        let win = (0..n).find(|i| split.wins_without(*i));
        let out = win.unwrap_or_else(|| split.throw().0);
        let thrown = self.hands[p].remove(out);
        self.open.push(thrown);
        if win.is_some() {
            return self.finish(p);
        }
        self.table.since = 0.0;
        self.table.wait = THINK;
        let name = self.style.name(thrown);
        self.note = format!("{} {how}, threw the {name}", self.table.names[p]);
        self.turn = (p + 1) % PLAYERS;
    }

    fn group(&mut self) {
        let (hand, gaps) = Split::new(&self.hands[0], self.wild).arranged();
        self.hands[0] = hand;
        self.gaps = gaps;
        self.held = false;
        self.note = "Your best groups, sequences first".into();
    }
    fn sort(&mut self) {
        cards::sort(&mut self.hands[0]);
        self.gaps.fill(false);
        self.held = false;
        self.note = "Sorted by suit".into();
    }
    /// Ends a group after the cursor's card, or joins it to the next.
    fn split(&mut self) {
        let at = self.table.at;
        if at + 1 < self.gaps.len() {
            self.gaps[at] = !self.gaps[at];
        }
    }
    fn help(&mut self) {
        let mut split = Split::new(&self.hands[0], self.wild);
        let name = |c: Card| self.style.name(c);
        self.hint = if !self.drawn {
            let before = split.left(split.all());
            let fits = self.open.last().copied().filter(|top| {
                let mut with = self.hands[0].clone();
                with.push(*top);
                let mut with = Split::new(&with, self.wild);
                let (out, left) = with.throw();
                let it = 1 << (self.hands[0].len());
                let rest = with.all() & !(1 << out);
                left < before && with.melds(rest).iter().any(|(g, _)| g & it != 0)
            });
            match fits {
                Some(top) => format!("Take the {}: it fits a meld", name(top)),
                None => "Draw from the stock: the open card doesn't help".into(),
            }
        } else if let Some(i) = (0..self.hands[0].len()).find(|i| split.wins_without(*i)) {
            self.table.at = i;
            format!("Declare, finishing on the {}", name(self.hands[0][i]))
        } else {
            let (i, _) = split.throw();
            self.table.at = i;
            format!("Throw the {}", name(self.hands[0][i]))
        };
    }
    fn walk(&mut self, by: i32) {
        let from = self.table.at;
        self.table.step(by, self.hands[0].len());
        let to = self.table.at;
        if self.held && from != to {
            // The first step past a group's end only changes groups.
            let edge = from.min(to);
            if self.gaps[edge] {
                let lone = if by > 0 {
                    from == 0 || self.gaps[from - 1]
                } else {
                    from + 1 == self.gaps.len() || self.gaps[from]
                };
                self.table.at = from;
                self.gaps[edge] = false;
                if by > 0 && from > 0 && !lone {
                    self.gaps[from - 1] = true;
                } else if by < 0 && from + 1 < self.gaps.len() && !lone {
                    self.gaps[from] = true;
                }
            } else {
                self.hands[0].swap(from, to);
            }
        }
    }
    fn waiting(&self) -> bool {
        !self.over && self.turn != 0
    }
    /// The groups as (first, one past the last).
    fn groups(&self) -> Vec<(usize, usize)> {
        let mut out = Vec::new();
        let mut from = 0;
        for i in 0..self.gaps.len() {
            if self.gaps[i] || i + 1 == self.gaps.len() {
                out.push((from, i + 1));
                from = i + 1;
            }
        }
        out
    }
    fn fan(&self) -> Vec<Rect> {
        self.table.fan(self.hands[0].len(), 43.0, |i| {
            if self.gaps.get(i) == Some(&true) {
                6.0
            } else {
                0.0
            }
        })
    }
    /// The stock and the open pile.
    fn piles(&self) -> [Rect; 2] {
        let (x, _) = self.table.middle();
        let (w, h) = self.table.lying();
        let top = self.table.seat(1).y + 12.0;
        [
            Rect::new(x - w - 5.0, top, w, h),
            Rect::new(x + 5.0, top, w, h),
        ]
    }
    fn press_button(&mut self, i: usize) {
        match i {
            0 => self.throw(),
            1 => self.declare(),
            2 => self.group(),
            _ => self.help(),
        }
    }
}

impl Game for Rummy {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: format!("{} points", self.left),
            note: "left".into(),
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
    fn restart(&mut self) {
        let mut pack = cards::pack(&mut self.table.rng, 2, 2);
        self.hands = (0..PLAYERS).map(|_| cards::deal(&mut pack, HAND)).collect();
        cards::sort(&mut self.hands[0]);
        self.gaps = vec![false; HAND];
        self.wild = match pack.pop() {
            Some(card) if !card.joker() => card.rank,
            _ => 1 + self.table.rng.below(13) as u8,
        };
        self.open = cards::deal(&mut pack, 1);
        self.stock = pack;
        self.turn = 0;
        self.drawn = false;
        self.held = false;
        self.over = false;
        self.winner = None;
        self.points = [0; PLAYERS];
        self.note.clear();
        self.table.at = 0;
        self.table.since = 9.0;
        self.weigh();
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.arrow() {
            self.walk(dx + dy);
            return true;
        }
        if again {
            return false;
        }
        if self.over {
            if key.go() {
                self.restart();
            }
            return key.go();
        }
        match key {
            _ if self.waiting() && key.go() => self.table.wait = 0.0,
            Key::Enter => self.throw(),
            Key::Space => self.held = !self.held,
            Key::Char('Z') => self.draw_card(false),
            Key::Char('X') => self.draw_card(true),
            Key::Char('M') => self.declare(),
            Key::Char('G') => self.group(),
            Key::Char('V') => self.split(),
            Key::Char('H') => self.help(),
            Key::Char('O') => self.sort(),
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.over {
            return self.restart();
        }
        let foot = self.table.foot(4);
        let [stock, open] = self.piles();
        if let Some(i) = foot.iter().position(|r| r.has(x, y)) {
            self.press_button(i);
        } else if stock.has(x, y) {
            self.draw_card(false);
        } else if open.has(x, y) {
            self.draw_card(true);
        } else if let Some(i) = Table::hit(&self.fan(), x, y) {
            // Touched again it is picked up, and touched elsewhere it goes there.
            if self.held {
                while self.table.at != i {
                    let by = if i > self.table.at { 1 } else { -1 };
                    let was = (self.table.at, self.gaps.clone());
                    self.walk(by);
                    if was == (self.table.at, self.gaps.clone()) {
                        break;
                    }
                }
                self.held = false;
            } else if self.table.at == i {
                self.held = true;
            } else {
                self.table.at = i;
            }
        } else if self.waiting() {
            self.table.wait = 0.0;
        }
    }
    fn extras(&self) -> Vec<Extra> {
        vec![("Sort by suit", 1), ("Split or join a group", 2)]
    }
    fn act(&mut self, id: u32) {
        if self.over {
            return;
        }
        if id == 1 {
            self.sort();
        } else {
            self.split();
        }
    }

    fn draw(&self, c: &mut Canvas) {
        let t = &self.table;
        t.felt(c);
        for p in 1..PLAYERS {
            let on = self.waiting() && self.turn == p;
            t.player(c, p, &format!("{} cards", self.hands[p].len()), on, false);
        }
        let [stock, open] = self.piles();
        for i in 0..3.min(self.stock.len()) {
            let by = i as f32 * 1.5;
            cards::back(
                c,
                Rect::new(stock.x - by, stock.y - by, stock.w, stock.h),
                false,
            );
        }
        let mut top = open;
        if let Some(card) = self.open.last() {
            if t.since < SLIDE {
                let last = (self.turn + PLAYERS - 1) % PLAYERS;
                let s = t.seat(last);
                let s = Rect::new(s.cx() - open.w / 2.0, s.cy() - open.h / 2.0, open.w, open.h);
                if let Some(under) = self.open.len().checked_sub(2) {
                    cards::face(c, open, self.open[under], Edge::None, self.style);
                }
                top = cards::between(s, open, t.since / SLIDE);
            }
            cards::face(c, top, *card, Edge::None, self.style);
        }
        let drawing = self.turn == 0 && !self.drawn && !self.over;
        if drawing {
            c.frame(stock.inset(-2.0), 6.0, cards::ACCENT, 1.5);
            c.frame(open.inset(-2.0), 6.0, cards::ACCENT, 1.5);
        }
        let label = text(9.5, 0xFFCF_E8DC).centre();
        let count = format!("Stock Z  {}", self.stock.len());
        c.text(&count, stock.cx() - 8.0, stock.bottom() + 9.0, label);
        c.text("Open X", open.cx() + 6.0, open.bottom() + 9.0, label);
        let wild = format!("Wild: {}", cards::ranks(self.wild, true));
        let seat = t.seat(1);
        c.text(
            &wild,
            seat.cx(),
            seat.bottom() + 13.0,
            text(11.0, GOLD).bold().centre(),
        );

        let fan = self.fan();
        let hand = &self.hands[0];
        for (i, (r, card)) in fan.iter().zip(hand).enumerate() {
            let here = i == t.at && !self.over;
            let mut r = *r;
            if here {
                r.y -= if self.held { 13.0 } else { 7.0 };
            }
            cards::face(c, r, *card, Edge::of(here, here && self.held), self.style);
        }
        // What each group makes, under it.
        for (from, to) in self.groups() {
            if to - from < 3 {
                continue;
            }
            let (a, b) = (fan[from], fan[to - 1]);
            let end = if to == hand.len() {
                b.right()
            } else {
                fan[to].x - 2.0
            };
            let y = a.bottom() + 7.0;
            let kind = meld(&hand[from..to], self.wild);
            let (says, ink) = match kind {
                Some(kind) => (kind.name(), if kind == Meld::Pure { GOLD } else { TEAL }),
                None if self.gaps.iter().any(|g| *g) => ("no meld yet", 0xFFCF_E8DC),
                None => continue,
            };
            let room = (end - a.x).max(30.0);
            c.text(
                says,
                a.x + room / 2.0,
                y,
                text(9.0, ink).bold().centre().within(room),
            );
        }

        let first = fan[0];
        let line = Rect::new(t.area.x + 8.0, first.y - 31.0, t.area.w - 16.0, 20.0);
        let says = if !self.hint.is_empty() {
            self.hint.clone()
        } else if self.waiting() {
            self.note.clone()
        } else if drawing && self.note.is_empty() {
            "Draw from the stock or the open pile".into()
        } else if self.ready && !self.sure {
            "Your hand is complete: declare it with M".into()
        } else {
            self.note.clone()
        };
        t.note(c, line, &says);

        let labels = [
            ("Throw  Enter", self.turn == 0 && self.drawn),
            ("Declare  M", self.turn == 0 && self.drawn),
            ("Group  G", true),
            ("Hint  H", true),
        ];
        cards::buttons(c, &t.foot(4), &labels, self.ready.then_some(1));

        if self.over {
            let rows: Vec<(String, String)> = (0..PLAYERS)
                .map(|p| {
                    let says = match (self.winner, self.points[p]) {
                        (Some(w), _) if w == p => "won".into(),
                        (_, n) => format!("{n} points"),
                    };
                    (t.names[p].clone(), says)
                })
                .collect();
            t.result(c, &self.note, &rows, "Enter deals again");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn count(g: &Rummy) -> usize {
        g.hands.iter().map(Vec::len).sum::<usize>() + g.stock.len() + g.open.len()
    }

    #[test]
    fn a_deal_is_played_to_its_end() {
        let mut won = 0;
        for seed in 0..12 {
            let mut g = Rummy::new(Style::Plain, Rng::new(seed));
            for _ in 0..400 {
                if g.over {
                    break;
                }
                assert_eq!(count(&g), 105, "the card turned for the wild one is out");
                if g.waiting() {
                    g.think();
                } else if g.drawn {
                    g.help();
                    if g.ready {
                        g.declare();
                    } else {
                        g.throw();
                    }
                } else {
                    g.help();
                    g.draw_card(g.hint.starts_with("Take"));
                }
                assert_eq!(g.gaps.len(), g.hands[0].len());
            }
            if let Some(w) = g.winner {
                won += 1;
                assert_eq!(g.points[w], 0);
                assert!((0..PLAYERS).all(|p| p == w || g.points[p] > 0));
            }
        }
        assert!(won >= 10, "{won} of 12 ended with a winner");
    }

    #[test]
    fn a_wrong_declaration_is_asked_about_first() {
        let mut g = Rummy::new(Style::Plain, Rng::new(3));
        g.draw_card(false);
        g.declare();
        assert!(!g.over);
        g.declare();
        assert!(g.over && g.points[0] == WRONG);
    }

    #[test]
    fn a_held_card_goes_from_group_to_group() {
        let mut g = Rummy::new(Style::Plain, Rng::new(3));
        g.table.at = 2;
        g.split();
        assert_eq!(g.groups(), [(0, 3), (3, 13)]);
        let card = g.hands[0][2];
        g.held = true;
        g.walk(1);
        assert_eq!(g.groups(), [(0, 2), (2, 13)]);
        assert_eq!(g.hands[0][2], card);
        g.walk(1);
        assert_eq!(g.hands[0][3], card);
        g.walk(-1);
        g.walk(-1);
        assert_eq!(g.groups(), [(0, 3), (3, 13)]);
    }
}
