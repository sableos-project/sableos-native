//! What the tilt games share: how the phone leans, by its sensor or by keys,
//! and a stage measured in cells to draw on.

use crate::canvas::{round_pen, text, Canvas, Color, Rect, WHITE};
use crate::game::Key;

/// This much of the earth's pull along the screen is a full lean, about 20°.
const FULL: f32 = 0.35;
/// Leans smaller than this share of a full one are a hand's tremble.
const STILL: f32 = 0.06;
/// How long one stroke of the trackpad steers, in seconds.
const STROKE: f32 = 0.22;

/// Which way the phone leans, each way from -1 to 1. Arrows and W A S D lean
/// it fully for as long as they are held.
#[derive(Default)]
pub struct Lean {
    phone: (f32, f32),
    smooth: (f32, f32),
    held: Vec<Key>,
    stroke: (i32, i32),
    left: f32,
}

impl Lean {
    /// Leans at once, without the glide.
    #[cfg(test)]
    pub fn set(&mut self, x: f32, y: f32) {
        self.phone = (x, y);
        self.smooth = self.phone;
    }
    pub fn feel(&mut self, x: f32, y: f32) {
        self.phone = (x / FULL, y / FULL);
    }
    /// Whether the key was one that steers.
    pub fn key(&mut self, key: Key) -> bool {
        let Some(way) = key.steer() else {
            return false;
        };
        self.stroke = way;
        self.left = STROKE;
        if !self.held.contains(&key) {
            self.held.push(key);
        }
        true
    }
    pub fn key_up(&mut self, key: Key) {
        self.held.retain(|k| *k != key);
    }
    /// Nothing is held any more, as after a pause.
    pub fn drop_keys(&mut self) {
        self.held.clear();
        self.left = 0.0;
    }
    pub fn tick(&mut self, dt: f32) {
        // The sensor tells ten times a second; between, the lean glides.
        let near = (dt * 14.0).min(1.0);
        self.smooth.0 += (self.phone.0 - self.smooth.0) * near;
        self.smooth.1 += (self.phone.1 - self.smooth.1) * near;
        self.left = (self.left - dt).max(0.0);
    }
    pub fn now(&self) -> (f32, f32) {
        let (mut x, mut y) = (0, 0);
        for (dx, dy) in self.held.iter().filter_map(|k| k.steer()) {
            x += dx;
            y += dy;
        }
        if self.left > 0.0 && (x, y) == (0, 0) {
            (x, y) = self.stroke;
        }
        let one = |keys: i32, phone: f32| {
            if keys != 0 {
                keys.clamp(-1, 1) as f32
            } else if phone.abs() < STILL {
                0.0
            } else {
                phone.clamp(-1.0, 1.0)
            }
        };
        (one(x, self.smooth.0), one(y, self.smooth.1))
    }
}

/// Where a tilt game draws: `w` by `h` cells, the shorter side always twelve.
#[derive(Clone, Copy, Default)]
pub struct Stage {
    pub area: Rect,
    pub cell: f32,
    pub w: f32,
    pub h: f32,
}

impl Stage {
    pub fn new(area: Rect) -> Self {
        let cell = (area.w.min(area.h) / 12.0).max(0.1);
        Self {
            area,
            cell,
            w: area.w / cell,
            h: area.h / cell,
        }
    }
    pub fn on(self, c: &mut Canvas, draw: impl FnOnce(&mut Brush)) {
        c.keep(|c| {
            c.clip(self.area);
            draw(&mut Brush { c, on: self });
        });
    }
}

/// Draws on a stage, in cells from its top left.
pub struct Brush<'a> {
    pub c: &'a mut Canvas,
    on: Stage,
}

impl Brush<'_> {
    pub fn at(&self, x: f32, y: f32) -> (f32, f32) {
        let s = self.on.cell;
        (self.on.area.x + x * s, self.on.area.y + y * s)
    }
    pub fn place(&self, r: Rect) -> Rect {
        let (x, y) = self.at(r.x, r.y);
        let s = self.on.cell;
        Rect::new(x, y, r.w * s, r.h * s)
    }
    pub fn rect(&mut self, x: f32, y: f32, w: f32, h: f32, color: Color) {
        let r = self.place(Rect::new(x, y, w, h));
        self.c.rect(r, color);
    }
    pub fn circle(&mut self, x: f32, y: f32, r: f32, color: Color) {
        let (x, y) = self.at(x, y);
        self.c.circle(x, y, r * self.on.cell, color);
    }
    pub fn line(&mut self, a: (f32, f32), b: (f32, f32), wide: f32, color: Color) {
        let (a, b) = (self.at(a.0, a.1), self.at(b.0, b.1));
        let pen = round_pen(wide * self.on.cell);
        self.c.line(a.0, a.1, b.0, b.1, color, pen);
    }
    /// A part of a circle, in radians clockwise from the right.
    pub fn arc(&mut self, x: f32, y: f32, r: f32, part: (f32, f32), wide: f32, color: Color) {
        let on = self.place(Rect::new(x - r, y - r, r * 2.0, r * 2.0));
        let (from, sweep) = (part.0.to_degrees(), part.1.to_degrees());
        let pen = round_pen(wide * self.on.cell);
        self.c.arc(on, from, sweep, false, color, pen);
    }
    pub fn poly(&mut self, points: &[(f32, f32)], color: Color) {
        let points: Vec<(f32, f32)> = points.iter().map(|(x, y)| self.at(*x, *y)).collect();
        self.c.poly(&points, color);
    }
    pub fn image(&mut self, name: &str, r: Rect) {
        let r = self.place(r);
        self.c.image(name, Rect::default(), r, 1.0);
    }
    /// A picture turned clockwise about its middle.
    pub fn turned(&mut self, name: &str, r: Rect, degrees: f32) {
        let r = self.place(r);
        self.c.keep(|c| {
            c.turn(degrees, r.cx(), r.cy());
            c.image(name, Rect::default(), r, 1.0);
        });
    }
    pub fn text(&mut self, words: &str, x: f32, y: f32, size: f32, color: Color) {
        let (x, y) = self.at(x, y);
        let t = text(size * self.on.cell, color).bold().centre();
        self.c.text(words, x, y, t);
    }
    /// A short word on a dark band across the stage.
    pub fn banner(&mut self, words: &str, y: f32) {
        self.rect(0.0, y - 0.85, self.on.w, 1.7, 0x6600_0000);
        self.text(words, self.on.w / 2.0, y, 1.0, WHITE);
    }
    /// A small dial: how far the phone leans, for a hand to learn it by.
    pub fn lean(&mut self, lean: (f32, f32)) {
        let (x, y) = self.at(self.on.w - 1.0, self.on.h - 1.0);
        let r = self.on.cell * 0.62;
        self.c.circle(x, y, r, 0x5500_0000);
        self.c.ring(x, y, r, 0x88FF_FFFF, 1.0);
        let (dx, dy) = (lean.0 * r * 0.6, lean.1 * r * 0.6);
        self.c.circle(x + dx, y + dy, r * 0.32, WHITE);
    }
}

/// The six cars of Tilt Racer and Tilt Circuit.
pub const CARS: [&str; 6] = [
    "f1_red.png",
    "f1_blue.png",
    "f1_yellow.png",
    "f1_green.png",
    "f1_purple.png",
    "f1_violet.png",
];

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_lean_as_long_as_they_are_held() {
        let mut lean = Lean::default();
        assert!(lean.key(Key::Char('A')) && !lean.key(Key::Char('B')));
        lean.tick(1.0);
        assert_eq!(lean.now(), (-1.0, 0.0));
        lean.key_up(Key::Char('A'));
        assert_eq!(lean.now(), (0.0, 0.0));
        // A stroke of the trackpad comes and goes at once, and still steers.
        lean.key(Key::Right);
        lean.key_up(Key::Right);
        assert_eq!(lean.now(), (1.0, 0.0));
        lean.tick(0.3);
        assert_eq!(lean.now(), (0.0, 0.0));
    }

    #[test]
    fn the_phone_leans_by_degrees() {
        let mut lean = Lean::default();
        lean.feel(0.175, -2.0);
        for _ in 0..60 {
            lean.tick(0.016);
        }
        let (x, y) = lean.now();
        assert!((x - 0.5).abs() < 0.01 && y == -1.0);
        lean.feel(0.01, 0.0);
        for _ in 0..60 {
            lean.tick(0.016);
        }
        assert_eq!(lean.now(), (0.0, 0.0));
    }
}
