//! The games themselves, a file each.

pub mod blocks;
pub mod bluff;
pub mod boards;
pub mod bricks;
pub mod bricks_levels;
pub mod cards;
pub mod circuit;
pub mod donkey;
pub mod grid_art;
pub mod grid_data;
pub mod gridrunner;
pub mod gulam;
pub mod ladders;
pub mod ludo;
pub mod maze;
pub mod melds;
pub mod melons;
pub mod melons_art;
pub mod melons_levels;
pub mod melons_world;
pub mod mines;
pub mod racer;
pub mod ramp;
pub mod rummy;
pub mod scaffold;
pub mod scaffold_art;
pub mod scaffold_levels;
pub mod skyroll;
pub mod snake;
pub mod solitaire;
pub mod sudoku;
pub mod teenpatti;
pub mod tilt;
pub mod tricks;
pub mod words;

use crate::canvas::{fade, text, Canvas, Rect, WHITE};

/// A square board of `cells` a side, and which cell is where.
#[derive(Clone, Copy, Default)]
pub struct Grid {
    pub at: Rect,
    pub cells: usize,
}

impl Grid {
    pub fn new(at: Rect, cells: usize) -> Self {
        Self { at, cells }
    }
    pub fn cell(&self) -> f32 {
        self.at.w / self.cells as f32
    }
    pub fn rect(&self, col: usize, row: usize) -> Rect {
        let s = self.cell();
        Rect::new(self.at.x + col as f32 * s, self.at.y + row as f32 * s, s, s)
    }
    /// The (column, row) under a point.
    pub fn hit(&self, x: f32, y: f32) -> Option<(usize, usize)> {
        if !self.at.has(x, y) {
            return None;
        }
        let s = self.cell();
        let last = self.cells - 1;
        Some((
            (((x - self.at.x) / s) as usize).min(last),
            (((y - self.at.y) / s) as usize).min(last),
        ))
    }
}

/// `at` moved by `by`, kept inside `0..size`.
pub fn along(at: usize, by: i32, size: usize) -> usize {
    (at as i32 + by).clamp(0, size as i32 - 1) as usize
}

/// A game's last words over its board: what happened, and what to press.
pub fn verdict(c: &mut Canvas, on: Rect, title: &str, note: &str, accent: u32) {
    let box_ = Rect::new(on.cx() - 125.0, on.cy() - 32.0, 250.0, 64.0);
    c.round(box_, 12.0, 0xF00A_0D16);
    c.frame(box_, 12.0, fade(accent, 0.8), 1.5);
    c.text(
        title,
        box_.cx(),
        box_.y + 24.0,
        text(18.0, accent).bold().centre().within(236.0),
    );
    c.text(
        note,
        box_.cx(),
        box_.y + 46.0,
        text(12.0, WHITE).centre().within(236.0),
    );
}

/// A button drawn on a board.
pub fn button(c: &mut Canvas, r: Rect, label: &str, accent: u32, on: bool) {
    c.round(r, 6.0, if on { accent } else { 0xFF14_1A2E });
    c.frame(r, 6.0, fade(accent, 0.7), 1.0);
    let ink = if on { 0xFF0A_0D16 } else { WHITE };
    c.text(
        label,
        r.cx(),
        r.cy(),
        text((r.h * 0.42).min(13.0), ink)
            .bold()
            .centre()
            .within(r.w - 4.0),
    );
}
