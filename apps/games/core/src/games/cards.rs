//! What the card games share: a pack, how a card looks, and the table with its
//! seats, its hand and its pace.

use super::{boards, button};
use crate::canvas::{fade, mix, pen, text, Canvas, Color, Path, Rect, FILL, GOLD, TEAL, WHITE};
use crate::rng::Rng;

/// Seconds a player across the table takes over a card, a bid, and how long a
/// full trick lies on the table.
pub const THINK: f32 = 1.4;
pub const BID: f32 = 1.1;
pub const HOLD: f32 = 2.6;
/// A card's way from a seat to the middle.
pub const SLIDE: f32 = 0.35;

pub const ACCENT: Color = 0xFFFF_C72C;
pub const PALE: Color = 0xFFE6_C7D3;
const FELT: Color = 0xFF1F_6B4F;
const BRASS: Color = 0xFFC9_A14A;
const SEAT: Color = 0xFF2A_0F1C;

pub const SPADES: u8 = 0;
pub const CLUBS: u8 = 3;
pub const SUITS: [&str; 4] = ["spades", "hearts", "diamonds", "clubs"];
const RANKS: [&str; 14] = [
    "", "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K",
];

/// 1 for an ace to 13 for a king, and 0 for a joker; suits as in `SUITS`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Card {
    pub rank: u8,
    pub suit: u8,
}

impl Card {
    pub const JOKER: Self = Self { rank: 0, suit: 0 };

    pub fn joker(self) -> bool {
        self.rank == 0
    }
    pub fn red(self) -> bool {
        self.suit == 1 || self.suit == 2
    }
    /// The ace is over the king.
    pub fn high(self) -> u32 {
        if self.rank == 1 {
            14
        } else {
            u32::from(self.rank)
        }
    }
    /// What it counts in rummy: ten for an ace or a court card.
    pub fn points(self) -> u32 {
        match self.rank {
            1 | 10.. => 10,
            n => u32::from(n),
        }
    }
    pub fn name(self) -> String {
        if self.joker() {
            "joker".into()
        } else {
            format!("{} of {}", rank(self.rank), SUITS[self.suit as usize])
        }
    }
}

pub fn rank(rank: u8) -> &'static str {
    RANKS[rank as usize]
}

/// "ace", "5" or "jack", more than one if `many`.
pub fn ranks(rank: u8, many: bool) -> String {
    let one = match rank {
        1 => "ace",
        11 => "jack",
        12 => "queen",
        13 => "king",
        n => RANKS[n as usize],
    };
    format!("{one}{}", if many { "s" } else { "" })
}

pub fn pack(rng: &mut Rng, packs: usize, jokers: usize) -> Vec<Card> {
    let mut all: Vec<Card> = (0..packs)
        .flat_map(|_| (0..4).flat_map(|suit| (1..=13).map(move |rank| Card { rank, suit })))
        .chain(std::iter::repeat_n(Card::JOKER, jokers))
        .collect();
    rng.shuffle(&mut all);
    all
}

/// Suits together with the colours in turn, high cards first, jokers last.
pub fn sort(hand: &mut [Card]) {
    hand.sort_by_key(|c| {
        let suit = [0, 1, 3, 2][c.suit as usize];
        (c.joker(), suit, 20 - c.high())
    });
}

/// The next `n` cards of a pack.
pub fn deal(pack: &mut Vec<Card>, n: usize) -> Vec<Card> {
    pack.split_off(pack.len().saturating_sub(n))
}

/// The plain pack, or Filmi Rummy's four roles in place of its suits.
#[derive(Clone, Copy, PartialEq, Default)]
pub enum Style {
    #[default]
    Plain,
    Filmi,
}

const ROLES: [&str; 4] = [
    "Veer the hero",
    "Anaya the heroine",
    "Kaal the villain",
    "Taal Haveli",
];

impl Style {
    fn ink(self, card: Card) -> Color {
        match self {
            _ if card.joker() => 0xFFB3_541E,
            Style::Plain if card.red() => 0xFFD6_304A,
            Style::Plain => 0xFF1B_1F2E,
            Style::Filmi => {
                [0xFF1F_6E96, 0xFF8A_3FA0, 0xFF12_171C, 0xFF2E_7D57][card.suit as usize]
            }
        }
    }
    pub fn name(self, card: Card) -> String {
        match self {
            Style::Plain => card.name(),
            Style::Filmi if card.joker() => "plot twist".into(),
            Style::Filmi => format!("{}, scene {}", ROLES[card.suit as usize], rank(card.rank)),
        }
    }
    fn mark(self, c: &mut Canvas, suit: u8, x: f32, y: f32, r: f32, ink: Color) {
        if self == Style::Plain {
            return c.suit(suit, x, y, r, ink);
        }
        match suit {
            0 => c.star(x, y, r, ink, true),
            1 => {
                let crown = [
                    (-0.9, 0.7),
                    (-1.0, -0.5),
                    (-0.45, 0.05),
                    (0.0, -0.9),
                    (0.45, 0.05),
                    (1.0, -0.5),
                    (0.9, 0.7),
                ];
                c.poly(&crown.map(|(a, b)| (x + a * r, y + b * r)), ink);
            }
            2 => {
                // A masked face.
                c.circle(x, y, r * 0.9, ink);
                c.rect(
                    Rect::new(x - r * 0.75, y - r * 0.4, r * 1.5, r * 0.5),
                    WHITE,
                );
                c.circle(x - r * 0.35, y - r * 0.15, r * 0.17, ink);
                c.circle(x + r * 0.35, y - r * 0.15, r * 0.17, ink);
            }
            _ => {
                let roof = [(-1.0, 0.0), (0.0, -0.95), (1.0, 0.0)];
                c.poly(&roof.map(|(a, b)| (x + a * r, y + b * r)), ink);
                c.rect(Rect::new(x - r * 0.7, y, r * 1.4, r * 0.8), ink);
                c.rect(
                    Rect::new(x - r * 0.2, y + r * 0.25, r * 0.4, r * 0.55),
                    WHITE,
                );
            }
        }
    }
}

/// How a card stands out.
#[derive(Clone, Copy, PartialEq, Default)]
pub enum Edge {
    #[default]
    None,
    /// The cursor is on it.
    Here,
    /// It is picked, and so the cursor may be too.
    Picked,
    PickedHere,
    /// It can't be played now.
    Dim,
}

impl Edge {
    pub fn of(here: bool, picked: bool) -> Self {
        match (here, picked) {
            (true, true) => Edge::PickedHere,
            (true, false) => Edge::Here,
            (false, true) => Edge::Picked,
            _ => Edge::None,
        }
    }
}

/// A card face up. Rank and suit are at its left, where a fan leaves room.
pub fn face(c: &mut Canvas, r: Rect, card: Card, edge: Edge, style: Style) {
    let round = r.w * 0.1;
    let picked = matches!(edge, Edge::Picked | Edge::PickedHere);
    let paper = match edge {
        Edge::Dim => 0xFFA9_B8B2,
        _ if picked => mix(WHITE, GOLD, 0.3),
        _ => 0xFFFB_FCFF,
    };
    c.round(r, round, paper);
    c.frame(r, round, 0xFF5E_7A70, 0.8);
    let ink = style.ink(card);
    let size = r.w * 0.34;
    let x = r.x + r.w * 0.17;
    if card.joker() {
        let word = if style == Style::Filmi {
            "TWIST"
        } else {
            "JOKER"
        };
        for (i, letter) in word.char_indices() {
            let y = r.y + r.h * 0.13 + i as f32 * r.h * 0.17;
            let t = text(r.w * 0.22, ink).bold().centre();
            c.text(&word[i..i + letter.len_utf8()], x, y, t);
        }
        c.star(r.x + r.w * 0.62, r.cy(), r.w * 0.27, ink, true);
    } else {
        // The ten has two figures to fit beside the next card.
        let (big, x10) = if card.rank == 10 {
            (0.8, 0.03)
        } else {
            (1.0, 0.0)
        };
        let t = text(size * big, ink).bold().centre();
        c.text(rank(card.rank), x + r.w * x10, r.y + size * 0.68, t);
        style.mark(c, card.suit, x, r.y + size * 1.62, size * 0.36, ink);
        style.mark(
            c,
            card.suit,
            r.x + r.w * 0.6,
            r.y + r.h * 0.62,
            r.w * 0.25,
            ink,
        );
    }
    match edge {
        Edge::Here | Edge::PickedHere => c.frame(r, round, TEAL, 2.4),
        Edge::Picked => c.frame(r, round, GOLD, 2.0),
        _ => {}
    }
}

/// A card face down.
pub fn back(c: &mut Canvas, r: Rect, here: bool) {
    let round = r.w * 0.1;
    c.round(r, round, 0xFF8C_1D3F);
    c.frame(r, round, 0xFFFB_FCFF, 1.0);
    let inner = r.inset(r.w * 0.12);
    c.frame(inner, round * 0.6, fade(GOLD, 0.7), 0.8);
    let (x, y, s) = (inner.cx(), inner.cy(), inner.w * 0.3);
    let diamond = [(x, y - s * 1.3), (x + s, y), (x, y + s * 1.3), (x - s, y)];
    c.path(&Path::poly(&diamond), fade(GOLD, 0.55), FILL);
    if here {
        c.frame(r, round, TEAL, 2.4);
    }
}

/// Where a card lies between two places.
pub fn between(a: Rect, b: Rect, t: f32) -> Rect {
    let t = t.clamp(0.0, 1.0);
    let t = 1.0 - (1.0 - t).powi(3);
    let m = |p: f32, q: f32| p + (q - p) * t;
    Rect::new(m(a.x, b.x), m(a.y, b.y), m(a.w, b.w), m(a.h, b.h))
}

/// The table: who sits at it, the cursor along your hand, and the clock.
pub struct Table {
    pub rng: Rng,
    pub names: Vec<String>,
    pub area: Rect,
    /// The card under the cursor.
    pub at: usize,
    /// Until the next thing happens by itself.
    pub wait: f32,
    /// Since the last card was put down.
    pub since: f32,
}

impl Table {
    pub fn new(mut rng: Rng, players: usize) -> Self {
        let names = boards::names(&mut rng, players - 1);
        Self {
            rng,
            names,
            area: Rect::default(),
            at: 0,
            wait: 0.0,
            since: 9.0,
        }
    }
    pub fn players(&self) -> usize {
        self.names.len()
    }
    /// "You win", or "Meera wins".
    pub fn says(&self, player: usize, you: &str, they: &str) -> String {
        let does = if player == 0 { you } else { they };
        format!("{} {does}", self.names[player])
    }
    fn tall(&self) -> bool {
        self.area.h > self.area.w * 1.2
    }
    /// The width of a card in your hand of `n`.
    fn card(&self, n: usize) -> f32 {
        let most = if self.tall() { 66.0 } else { 46.0 };
        if n > 0 && n <= 4 {
            most * 1.2
        } else {
            most
        }
    }
    /// The line for a word on what is going on, over the hand.
    pub fn line(&self, hand: Rect) -> Rect {
        Rect::new(self.area.x + 8.0, hand.y - 26.0, self.area.w - 16.0, 20.0)
    }
    /// Your hand of `n` as a fan, in two rows when it is long. `gaps` is how
    /// much room to leave after each card besides.
    pub fn fan(&self, n: usize, under: f32, gap: impl Fn(usize) -> f32) -> Vec<Rect> {
        let area = self.area.inset(7.0);
        let w = self.card(n);
        let h = w * 1.36;
        let rows = if n > 17 { 2 } else { 1 };
        let each = n.div_ceil(rows).max(1);
        let mut out = Vec::with_capacity(n);
        for row in 0..rows {
            let cards = (row * each)..((row + 1) * each).min(n);
            let count = cards.len().max(1);
            let gaps: f32 = cards.clone().take(count - 1).map(&gap).sum();
            let step = ((area.w - w - gaps) / (count.max(2) - 1) as f32).min(w + 4.0);
            let long = w + step * (count - 1) as f32 + gaps;
            let mut x = area.cx() - long / 2.0;
            let up = (rows - 1 - row) as f32 * h * 0.5;
            let y = area.bottom() - under - h - up;
            for i in cards {
                out.push(Rect::new(x, y, w, h));
                x += step + gap(i);
            }
        }
        out
    }
    /// The card of a fan under a point: the one drawn last, if two are.
    pub fn hit(fan: &[Rect], x: f32, y: f32) -> Option<usize> {
        let near = |r: &Rect| Rect::new(r.x, r.y - 8.0, r.w, r.h + 16.0).has(x, y);
        fan.iter().rposition(near)
    }
    pub fn step(&mut self, by: i32, n: usize) {
        self.at = super::along(self.at.min(n.max(1) - 1), by, n.max(1));
    }

    /// Where a player sits: you below, the others round from your left.
    pub fn seat(&self, player: usize) -> Rect {
        let a = self.area;
        let (w, h) = if self.tall() {
            (104.0, 40.0)
        } else {
            (88.0, 31.0)
        };
        let top = a.y + 8.0;
        let side = top + a.h * if self.tall() { 0.16 } else { 0.24 };
        match (self.players(), player) {
            (_, 0) => Rect::new(a.cx() - w / 2.0, a.bottom() - h, w, h),
            (3, 1) => Rect::new(a.x + 10.0, top, w, h),
            (3, _) => Rect::new(a.right() - w - 10.0, top, w, h),
            (_, 1) => Rect::new(a.x + 8.0, side, w, h),
            (_, 2) => Rect::new(a.cx() - w / 2.0, top, w, h),
            _ => Rect::new(a.right() - w - 8.0, side, w, h),
        }
    }
    /// The middle of the table, clear of the seats.
    pub fn middle(&self) -> (f32, f32) {
        let share = if self.tall() { 0.36 } else { 0.42 };
        (self.area.cx(), self.area.y + self.area.h * share)
    }
    /// The size of a card lying on the table.
    pub fn lying(&self) -> (f32, f32) {
        let w = if self.tall() { 56.0 } else { 38.0 };
        (w, w * 1.36)
    }
    /// Where a player's card lies in a trick.
    pub fn spot(&self, player: usize) -> Rect {
        let (x, y) = self.middle();
        let (w, h) = self.lying();
        let (dx, dy) = match (self.players(), player) {
            (_, 0) => (0.0, 0.42),
            (3, 1) => (-0.75, -0.42),
            (3, _) => (0.75, -0.42),
            (_, 1) => (-1.25, 0.0),
            (_, 2) => (0.0, -0.62),
            _ => (1.25, 0.0),
        };
        Rect::new(x + dx * w - w / 2.0, y + dy * h - h / 2.0, w, h)
    }

    pub fn felt(&self, c: &mut Canvas) {
        let a = self.area;
        c.round(a, 10.0, FELT);
        let ring = Rect::new(a.x + a.w * 0.15, a.y + a.h * 0.1, a.w * 0.7, a.h * 0.55);
        c.round(ring, ring.h * 0.45, 0xFF29_7A5B);
        c.frame(a, 10.0, BRASS, 3.0);
    }
    pub fn player(&self, c: &mut Canvas, player: usize, note: &str, on: bool, out: bool) {
        let r = self.seat(player);
        c.round(r, 7.0, fade(SEAT, if out { 0.5 } else { 0.95 }));
        let edge = if on { ACCENT } else { 0x40FF_FFFF };
        c.frame(r, 7.0, edge, if on { 2.0 } else { 1.0 });
        let ink = fade(WHITE, if out { 0.55 } else { 1.0 });
        let t = text(11.0, ink).bold().centre().within(r.w - 8.0);
        c.text(&self.names[player], r.cx(), r.y + r.h * 0.32, t);
        let t = text(9.5, fade(PALE, if out { 0.6 } else { 1.0 }));
        c.text(note, r.cx(), r.y + r.h * 0.72, t.centre().within(r.w - 6.0));
    }
    pub fn note(&self, c: &mut Canvas, r: Rect, line: &str) {
        if !line.is_empty() {
            let t = text(11.0, WHITE).bold().centre().within(r.w);
            c.text(line, r.cx(), r.cy(), t);
        }
    }
    /// Which suit is trump, in the table's corner.
    pub fn trump(&self, c: &mut Canvas, suit: Option<u8>, none: &str) {
        let left = if self.players() == 3 {
            self.area.cx() - 27.0
        } else {
            self.area.x + 10.0
        };
        let (x, y) = (left, self.area.y + 16.0);
        c.text("Trump", x, y, text(10.0, 0xFFCF_E8DC));
        match suit {
            Some(suit) => {
                c.round(Rect::new(x + 34.0, y - 9.0, 19.0, 18.0), 4.0, 0xFFFB_FCFF);
                let ink = Style::Plain.ink(Card { rank: 1, suit });
                c.suit(suit, x + 43.5, y, 6.0, ink);
            }
            None => c.text(none, x + 34.0, y, text(10.0, WHITE).bold()),
        }
    }
    /// `n` choices in a row across the table's middle.
    pub fn row(&self, n: usize, wide: f32) -> Vec<Rect> {
        let (x, y) = self.middle();
        let step = ((self.area.w - 24.0) / n as f32).min(wide + 5.0);
        let left = x - step * n as f32 / 2.0;
        (0..n)
            .map(|i| Rect::new(left + i as f32 * step, y + 14.0, step - 5.0, 34.0))
            .collect()
    }
    /// `n` buttons along the foot.
    pub fn foot(&self, n: usize) -> Vec<Rect> {
        let a = self.area.inset(7.0);
        let step = (a.w + 5.0) / n as f32;
        (0..n)
            .map(|i| Rect::new(a.x + i as f32 * step, a.bottom() - 25.0, step - 5.0, 25.0))
            .collect()
    }
    /// How a round ended: a line for each player, and what Enter does.
    pub fn result(&self, c: &mut Canvas, title: &str, rows: &[(String, String)], then: &str) {
        let h = 62.0 + rows.len() as f32 * 19.0;
        let w = (self.area.w - 20.0).min(320.0);
        let r = Rect::new(self.area.cx() - w / 2.0, self.area.cy() - h / 2.0, w, h);
        c.round(r, 12.0, 0xF41C_0913);
        c.frame(r, 12.0, fade(ACCENT, 0.8), 1.5);
        let t = text(15.0, ACCENT).bold().centre().within(w - 16.0);
        c.text(title, r.cx(), r.y + 21.0, t);
        for (i, (name, says)) in rows.iter().enumerate() {
            let y = r.y + 46.0 + i as f32 * 19.0;
            let t = text(11.5, WHITE).bold().within(w * 0.38);
            c.text(name, r.x + 16.0, y, t);
            let mut t = text(11.0, PALE).within(w * 0.56);
            t.align = crate::canvas::Align::Right;
            c.text(says, r.right() - 16.0, y, t);
        }
        let t = text(11.0, WHITE).centre().within(w - 16.0);
        c.text(then, r.cx(), r.bottom() - 14.0, t);
    }
}

/// A row of buttons, the one the cursor is on lit; `None` for one that can't
/// be used now.
pub fn buttons(c: &mut Canvas, at: &[Rect], labels: &[(&str, bool)], here: Option<usize>) {
    for (i, (r, (label, can))) in at.iter().zip(labels).enumerate() {
        if *can {
            button(c, *r, label, ACCENT, here == Some(i));
        } else {
            c.round(*r, 6.0, 0x660A_0D16);
            c.shape(r.inset(0.5), 6.0, 0x40FF_FFFF, pen(1.0));
            let t = text((r.h * 0.42).min(13.0), 0x80FF_FFFF).centre();
            c.text(label, r.cx(), r.cy(), t.within(r.w - 4.0));
        }
    }
}
