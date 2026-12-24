//! What Ludo and Snakes and Ladders share: tokens, dice, seats and pace.

use super::button;
use crate::canvas::{fade, mix, text, Canvas, Color, Paint, Rect, BLACK, WHITE};
use crate::rng::Rng;

/// Ruby, emerald, amber and sapphire. You are always the first.
pub const COLORS: [Color; 4] = [0xFFD9_3A3A, 0xFF2E_9A55, 0xFFE8_A923, 0xFF2A_6FD6];

/// Seconds: before another player rolls, and picks a token.
pub const THINK: f32 = 1.1;
pub const PICK: f32 = 0.6;
/// One square of a walk, and a ladder, snake or trip back to the yard.
pub const STEP: f32 = 0.17;
pub const JUMP: f32 = 0.65;
const TUMBLE: f32 = 0.5;
const FACE: f32 = 0.07;

const NAMES: [&str; 26] = [
    "Meera", "Arjun", "Dev", "Priya", "Rohan", "Anaya", "Kabir", "Isha", "Maria", "Carlos",
    "Sofia", "Mateo", "Lucia", "Diego", "Liam", "Emma", "Noah", "Olivia", "Jack", "Chloe", "Chen",
    "Mei", "Haru", "Yuki", "Amir", "Leila",
];

/// "You", then `others` names, none twice.
pub fn names(rng: &mut Rng, others: usize) -> Vec<String> {
    let mut pool = NAMES;
    rng.shuffle(&mut pool);
    std::iter::once("You")
        .chain(pool.into_iter().take(others))
        .map(String::from)
        .collect()
}

pub fn lighter(color: Color, by: f32) -> Color {
    mix(color, WHITE, by)
}
pub fn darker(color: Color, by: f32) -> Color {
    mix(color, BLACK, by)
}

/// A die that tumbles before it shows its number.
#[derive(Default)]
pub struct Die {
    pub shown: Option<u32>,
    pub by: usize,
    roll: u32,
    t: f32,
    rolling: bool,
}

impl Die {
    pub fn throw(&mut self, by: usize, roll: u32) {
        (self.by, self.roll, self.t, self.rolling) = (by, roll, 0.0, true);
        self.shown = Some(roll);
    }
    /// The number, once it lies still.
    pub fn tick(&mut self, dt: f32, rng: &mut Rng) -> Option<u32> {
        if !self.rolling {
            return None;
        }
        let was = (self.t / FACE) as u32;
        self.t += dt;
        if self.t >= TUMBLE {
            self.rolling = false;
            self.shown = Some(self.roll);
            return self.shown;
        }
        if (self.t / FACE) as u32 != was {
            self.shown = Some(1 + rng.below(6) as u32);
        }
        None
    }
}

/// The board's square, the seats beside or below it, and the button's place.
#[derive(Clone, Copy, Default)]
pub struct Room {
    pub board: Rect,
    pub side: Rect,
    pub button: Rect,
}

impl Room {
    pub fn new(area: Rect) -> Self {
        if area.w > area.h {
            let board = Rect::new(area.x, area.y, area.h, area.h);
            let x = board.right() + 5.0;
            let side = Rect::new(x, area.y, area.right() - x, area.h);
            let button = Rect::new(side.x, side.bottom() - 34.0, side.w.min(150.0), 34.0);
            Self {
                board,
                side,
                button,
            }
        } else {
            let s = area.w.min(area.h - 110.0).max(40.0);
            let board = Rect::new(area.cx() - s / 2.0, area.y, s, s);
            let side = Rect::new(area.x, board.bottom() + 6.0, area.w, 104.0);
            let button = Rect::new(side.right() - 90.0, side.y + 52.0, 90.0, 34.0);
            Self {
                board,
                side,
                button,
            }
        }
    }

    /// Where seat `i` of `n` goes.
    pub fn seat(&self, i: usize, n: usize) -> Rect {
        if self.side.h > self.side.w {
            Rect::new(
                self.side.x,
                self.side.y + i as f32 * 36.0,
                self.side.w,
                33.0,
            )
        } else {
            let w = (self.side.w - 96.0) / 2.0;
            let _ = n;
            Rect::new(
                self.side.x + (i % 2) as f32 * w,
                self.side.y + (i / 2) as f32 * 36.0,
                w - 4.0,
                33.0,
            )
        }
    }
}

/// A shaded disc with a white rim; yours carries a star.
pub fn token(c: &mut Canvas, x: f32, y: f32, r: f32, color: Color, you: bool, alpha: f32) {
    c.circle(x + r * 0.12, y + r * 0.18, r, fade(BLACK, 0.25 * alpha));
    let shades = [lighter(color, 0.45), color, darker(color, 0.25)].map(|c| fade(c, alpha));
    c.circle(
        x,
        y,
        r,
        Paint::glow(x - r * 0.35, y - r * 0.35, r * 1.6, &shades),
    );
    c.ring(x, y, r, fade(WHITE, alpha), r * 0.16);
    if you {
        c.star(x, y, r * 0.62, fade(WHITE, alpha), true);
    }
}

pub fn die(c: &mut Canvas, r: Rect, value: u32, color: Color) {
    let s = r.w;
    let shadow = Rect::new(r.x + s * 0.05, r.y + s * 0.07, s, s);
    c.round(shadow, s * 0.2, fade(BLACK, 0.25));
    c.round(r, s * 0.2, WHITE);
    c.frame(r, s * 0.2, color, s * 0.08);
    let (l, m, h) = (0.27, 0.5, 0.73);
    let mut dots: Vec<(f32, f32)> = Vec::new();
    if value % 2 == 1 {
        dots.push((m, m));
    }
    if value >= 2 {
        dots.extend([(l, l), (h, h)]);
    }
    if value >= 4 {
        dots.extend([(h, l), (l, h)]);
    }
    if value == 6 {
        dots.extend([(l, m), (h, m)]);
    }
    for (x, y) in dots {
        c.circle(r.x + s * x, r.y + s * y, s * 0.09, color);
    }
}

/// A player's name and how they stand, bright on their turn.
pub fn seat(c: &mut Canvas, r: Rect, player: usize, name: &str, note: &str, on: bool) {
    let color = COLORS[player];
    c.round(r, 7.0, fade(color, if on { 0.34 } else { 0.12 }));
    c.frame(
        r,
        7.0,
        if on { lighter(color, 0.2) } else { 0x2EFF_FFFF },
        if on { 1.8 } else { 1.0 },
    );
    token(c, r.x + 13.0, r.cy(), 7.5, color, player == 0, 1.0);
    let room = r.w - 28.0;
    let ink = if on { WHITE } else { 0xFFC3_CBE0 };
    c.text(
        name,
        r.x + 25.0,
        r.y + 11.0,
        text(11.0, ink).bold().within(room),
    );
    c.text(note, r.x + 25.0, r.y + 23.5, text(9.5, ink).within(room));
}

/// What happened last, in its player's colour.
pub fn said(c: &mut Canvas, r: Rect, line: &str, player: usize) {
    if line.is_empty() {
        return;
    }
    let ink = lighter(COLORS[player], 0.5);
    c.paragraph(line, r, text(10.5, ink).bold().centre());
}

pub fn act(c: &mut Canvas, room: &Room, label: &str, on: bool, accent: Color) {
    button(c, room.button, label, accent, on);
    c.text(
        "Space",
        room.button.cx(),
        room.button.y - 7.0,
        text(8.5, 0xFFC3_CBE0).centre(),
    );
}

/// "1st", "2nd", "3rd", "4th".
pub fn place(n: usize) -> &'static str {
    ["1st", "2nd", "3rd", "4th"][n.min(3)]
}
