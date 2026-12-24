//! Tilt Racer: a road from above that gets faster and faster.

use super::tilt::{Brush, Lean, Stage, CARS};
use super::verdict;
use crate::canvas::{Canvas, Rect};
use crate::game::{Bar, Extra, Game, Key};
use crate::rng::Rng;
use crate::store;

const BEST: &str = "tiltracer.best";
const COLOR: &str = "tiltracer.car";
const ROAD: f32 = 9.0;
/// The middles of the three lanes, from the road's left edge.
const LANES: [f32; 3] = [1.5, 4.5, 7.5];
const CAR: (f32, f32) = (1.6, 2.0);
const STEER: f32 = 9.0;
const START: f32 = 6.0;
const TOP: f32 = 18.0;
const GAINS: f32 = 0.12;
const METRES: f32 = 4.0;
const ACCENT: u32 = 0xFFFF_7A6B;

struct Car {
    lane: usize,
    y: f32,
    color: usize,
}

pub struct Racer {
    rng: Rng,
    stage: Stage,
    lean: Lean,
    /// Of the car's left side, from the road's.
    x: f32,
    speed: f32,
    far: f32,
    traffic: Vec<Car>,
    next: f32,
    stripes: f32,
    boost: f32,
    rest: f32,
    crashed: bool,
    mine: usize,
    best: i64,
    trembled: f32,
}

impl Racer {
    pub fn new(rng: Rng) -> Self {
        let mut game = Self {
            rng,
            stage: Stage::default(),
            lean: Lean::default(),
            x: 0.0,
            speed: 0.0,
            far: 0.0,
            traffic: Vec::new(),
            next: 0.0,
            stripes: 0.0,
            boost: 0.0,
            rest: 0.0,
            crashed: false,
            mine: (store::number(COLOR) as usize).min(CARS.len() - 1),
            best: store::number(BEST),
            trembled: 0.0,
        };
        game.restart();
        game
    }
    fn metres(&self) -> i64 {
        (self.far * METRES) as i64
    }
    fn mine_y(&self) -> f32 {
        self.stage.h - CAR.1 - 0.6
    }
    /// A colour that isn't yours.
    fn other(&mut self) -> usize {
        (self.mine + 1 + self.rng.below(CARS.len() - 1)) % CARS.len()
    }
    fn send(&mut self) {
        let lane = self.rng.below(3);
        let color = self.other();
        self.traffic.push(Car {
            lane,
            y: -CAR.1,
            color,
        });
        // Now and then two side by side, never three: there is always a way.
        if self.speed > 9.0 && self.rng.chance(0.35) {
            let color = self.other();
            self.traffic.push(Car {
                lane: (lane + 1) % 3,
                y: -CAR.1 - 0.5,
                color,
            });
        }
    }
    fn hits(&self, car: &Car) -> bool {
        // The cars are narrow in the middle, so their sides forgive more.
        let (mx, my) = (0.25, 0.15);
        let (x, y) = (LANES[car.lane] - CAR.0 / 2.0, self.mine_y());
        (self.x - x).abs() < CAR.0 - mx * 2.0 && (y - car.y).abs() < CAR.1 - my * 2.0
    }
    fn repaint(&mut self) {
        self.mine = (self.mine + 1) % CARS.len();
        store::write(COLOR, &self.mine.to_string());
        for i in 0..self.traffic.len() {
            if self.traffic[i].color == self.mine {
                self.traffic[i].color = self.other();
            }
        }
    }
    fn go(&mut self) {
        if self.crashed {
            self.restart();
        } else if self.rest <= 0.0 {
            self.boost = 1.2;
            self.rest = 4.0;
        }
    }
}

impl Game for Racer {
    fn bar(&self) -> Option<Bar> {
        let best = self.best.max(self.metres());
        Some(Bar {
            status: format!("{} m", self.metres()),
            note: if self.rest <= 0.0 && self.far < 60.0 {
                "Space boosts".into()
            } else {
                format!("best {best}")
            },
        })
    }
    fn place(&mut self, area: Rect) {
        self.stage = Stage::new(area);
    }
    fn live(&self) -> bool {
        !self.crashed
    }
    fn tick(&mut self, dt: f32) {
        self.lean.tick(dt);
        if self.crashed {
            return;
        }
        let dt = dt.min(0.1);
        let (lean, _) = self.lean.now();
        self.x = (self.x + lean * STEER * dt).clamp(0.0, ROAD - CAR.0);
        self.speed = (self.speed + GAINS * dt).min(TOP);
        let now = self.speed * if self.boost > 0.0 { 1.5 } else { 1.0 };
        self.boost = (self.boost - dt).max(0.0);
        self.rest = (self.rest - dt).max(0.0);
        self.far += now * dt;
        self.stripes = (self.stripes + now * dt) % 2.0;
        self.next -= dt;
        if self.next <= 0.0 {
            self.send();
            self.next = (2.2 - self.speed * 0.09).max(0.45) + self.rng.range(0.0, 0.4);
        }
        let foot = self.stage.h;
        for car in &mut self.traffic {
            car.y += now * 0.55 * dt;
        }
        self.traffic.retain(|car| car.y < foot);
        if self.traffic.iter().any(|car| self.hits(car)) {
            self.crashed = true;
            self.trembled = 1.0;
            self.best = store::best(BEST, self.metres());
        }
    }
    fn restart(&mut self) {
        self.x = (ROAD - CAR.0) / 2.0;
        self.speed = START;
        self.far = 0.0;
        self.traffic.clear();
        self.next = 1.0;
        self.boost = 0.0;
        self.rest = 0.0;
        self.crashed = false;
        self.lean.drop_keys();
    }
    fn tilt(&mut self, x: f32, y: f32) {
        self.lean.feel(x, y);
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if self.lean.key(key) {
            return true;
        }
        match key {
            Key::Space | Key::Enter if !again => self.go(),
            Key::Char('C') if !again => self.repaint(),
            _ => return false,
        }
        true
    }
    fn key_up(&mut self, key: Key) {
        self.lean.key_up(key);
    }
    fn tap(&mut self, _x: f32, _y: f32) {
        self.go();
    }
    fn extras(&self) -> Vec<Extra> {
        vec![("Next car colour", 1)]
    }
    fn act(&mut self, _id: u32) {
        self.repaint();
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.trembled)
    }

    fn draw(&self, c: &mut Canvas) {
        let on = self.stage;
        on.on(c, |b| self.scene(b));
        if self.crashed {
            let title = format!("Crash after {} m", self.metres());
            let note = if self.metres() >= self.best {
                "Your best yet. Space drives again".into()
            } else {
                format!("Best {} m. Space drives again", self.best)
            };
            verdict(c, on.area, &title, &note, ACCENT);
        }
    }
}

impl Racer {
    fn scene(&self, b: &mut Brush) {
        let (w, h) = (self.stage.w, self.stage.h);
        let left = (w - ROAD) / 2.0;
        b.rect(0.0, 0.0, w, h, 0xFF2F_5B3A);
        // Tufts of grass, so the verge moves too.
        let rows = (h / 2.0) as i32 + 2;
        for i in -1..rows {
            let y = i as f32 * 2.0 + self.stripes;
            let row = i - (self.far / 2.0) as i32;
            let place = (row.rem_euclid(7) as f32 * 0.37) % 1.0;
            for side in [place * (left - 0.8), w - left + 0.5 + place * (left - 0.8)] {
                b.rect(side, y, 0.3, 0.16, 0xFF3E_7349);
                b.rect(side + 0.12, y + 0.9, 0.24, 0.14, 0xFF28_4F32);
            }
        }
        b.rect(left - 0.2, 0.0, ROAD + 0.4, h, 0xFF3A_3A3A);
        b.rect(left - 0.2, 0.0, 0.15, h, 0xFFF2_F2F2);
        b.rect(left + ROAD + 0.05, 0.0, 0.15, h, 0xFFF2_F2F2);
        for divider in [3.0, 6.0] {
            for i in -1..rows {
                let y = i as f32 * 2.0 + self.stripes;
                b.rect(left + divider - 0.06, y, 0.12, 1.0, 0xFFBF_BFBF);
            }
        }
        let car = |b: &mut Brush, x: f32, y: f32, color: usize| {
            b.image(CARS[color], Rect::new(left + x, y, CAR.0, CAR.1));
        };
        for other in &self.traffic {
            car(b, LANES[other.lane] - CAR.0 / 2.0, other.y, other.color);
        }
        let (x, y) = (left + self.x + CAR.0 / 2.0, self.mine_y());
        if self.boost > 0.0 {
            let long = 0.45 + (self.stripes * 7.0) % 1.0 * 0.2;
            for dx in [-0.32, 0.12] {
                b.rect(x + dx, y + CAR.1 - 0.05, 0.2, long, 0xFFFF_8A00);
                b.rect(x + dx + 0.04, y + CAR.1 - 0.05, 0.12, 0.25, 0xFFFF_E066);
            }
        }
        car(b, self.x, y, self.mine);
        if self.crashed {
            b.circle(x, y + 0.2, 0.55, 0xFFE2_5822);
            b.circle(x, y + 0.2, 0.3, 0xFFFF_E066);
        }
        b.lean(self.lean.now());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn game(seed: u64) -> Racer {
        let mut g = Racer::new(Rng::new(seed));
        g.place(Rect::new(0.0, 0.0, 352.0, 270.0));
        g
    }

    /// Somebody who looks ahead gets far, so the road can always be driven.
    #[test]
    fn there_is_always_a_way_through() {
        let mut far = Vec::new();
        for seed in 0..12 {
            let mut g = game(seed);
            for _ in 0..60 * 90 {
                if g.crashed {
                    break;
                }
                let y = g.mine_y();
                let room = |lane: usize| {
                    let ahead = g.traffic.iter().filter(|c| c.lane == lane && c.y < y + 2.0);
                    ahead.map(|c| y - c.y).fold(30.0, f32::min)
                };
                let now = ((g.x + CAR.0 / 2.0) / 3.0) as usize;
                let way = |lane: usize| {
                    // No further than the nearest car on the way there.
                    let crossed = now.min(lane)..=now.max(lane);
                    let past = crossed
                        .filter(|l| *l != lane)
                        .map(room)
                        .fold(30.0, f32::min);
                    let off = (LANES[lane] - CAR.0 / 2.0 - g.x).abs();
                    if lane != now && past < 2.4 + off * 0.7 {
                        past - 20.0
                    } else {
                        room(lane) - off * 0.4
                    }
                };
                let best = (0..3)
                    .max_by(|a, b| way(*a).total_cmp(&way(*b)))
                    .unwrap_or(1);
                let to = LANES[best] - CAR.0 / 2.0 - g.x;
                g.tilt((to * 1.4).clamp(-0.35, 0.35), 0.0);
                g.tick(1.0 / 60.0);
            }
            far.push(g.metres());
        }
        far.sort_unstable();
        assert!(far[6] > 1500, "{far:?}");
    }

    #[test]
    fn boost_rests_before_it_works_again() {
        let mut g = game(1);
        g.go();
        assert!(g.boost > 0.0);
        g.tick(0.1);
        let left = g.boost;
        g.go();
        assert_eq!(g.boost, left);
    }
}
