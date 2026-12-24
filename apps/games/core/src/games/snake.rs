//! Snake on a 16 by 16 field: eat, grow, and keep off the walls and yourself.

use super::{verdict, Grid};
use crate::canvas::{Canvas, Rect, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;
use crate::store;

const SIZE: i32 = 16;
/// Slow, normal and fast: each step takes this many times as long.
const PACE: [f32; 3] = [1.4, 1.0, 0.7];

type Cell = (i32, i32);

pub struct Snake {
    body: Vec<Cell>,
    heading: Cell,
    /// Turns still to make, a step each, so two quick keys both count.
    turns: Vec<Cell>,
    food: Cell,
    alive: bool,
    started: bool,
    clock: f32,
    pace: usize,
    best: i64,
    rng: Rng,
    grid: Grid,
    felt: f32,
}

impl Snake {
    pub fn new(rng: Rng) -> Self {
        let mut s = Self {
            body: Vec::new(),
            heading: (1, 0),
            turns: Vec::new(),
            food: (0, 0),
            alive: true,
            started: false,
            clock: 0.0,
            pace: 1,
            best: store::number("snake.best"),
            rng,
            grid: Grid::default(),
            felt: 0.0,
        };
        s.restart();
        s
    }
    fn score(&self) -> i64 {
        self.body.len() as i64 - 3
    }
    fn turn(&mut self, to: Cell) {
        self.started = true;
        let from = self.turns.last().copied().unwrap_or(self.heading);
        if to != from && to != (-from.0, -from.1) && self.turns.len() < 3 {
            self.turns.push(to);
        }
    }
    /// 160 ms at the start, 8 less for each apple, never under 70.
    fn wait(&self) -> f32 {
        (0.160 - self.score() as f32 * 0.008).max(0.070) * PACE[self.pace]
    }
    fn feed(&mut self) {
        let free: Vec<Cell> = (0..SIZE * SIZE)
            .map(|i| (i % SIZE, i / SIZE))
            .filter(|at| !self.body.contains(at))
            .collect();
        if !free.is_empty() {
            self.food = *self.rng.pick(&free);
        }
    }
    fn step(&mut self) {
        if !self.turns.is_empty() {
            self.heading = self.turns.remove(0);
        }
        let next = (
            self.body[0].0 + self.heading.0,
            self.body[0].1 + self.heading.1,
        );
        let eats = next == self.food;
        // The tail moves out of the way unless the snake grows.
        let rest = self.body.len() - usize::from(!eats);
        let wall = next.0 < 0 || next.1 < 0 || next.0 >= SIZE || next.1 >= SIZE;
        if wall || self.body[..rest].contains(&next) {
            self.alive = false;
            self.felt = 0.8;
            self.best = store::best("snake.best", self.score());
            return;
        }
        self.body.truncate(rest);
        self.body.insert(0, next);
        if eats {
            self.felt = 0.3;
            self.feed();
        }
    }
}

impl Game for Snake {
    fn bar(&self) -> Option<Bar> {
        Some(Bar {
            status: self.score().to_string(),
            note: format!("best {}", self.best.max(self.score())),
        })
    }
    fn place(&mut self, area: Rect) {
        self.grid = Grid::new(area.square(), SIZE as usize);
    }
    fn key(&mut self, key: Key, _again: bool) -> bool {
        if let Some(to) = key.steer() {
            self.turn(to);
        } else if key.go() {
            if self.alive {
                self.started = true;
            } else {
                self.restart();
            }
        } else {
            return false;
        }
        true
    }
    fn tap(&mut self, x: f32, y: f32) {
        if !self.alive {
            return self.restart();
        }
        // Towards the finger, whichever way is further.
        let head = self
            .grid
            .rect(self.body[0].0 as usize, self.body[0].1 as usize);
        self.swipe(x - head.cx(), y - head.cy());
    }
    fn swipe(&mut self, dx: f32, dy: f32) {
        if dx.abs().max(dy.abs()) > 8.0 {
            self.turn(if dx.abs() > dy.abs() {
                (dx.signum() as i32, 0)
            } else {
                (0, dy.signum() as i32)
            });
        }
    }
    fn live(&self) -> bool {
        self.alive && self.started
    }
    fn tick(&mut self, dt: f32) {
        self.clock += dt;
        while self.alive && self.clock >= self.wait() {
            self.clock -= self.wait();
            self.step();
        }
    }
    fn restart(&mut self) {
        let mid = SIZE / 2;
        self.body = vec![(mid, mid), (mid - 1, mid), (mid - 2, mid)];
        self.heading = (1, 0);
        self.turns.clear();
        self.alive = true;
        self.started = false;
        self.clock = 0.0;
        self.feed();
    }
    fn option(&mut self, value: usize) {
        self.pace = value.min(PACE.len() - 1);
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.felt)
    }

    fn draw(&self, c: &mut Canvas) {
        let s = self.grid.cell();
        c.rect(self.grid.at, 0xFF10_301F);
        // Two greens, so the cells can be counted.
        for y in 0..SIZE as usize {
            for x in (1 - y % 2..SIZE as usize).step_by(2) {
                c.rect(self.grid.rect(x, y), 0xFF14_3B27);
            }
        }
        let at = |cell: Cell| self.grid.rect(cell.0 as usize, cell.1 as usize);
        let food = at(self.food);
        c.circle(food.cx(), food.cy() + s * 0.04, s * 0.38, 0xFFFF_5A4E);
        c.oval(
            Rect::new(food.cx(), food.y + s * 0.02, s * 0.3, s * 0.18),
            0xFF8B_E04E,
            crate::canvas::FILL,
        );
        for part in self.body.iter().skip(1) {
            let r = at(*part);
            c.round(r.inset(0.5), s / 4.0, 0xFF2E_9E4C);
            c.rect(
                Rect::new(r.x + s * 0.3, r.y + s * 0.42, s * 0.4, s * 0.16),
                0xFF3F_BF5F,
            );
        }
        let head = at(self.body[0]);
        c.round(head.inset(0.5), s / 4.0, 0xFF8B_E04E);
        let to = self.turns.first().copied().unwrap_or(self.heading);
        let (dx, dy) = (to.0 as f32, to.1 as f32);
        let (x, y) = (head.cx() + dx * s * 0.15, head.cy() + dy * s * 0.15);
        for side in [-1.0, 1.0] {
            let (ex, ey) = (x - dy * s * 0.2 * side, y + dx * s * 0.2 * side);
            c.circle(ex, ey, s * 0.12, WHITE);
            c.circle(
                ex + dx * s * 0.04,
                ey + dy * s * 0.04,
                s * 0.06,
                0xFF0D_2418,
            );
        }
        if !self.alive {
            let title = format!("{} apples", self.score());
            verdict(c, self.grid.at, &title, "Space plays again", 0xFF8B_E04E);
        } else if !self.started {
            verdict(
                c,
                self.grid.at,
                "Ready?",
                "Turn the snake to start",
                0xFF8B_E04E,
            );
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fresh() -> Snake {
        let mut s = Snake::new(Rng::new(7));
        s.food = (0, 0);
        s
    }

    #[test]
    fn eating_grows_and_hurries() {
        let mut s = fresh();
        let slow = s.wait();
        s.food = (9, 8);
        s.step();
        assert_eq!((s.body.len(), s.score()), (4, 1));
        assert!(s.wait() < slow);
        assert!(!s.body.contains(&s.food));
    }

    #[test]
    fn a_wall_or_its_own_tail_ends_it() {
        let mut s = fresh();
        for _ in 0..8 {
            assert!(s.alive);
            s.step();
        }
        assert!(!s.alive);
        let mut s = fresh();
        s.body = vec![(5, 5), (4, 5), (4, 6), (5, 6), (6, 6), (6, 5)];
        s.turn((0, 1));
        s.step();
        assert!(!s.alive);
    }

    #[test]
    fn it_never_turns_back_on_itself_and_takes_two_quick_turns() {
        let mut s = fresh();
        s.key(Key::Left, false);
        assert!(s.turns.is_empty());
        s.key(Key::Up, false);
        s.key(Key::Char('A'), false);
        assert_eq!(s.turns, [(0, -1), (-1, 0)]);
        s.step();
        s.step();
        assert_eq!(s.body[0], (7, 7));
    }

    #[test]
    fn it_waits_for_the_first_key() {
        let mut s = fresh();
        assert!(!s.live());
        s.key(Key::Space, false);
        assert!(s.live());
    }
}
