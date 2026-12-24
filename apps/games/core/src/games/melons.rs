//! Bitter Melons: throw angry melons at buildings full of AI slop.

use super::melons_art::{self, View};
use super::melons_levels::{LEVELS, PER_WORLD, STAGE};
use super::melons_world::{Phase, World, SLING};
use crate::canvas::{Canvas, Rect};
use crate::game::{Bar, Extra, Game, Key};
use crate::store;

const KEEP: &str = "melons";
/// Every level opens on its building, for this long.
const INTRO: f32 = 1.6;
const LEVELS_MENU: u32 = 1;
const LOOK: u32 = 2;

pub struct Melons {
    pub world: World,
    pub level: usize,
    /// The metre at the left edge of the board.
    pub camera: f32,
    pub area: Rect,
    pub cursor: usize,
    pub seeds: [usize; 36],
    pub best: [i32; 36],
    picking: bool,
    look: bool,
    intro: f32,
    kept: bool,
}

impl Default for Melons {
    fn default() -> Self {
        let (seeds, best) = store::read(KEEP).map_or(([0; 36], [0; 36]), |t| read(&t));
        let next = seeds.iter().position(|s| *s == 0).unwrap_or(0);
        Self {
            world: World::new(&LEVELS[next]),
            level: next,
            camera: 0.0,
            area: Rect::default(),
            cursor: next,
            seeds,
            best,
            picking: true,
            look: false,
            intro: 0.0,
            kept: false,
        }
    }
}

/// One line a level: the seeds won and the best score.
fn read(text: &str) -> ([usize; 36], [i32; 36]) {
    let (mut seeds, mut best) = ([0; 36], [0; 36]);
    for (i, line) in text.lines().take(36).enumerate() {
        let mut parts = line.split(' ').map(|n| n.parse().unwrap_or(0));
        seeds[i] = parts.next().unwrap_or(0).clamp(0, 3) as usize;
        best[i] = parts.next().unwrap_or(0).max(0);
    }
    (seeds, best)
}

impl Melons {
    /// A level opens once the one before it is cleared.
    pub fn open(&self, level: usize) -> bool {
        level == 0 || self.seeds[level - 1] > 0
    }
    fn play(&mut self, level: usize) {
        if !self.open(level) {
            return;
        }
        self.level = level;
        self.cursor = level;
        self.world = World::new(&LEVELS[level]);
        self.camera = View::at_fort(self.area, &self.world);
        self.intro = INTRO;
        self.look = false;
        self.kept = false;
        self.picking = false;
    }
    fn go(&mut self) {
        if self.picking {
            return self.play(self.cursor);
        }
        match self.world.phase {
            // The first press ends the look at the building.
            Phase::Aiming if self.intro > 0.0 => self.intro = 0.0,
            Phase::Aiming => {
                self.look = false;
                self.world.launch();
            }
            Phase::Flying => {
                self.world.special();
            }
            Phase::Failed => self.play(self.level),
            Phase::Cleared if self.level + 1 < LEVELS.len() => self.play(self.level + 1),
            Phase::Cleared => self.picking = true,
        }
    }
    fn aim(&mut self, angle: f32, power: f32) {
        if self.world.phase == Phase::Aiming {
            self.intro = 0.0;
            self.world.aim(angle, power);
        }
    }
    fn choose(&mut self, dx: i32, dy: i32) {
        let to = self.cursor as i32 + dx + dy * 3;
        let to = to.clamp(0, LEVELS.len() as i32 - 1) as usize;
        if self.open(to) {
            self.cursor = to;
        }
    }
    fn watch(&mut self, dt: f32) {
        self.intro = (self.intro - dt).max(0.0);
        let wide = View::wide(self.area);
        let to = match self.world.phase {
            Phase::Flying => self
                .world
                .flying()
                .map_or(self.camera, |at| at.0 - wide * 0.35),
            Phase::Aiming if self.look || self.intro > 0.0 => View::at_fort(self.area, &self.world),
            Phase::Aiming => SLING.0 - wide * 0.25,
            _ => self.camera,
        };
        let to = to.clamp(0.0, (STAGE - wide).max(0.0));
        self.camera += (to - self.camera) * (4.0 * dt).min(1.0);
    }
    fn record(&mut self) {
        if self.kept || self.world.phase != Phase::Cleared {
            return;
        }
        self.kept = true;
        let i = self.level;
        self.seeds[i] = self.seeds[i].max(self.world.seeds());
        self.best[i] = self.best[i].max(self.world.score);
        let all = self.seeds.iter().zip(&self.best);
        let lines: Vec<_> = all.map(|(s, b)| format!("{s} {b}")).collect();
        store::write(KEEP, &lines.join("\n"));
    }
}

impl Game for Melons {
    fn bar(&self) -> Option<Bar> {
        let w = &self.world;
        let (status, note) = if self.picking {
            let from = self.cursor / PER_WORLD * PER_WORLD;
            let won: usize = self.seeds[from..from + PER_WORLD].iter().sum();
            (format!("{won} of 27 seeds"), String::new())
        } else {
            let note = match (w.phase, w.level.queue.get(w.thrown.wrapping_sub(1))) {
                (Phase::Aiming, _) => format!("{}° {}%", w.angle as i32, w.power as i32),
                (Phase::Flying, Some(melon)) if !w.used => melon.does().into(),
                _ => String::new(),
            };
            (w.score.to_string(), note)
        };
        Some(Bar { status, note })
    }
    fn place(&mut self, area: Rect) {
        self.area = area;
    }
    fn live(&self) -> bool {
        !self.picking
    }
    fn tick(&mut self, dt: f32) {
        self.world.step(dt.min(0.05));
        self.watch(dt.min(0.05));
        self.record();
    }
    fn restart(&mut self) {
        self.play(self.level);
    }
    fn extras(&self) -> Vec<Extra> {
        if self.picking {
            Vec::new()
        } else {
            vec![("All levels", LEVELS_MENU), ("Look ahead", LOOK)]
        }
    }
    fn act(&mut self, id: u32) {
        match id {
            LEVELS_MENU => self.picking = true,
            _ => self.look = !self.look,
        }
    }
    fn back(&mut self) -> bool {
        let playing = !self.picking;
        self.picking = true;
        self.cursor = self.level;
        playing
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if let Some((dx, dy)) = key.steer() {
            if self.picking {
                self.choose(dx, dy);
            } else {
                // Held down, it goes faster.
                let by = if again { 2.0 } else { 1.0 };
                self.aim(-dy as f32 * by, dx as f32 * by * 2.0);
            }
            return true;
        }
        match key {
            key if key.go() => {
                if !again {
                    self.go();
                }
            }
            Key::Char('V') | Key::Tab if !self.picking => {
                if !again {
                    self.look = !self.look;
                    self.intro = 0.0;
                }
            }
            Key::Char('R') if !self.picking => self.play(self.level),
            Key::Char(n @ '1'..='4') if self.picking => {
                let first = (n as usize - '1' as usize) * PER_WORLD;
                if self.open(first) {
                    self.cursor = first;
                }
            }
            _ => return false,
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if !self.picking {
            return self.go();
        }
        if let Some(i) = (0..4).find(|i| melons_art::tab(self.area, *i).has(x, y)) {
            if self.open(i * PER_WORLD) {
                self.cursor = i * PER_WORLD;
            }
        } else if let Some(i) = (0..PER_WORLD).find(|i| melons_art::cell(self.area, *i).has(x, y)) {
            self.play(self.cursor / PER_WORLD * PER_WORLD + i);
        }
    }
    fn drag(&mut self, _x: f32, _y: f32, dx: f32, dy: f32) {
        if !self.picking {
            self.aim(-dy * 0.3, dx * 0.5);
        }
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.world.tremble)
    }
    fn draw(&self, c: &mut Canvas) {
        if self.picking {
            melons_art::levels(c, self);
        } else {
            melons_art::draw(c, self);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_cleared_level_opens_the_next() {
        let mut g = Melons::default();
        g.place(Rect::new(0.0, 0.0, 352.0, 270.0));
        assert!(!g.open(1));
        g.key(Key::Right, false);
        assert_eq!(g.cursor, 0);
        g.key(Key::Enter, false);
        g.key(Key::Enter, false);
        (g.world.angle, g.world.power) = CLEARS;
        g.key(Key::Enter, false);
        for _ in 0..60 * 15 {
            g.tick(1.0 / 60.0);
        }
        assert!(g.world.phase == Phase::Cleared && g.open(1));
        g.key(Key::Enter, false);
        assert_eq!(g.level, 1);
        assert!(g.back() && !g.back());
    }
    const CLEARS: (f32, f32) = (4.0, 82.0);

    #[test]
    fn what_was_won_reads_back() {
        let (seeds, best) = read("3 1500\n1 80\nx");
        assert_eq!((seeds[0], best[0], seeds[1], best[1]), (3, 1500, 1, 80));
        assert_eq!((seeds[2], best[35]), (0, 0));
    }
}
