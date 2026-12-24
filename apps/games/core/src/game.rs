//! What every game is to the app: something that takes keys and touches, moves
//! with the clock and draws itself.

use crate::canvas::{Canvas, Rect};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Key {
    Up,
    Down,
    Left,
    Right,
    /// Enter, or a press of the trackpad.
    Enter,
    Space,
    Delete,
    Tab,
    /// A letter, in capitals, or a digit.
    Char(char),
}

impl Key {
    /// Qt's key code, which is the letter itself for letters and digits.
    pub fn from_qt(code: u32) -> Option<Self> {
        Some(match code {
            0x0100_0013 => Key::Up,
            0x0100_0015 => Key::Down,
            0x0100_0012 => Key::Left,
            0x0100_0014 => Key::Right,
            0x0100_0004 | 0x0100_0005 | 0x0101_0000 => Key::Enter,
            0x20 => Key::Space,
            0x0100_0003 | 0x0100_0007 => Key::Delete,
            0x0100_0001 => Key::Tab,
            0x30..=0x39 | 0x41..=0x5A => Key::Char(char::from_u32(code)?),
            _ => return None,
        })
    }
    /// The way an arrow points.
    pub fn arrow(self) -> Option<(i32, i32)> {
        match self {
            Key::Up => Some((0, -1)),
            Key::Down => Some((0, 1)),
            Key::Left => Some((-1, 0)),
            Key::Right => Some((1, 0)),
            _ => None,
        }
    }
    /// The same, with W A S D as arrows too.
    pub fn steer(self) -> Option<(i32, i32)> {
        match self {
            Key::Char('W') => Some((0, -1)),
            Key::Char('S') => Some((0, 1)),
            Key::Char('A') => Some((-1, 0)),
            Key::Char('D') => Some((1, 0)),
            _ => self.arrow(),
        }
    }
    pub fn go(self) -> bool {
        matches!(self, Key::Enter | Key::Space)
    }
}

/// What the bar over the board says.
#[derive(Default, Clone)]
pub struct Bar {
    pub status: String,
    pub note: String,
}

/// Something the pause menu offers besides its own: a label and what `act` gets.
pub type Extra = (&'static str, u32);

pub trait Game {
    /// None for a game that fills the screen and says its own.
    fn bar(&self) -> Option<Bar>;
    /// Where the board goes, before anything else and when the screen changes.
    fn place(&mut self, area: Rect);
    fn draw(&self, c: &mut Canvas);
    /// A key went down; `again` when it is held. False leaves it to the app.
    fn key(&mut self, key: Key, again: bool) -> bool;
    fn key_up(&mut self, _key: Key) {}
    fn tap(&mut self, _x: f32, _y: f32) {}
    fn press(&mut self, _x: f32, _y: f32) {}
    /// A finger moving: where it is, and how far it went since the last.
    fn drag(&mut self, _x: f32, _y: f32, _dx: f32, _dy: f32) {}
    /// The finger lifted after a drag that went this far in all.
    fn swipe(&mut self, _dx: f32, _dy: f32) {}
    /// Whether time passing changes anything now.
    fn live(&self) -> bool {
        false
    }
    fn tick(&mut self, _dt: f32) {}
    fn restart(&mut self);
    /// Whether P and New are offered: Words types its letters.
    fn letters(&self) -> bool {
        false
    }
    fn extras(&self) -> Vec<Extra> {
        Vec::new()
    }
    fn act(&mut self, _id: u32) {}
    /// What the title menu's choice is now.
    fn option(&mut self, _value: usize) {}
    /// How the phone is held: the way down, in g, across and along the screen.
    fn tilt(&mut self, _x: f32, _y: f32) {}
    /// Back inside a game's own screens; false when there is nowhere to go.
    fn back(&mut self) -> bool {
        false
    }
    /// The app is being left: keep what should be there next time.
    fn keep(&mut self) {}
    /// A tremble to feel since the last asked, 0 to 1.
    fn buzz(&mut self) -> f32 {
        0.0
    }
}
