//! One game being played: its bar, its tabs, and touches made into taps,
//! drags and swipes.

use crate::canvas::{fade, text, Canvas, Rect};
use crate::catalog::{self, Spec};
use crate::game::{Bar, Game, Key};

const BAR: f32 = 24.0;
const EDGE: f32 = 4.0;
/// How far a finger goes before it is a drag.
const SLOP: f32 = 7.0;

/// What the app is told to do.
pub const PAUSE: u32 = 1;
pub const MENU: u32 = 2;

pub struct Session {
    spec: &'static Spec,
    pub game: Box<dyn Game>,
    w: f32,
    h: f32,
    asks: u32,
    finger: Option<Finger>,
}

struct Finger {
    start: (f32, f32),
    last: (f32, f32),
    dragging: bool,
    on_bar: bool,
}

struct Tab {
    label: &'static str,
    box_: Rect,
}

impl Session {
    pub fn new(id: &str, option: usize) -> Option<Self> {
        let spec = catalog::find(id)?;
        let mut game = (spec.make)();
        game.option(option);
        let mut s = Self {
            spec,
            game,
            w: 360.0,
            h: 302.0,
            asks: 0,
            finger: None,
        };
        s.resize(360.0, 302.0);
        Some(s)
    }

    pub fn resize(&mut self, w: f32, h: f32) {
        self.w = w;
        self.h = h;
        let area = if self.game.bar().is_some() {
            Rect::new(EDGE, BAR + EDGE, w - EDGE * 2.0, h - BAR - EDGE * 2.0)
        } else {
            Rect::new(0.0, 0.0, w, h)
        };
        self.game.place(area);
    }

    /// Since the last time this was asked.
    pub fn asks(&mut self) -> u32 {
        std::mem::take(&mut self.asks)
    }

    fn tabs(&self) -> Vec<Tab> {
        let labels: &[(&str, f32)] = if self.game.letters() {
            &[("Menu", 36.0)]
        } else {
            &[("Pause P", 46.0), ("New N", 40.0), ("Menu", 36.0)]
        };
        let mut x = self.w - 6.0;
        let mut out: Vec<Tab> = labels
            .iter()
            .rev()
            .map(|(label, w)| {
                x -= w;
                let box_ = Rect::new(x, 3.5, *w, BAR - 7.0);
                x -= 6.0;
                Tab { label, box_ }
            })
            .collect();
        out.reverse();
        out
    }

    pub fn draw(&self) -> Vec<u8> {
        let mut c = Canvas::new(self.w, self.h);
        c.rect(c.area(), self.spec.field);
        self.game.draw(&mut c);
        if let Some(bar) = self.game.bar() {
            self.draw_bar(&mut c, &bar);
        }
        c.out
    }

    fn draw_bar(&self, c: &mut Canvas, bar: &Bar) {
        let y = BAR / 2.0;
        let tabs = self.tabs();
        c.rect(Rect::new(0.0, 0.0, self.w, BAR), self.spec.bar);
        let end = tabs.first().map_or(self.w, |t| t.box_.x) - 6.0;
        let name = self.spec.short.to_uppercase();
        c.run(
            &[
                (&name, text(11.0, self.spec.accent).bold().spaced(1.0)),
                (&bar.status, text(11.0, catalog::INK).bold()),
                (&bar.note, text(10.0, self.spec.muted)),
            ],
            7.0,
            y,
            end - 7.0,
            7.0,
        );
        for tab in tabs {
            c.frame(tab.box_, 5.0, fade(self.spec.accent, 0.6), 1.0);
            c.text(
                tab.label,
                tab.box_.cx(),
                tab.box_.cy(),
                text(9.5, catalog::INK).centre(),
            );
        }
    }

    pub fn key(&mut self, key: Key, down: bool, again: bool) -> bool {
        if !down {
            self.game.key_up(key);
            return true;
        }
        if !self.game.letters() && !again {
            match key {
                Key::Char('P') if !self.spec.own_p => {
                    self.asks |= PAUSE;
                    return true;
                }
                Key::Char('N') => {
                    self.game.restart();
                    return true;
                }
                _ => {}
            }
        }
        self.game.key(key, again)
    }

    /// `phase`: 0 down, 1 moved, 2 up, 3 taken away.
    pub fn touch(&mut self, phase: u32, x: f32, y: f32) {
        match phase {
            0 => {
                let on_bar = y < BAR && self.game.bar().is_some();
                self.finger = Some(Finger {
                    start: (x, y),
                    last: (x, y),
                    dragging: false,
                    on_bar,
                });
                if !on_bar {
                    self.game.press(x, y);
                }
            }
            1 => {
                let Some(f) = &mut self.finger else { return };
                if f.on_bar {
                    return;
                }
                if !f.dragging && (x - f.start.0).hypot(y - f.start.1) > SLOP {
                    f.dragging = true;
                }
                if f.dragging {
                    let (dx, dy) = (x - f.last.0, y - f.last.1);
                    f.last = (x, y);
                    self.game.drag(x, y, dx, dy);
                }
            }
            2 => {
                let Some(f) = self.finger.take() else { return };
                if f.on_bar {
                    self.tap_bar(x, y);
                } else if f.dragging {
                    self.game.swipe(x - f.start.0, y - f.start.1);
                } else {
                    self.game.tap(x, y);
                }
            }
            _ => {
                if self.finger.take().is_some_and(|f| f.dragging) {
                    self.game.swipe(0.0, 0.0);
                }
            }
        }
    }

    fn tap_bar(&mut self, x: f32, y: f32) {
        // The bar is thin, so its whole height answers.
        let hit = self
            .tabs()
            .into_iter()
            .find(|t| x >= t.box_.x - 3.0 && x < t.box_.right() + 3.0 && y < BAR + 8.0);
        match hit.map(|t| t.label) {
            Some("Menu") => self.asks |= MENU,
            Some("New N") => self.game.restart(),
            Some(_) => self.asks |= PAUSE,
            None => {}
        }
    }
}
