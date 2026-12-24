//! Grid Runner: Overdrive, four lanes at night, with traffic ahead and police
//! behind. The reactor powers thrust, a shield or a jammer.
//!
//! Places are parts of the board: a lane from 0 to 3, and y from the horizon
//! (0) to the bottom (1), with the player at `CAR_Y`.

use super::grid_art;
use super::grid_data::{
    Car, Gate, Gives, Scene, Stage, CARS, ENDLESS_CREDITS, ENDLESS_EVERY, ENDLESS_FASTER,
    ENDLESS_FROM, ENDLESS_SCENES, JAMMER_COST, MOST_ENERGY, PAINTS, REGAIN, SHIELD_COST, STAGES,
    THRUST_COST,
};
use super::tilt::Lean;
use crate::canvas::{Canvas, Color, Rect, GOLD, TEAL, WHITE};
use crate::game::{Bar, Game, Key};
use crate::rng::Rng;
use crate::store;

pub const LANES: i32 = 4;
pub const CAR_Y: f32 = 0.54;
const NEAR_MISS: i32 = 150;
const DOUBLED: f32 = 12.0;
/// The police come after the first gate, drones a stage later.
const POLICE_FROM: f32 = 1.7;
const DRONES_FROM: f32 = 7.2;
const CYAN: Color = 0xFF00_E5FF;
const VIOLET: Color = 0xFFC7_7DFF;
const PINK: Color = 0xFFFF_2A55;
const RED: Color = 0xFFFF_5A4D;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode {
    Thrust,
    Shield,
    Jammer,
}
pub const MODES: [Mode; 3] = [Mode::Thrust, Mode::Shield, Mode::Jammer];

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Sort {
    Sedan,
    Truck,
    Van,
}

pub struct Traffic {
    pub sort: Sort,
    pub lane: f32,
    pub y: f32,
    pub to: i32,
    /// A van blinks, then moves over to this lane.
    pub shift: Option<i32>,
    blink: f32,
    speed: f32,
    passed: bool,
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Chase {
    /// Keeps behind, for so long.
    Follow(f32),
    /// Flashes a warning, for so long.
    Warn(f32),
    Ram,
}

pub struct Cop {
    pub lane: f32,
    pub y: f32,
    pub stunned: f32,
    pub siren: f32,
    pub chase: Chase,
    to: i32,
    /// Until it changes lanes after the player.
    turn: f32,
}

pub struct Drone {
    pub lane: f32,
    pub y: f32,
    pub stunned: f32,
    /// Until it lunges.
    charge: f32,
}

pub struct Ahead {
    pub gate: Gate,
    pub lane: i32,
    pub y: f32,
    taken: bool,
}

pub struct Spark {
    pub lane: f32,
    pub y: f32,
    pub color: Color,
    speed: (f32, f32),
    left: f32,
}

pub struct Word {
    pub says: String,
    pub lane: f32,
    pub y: f32,
    pub color: Color,
    left: f32,
}

pub struct GridRunner {
    pub crashed: bool,
    pub lane: f32,
    pub lean: f32,
    pub mode: Mode,
    pub energy: f32,
    pub speed: f32,
    pub km: f32,
    pub credits: i32,
    pub road: f32,
    pub side: f32,
    pub time: f32,
    pub stage: usize,
    pub scene: Scene,
    pub doubled: f32,
    pub ghost: f32,
    pub banner: (String, String, f32),
    pub flash: f32,
    pub shake: f32,
    /// How far the jammer's pulse has come.
    pub pulse: Option<f32>,
    pub paint: usize,
    pub traffic: Vec<Traffic>,
    pub police: Vec<Cop>,
    pub drones: Vec<Drone>,
    pub gate: Option<Ahead>,
    pub sparks: Vec<Spark>,
    pub words: Vec<Word>,
    to: i32,
    drift: f32,
    rng: Rng,
    area: Rect,
    keys: Lean,
    gates: usize,
    endless: usize,
    quiet: f32,
    wave: f32,
    next_cop: f32,
    next_drone: f32,
    held: f32,
    trembled: f32,
}

impl Default for GridRunner {
    fn default() -> Self {
        Self::new(Rng::now(), 0)
    }
}

impl GridRunner {
    fn new(rng: Rng, paint: usize) -> Self {
        let mut run = Self {
            crashed: false,
            lane: 1.0,
            lean: 0.0,
            mode: Mode::Shield,
            energy: MOST_ENERGY,
            speed: STAGES[0].speed,
            km: 0.0,
            credits: 0,
            road: 0.0,
            side: 0.0,
            time: 0.0,
            stage: 0,
            scene: Scene::Towers,
            doubled: 0.0,
            ghost: 0.0,
            banner: (String::new(), String::new(), 0.0),
            flash: 0.0,
            shake: 0.0,
            pulse: None,
            paint,
            traffic: Vec::new(),
            police: Vec::new(),
            drones: Vec::new(),
            gate: None,
            sparks: Vec::new(),
            words: Vec::new(),
            to: 1,
            drift: 0.0,
            rng,
            area: Rect::default(),
            keys: Lean::default(),
            gates: 0,
            endless: 0,
            quiet: 0.0,
            wave: 0.0,
            next_cop: 6.0,
            next_drone: 5.0,
            held: 0.0,
            trembled: 0.0,
        };
        run.announce_stage(2.4);
        run
    }
    pub fn now(&self) -> &'static Stage {
        &STAGES[self.stage]
    }
    pub fn car(&self) -> &'static Car {
        &CARS[self.stage]
    }
    pub fn glow(&self) -> Color {
        PAINTS[self.paint]
    }
    fn announce_stage(&mut self, seconds: f32) {
        let title = format!("Stage {}: {}", self.stage + 1, self.now().name);
        let note = format!("{}. {}", self.car().name, self.car().perk);
        self.banner = (title, note, seconds);
    }

    // What the player does.

    fn steer(&mut self, by: i32) {
        self.to = (self.to + by).clamp(0, LANES - 1);
    }
    fn set(&mut self, mode: Mode) {
        self.mode = mode;
        if mode == Mode::Jammer {
            self.jam();
        }
    }
    /// A pulse that stuns every pursuer, for a bounty.
    fn jam(&mut self) {
        let cost = JAMMER_COST * self.car().jammer;
        if self.energy < cost {
            return;
        }
        self.energy -= cost;
        self.pulse = Some(0.05);
        self.ghost = self.ghost.max(self.car().ghost);
        self.trembled = 0.5;
        let mut hit = Vec::new();
        for cop in self.police.iter_mut().filter(|c| c.stunned <= 0.0) {
            cop.stunned = 2.8;
            cop.chase = Chase::Follow(2.5);
            hit.push((cop.lane, cop.y, 250));
        }
        for drone in self.drones.iter_mut().filter(|d| d.stunned <= 0.0) {
            drone.stunned = 2.6;
            hit.push((drone.lane, drone.y, 200));
        }
        let bounty = hit.iter().map(|h| h.2).sum::<i32>();
        for (lane, y, _) in hit {
            self.spark(lane, y, VIOLET, 10);
        }
        if bounty > 0 {
            self.credits += bounty;
            self.say(format!("Escaped +{bounty}"), VIOLET);
        }
    }

    // The world.

    fn step(&mut self, dt: f32, throttle: f32) {
        self.time += dt;
        self.shake = if self.shake > 0.2 {
            self.shake * 0.85
        } else {
            0.0
        };
        self.flash = (self.flash - dt * 1.4).max(0.0);
        self.banner.2 = (self.banner.2 - dt).max(0.0);
        for s in &mut self.sparks {
            s.lane += s.speed.0 * dt;
            s.y += s.speed.1 * dt;
            s.left -= dt;
        }
        self.sparks.retain(|s| s.left > 0.0);
        for w in &mut self.words {
            w.y -= 0.11 * dt;
            w.left -= dt;
        }
        self.words.retain(|w| w.left > 0.0);
        if self.crashed {
            return;
        }
        // A hit holds the world still for a blink.
        if self.held > 0.0 {
            self.held -= dt;
            return;
        }
        self.doubled = (self.doubled - dt).max(0.0);
        self.ghost = (self.ghost - dt).max(0.0);
        self.drive(dt, throttle);
        if let Some(r) = self.pulse {
            self.pulse = Some(r + dt * 1.85).filter(|r| *r < 0.72);
        }
        self.move_gate(dt);
        self.send(dt);
        self.move_traffic(dt);
        self.move_police(dt);
        self.move_drones(dt);
    }
    fn drive(&mut self, dt: f32, throttle: f32) {
        let pull = (self.to as f32 - self.lane) * self.car().snap - self.drift * 24.0;
        self.drift += pull * dt;
        self.lane += self.drift * dt;
        self.lean = (self.drift * 2.4).clamp(-13.0, 13.0);

        if self.mode == Mode::Thrust {
            self.energy -= THRUST_COST * self.car().thrust * dt;
            if self.energy <= 0.0 {
                self.energy = 0.0;
                self.mode = Mode::Shield;
            }
        } else {
            self.energy = (self.energy + REGAIN * dt).min(MOST_ENERGY);
        }

        let mut to = self.now().speed;
        if self.stage + 1 == STAGES.len() {
            to += (self.km - self.now().from).max(0.0) * ENDLESS_FASTER;
        }
        if self.mode == Mode::Thrust {
            to *= 1.32;
        }
        to *= 1.0 + throttle * 0.22;
        self.speed += (to - self.speed) * dt * 4.5;
        let by = self.flow(1.15) * dt;
        self.road = (self.road + by) % 1.0;
        self.side = (self.side + by * 0.45) % 1.0;
        self.km += self.speed / 3600.0 * dt;
    }
    /// How fast the road comes, for something this quick at 200 km/h.
    fn flow(&self, quick: f32) -> f32 {
        self.speed / 200.0 * quick
    }

    fn move_gate(&mut self, dt: f32) {
        if self.gate.is_none() {
            self.next_gate();
        }
        let by = self.flow(0.62) * dt;
        let Some(ahead) = &mut self.gate else {
            return;
        };
        ahead.y += by;
        let (gate, lane) = (ahead.gate, ahead.lane);
        let reached = !ahead.taken && ahead.y >= CAR_Y - 0.02;
        ahead.taken |= reached;
        if ahead.y > 1.15 {
            self.gate = None;
        }
        if reached {
            self.take(gate, lane);
        }
    }
    fn next_gate(&mut self) {
        let gate = if let Some(gate) = self.now().gates.get(self.gates) {
            if self.km < gate.km - 0.12 {
                return;
            }
            self.gates += 1;
            *gate
        } else {
            let km = ENDLESS_FROM + ENDLESS_EVERY * self.endless as f32;
            if self.stage + 1 < STAGES.len() || self.km < km - 0.15 {
                return;
            }
            self.endless += 1;
            let split = self.endless % 2 == 1;
            Gate {
                km,
                gives: if split { Gives::Energy } else { Gives::Bonus },
                credits: if split { 0 } else { ENDLESS_CREDITS },
                then: ENDLESS_SCENES[self.endless % ENDLESS_SCENES.len()],
            }
        };
        self.quiet = 2.0;
        self.gate = Some(Ahead {
            gate,
            lane: self.rng.below(LANES as usize) as i32,
            y: 0.06,
            taken: false,
        });
    }
    fn take(&mut self, gate: Gate, lit: i32) {
        self.flash = 0.45;
        self.trembled = 0.6;
        let left = self.to <= 1;
        match gate.gives {
            Gives::Shield if left => {
                self.energy = MOST_ENERGY;
                self.mode = Mode::Shield;
                self.say("Full shield!".into(), CYAN);
            }
            Gives::Energy | Gives::Sweep if left => {
                self.energy = (self.energy + 50.0).min(MOST_ENERGY);
                self.say("+50% energy".into(), TEAL);
            }
            Gives::Sweep => {
                self.police.clear();
                self.drones.clear();
                self.say("Road swept!".into(), VIOLET);
            }
            Gives::Energy | Gives::Shield => {
                self.doubled = DOUBLED;
                self.say("Double credits!".into(), GOLD);
            }
            Gives::Bonus | Gives::Stun => {
                if self.to == lit {
                    self.credits += gate.credits;
                    self.say(format!("+{} credits", gate.credits), GOLD);
                    if gate.gives == Gives::Stun {
                        self.police.iter_mut().for_each(|c| c.stunned = 3.0);
                        self.drones.iter_mut().for_each(|d| d.stunned = 3.0);
                    }
                } else {
                    self.say("Gate passed".into(), WHITE);
                }
            }
            Gives::Stage => {
                self.credits += gate.credits;
                self.energy = MOST_ENERGY;
                self.stage = (self.stage + 1).min(STAGES.len() - 1);
                self.gates = 0;
                self.announce_stage(3.2);
            }
        }
        self.scene = gate.then;
        if gate.gives != Gives::Stage {
            let title = format!("Entering {}", gate.then.name());
            self.banner = (title, self.now().name.to_string(), 2.0);
        }
    }

    fn send(&mut self, dt: f32) {
        if self.quiet > 0.0 {
            self.quiet -= dt;
            return;
        }
        self.wave += dt;
        if self.wave >= self.now().every {
            self.wave = 0.0;
            self.send_cars();
        }
        let late = self.stage >= 2;
        let most = if late { 2 } else { 1 };
        if self.km >= POLICE_FROM && self.police.len() < most {
            self.next_cop -= dt;
            if self.next_cop <= 0.0 {
                self.next_cop = if late { 5.5 } else { 8.0 };
                if self.rng.chance(self.now().police + 0.35) {
                    // Never straight behind the player.
                    let lane = (self.to + 1 + self.rng.below(3) as i32) % LANES;
                    self.police.push(Cop {
                        lane: lane as f32,
                        y: 1.06,
                        stunned: 0.0,
                        siren: 0.0,
                        chase: Chase::Follow(2.5),
                        to: lane,
                        turn: 2.3,
                    });
                }
            }
        }
        let some = self.now().drones > 0.0;
        if self.km >= DRONES_FROM && some && self.drones.len() < most {
            self.next_drone -= dt;
            if self.next_drone <= 0.0 {
                self.next_drone = 5.5;
                if self.rng.chance(self.now().drones + 0.3) {
                    self.drones.push(Drone {
                        lane: self.to as f32,
                        y: 1.08,
                        stunned: 0.0,
                        charge: 2.2,
                    });
                }
            }
        }
    }
    fn send_cars(&mut self) {
        let two = self.now().wave > 1 && self.rng.chance(0.42);
        let mut lanes = [0, 1, 2, 3];
        self.rng.shuffle(&mut lanes);
        for lane in lanes.into_iter().take(if two { 2 } else { 1 }) {
            if self.traffic.iter().any(|t| t.to == lane && t.y < 0.25) {
                continue;
            }
            let sort = if self.stage >= 2 && self.rng.chance(0.3) {
                Sort::Van
            } else if self.stage >= 1 && self.rng.chance(0.3) {
                Sort::Truck
            } else {
                Sort::Sedan
            };
            let speed = match sort {
                Sort::Truck => 0.65,
                Sort::Van => 0.85,
                Sort::Sedan => 0.78 + self.rng.unit() * 0.2,
            };
            let shift = (sort == Sort::Van).then(|| {
                let side = if self.rng.chance(0.5) { 1 } else { -1 };
                if (0..LANES).contains(&(lane + side)) {
                    lane + side
                } else {
                    lane - side
                }
            });
            self.traffic.push(Traffic {
                sort,
                lane: lane as f32,
                y: -0.08,
                to: lane,
                shift,
                blink: 0.85,
                speed,
                passed: false,
            });
        }
    }

    fn move_traffic(&mut self, dt: f32) {
        let scroll = self.flow(0.56);
        let mut cars = std::mem::take(&mut self.traffic);
        cars.retain_mut(|car| {
            car.y += scroll * car.speed * dt;
            if let Some(to) = car.shift.filter(|_| car.y > 0.18) {
                car.blink -= dt;
                if car.blink <= 0.0 {
                    car.to = to;
                    car.shift = None;
                }
            }
            car.lane += (car.to as f32 - car.lane) * dt * 6.0;
            let across = (car.lane - self.lane).abs();
            let along = (car.y - CAR_Y).abs();
            let long = if car.sort == Sort::Truck {
                0.145
            } else {
                0.115
            };
            if self.touches(across, 0.48) && along < long {
                if self.absorb(SHIELD_COST) {
                    self.hit(car.lane, car.y, CYAN);
                    self.say("Shield held".into(), GOLD);
                } else {
                    self.crash();
                }
                return false;
            }
            if !car.passed && (0.48..1.15).contains(&across) && along < 0.085 {
                car.passed = true;
                let paid = self.near_miss();
                self.credits += paid;
                self.shake = self.shake.max(4.5);
                self.trembled = self.trembled.max(0.3);
                self.say(format!("+{paid}"), CYAN);
                self.spark((self.lane + car.lane) / 2.0, CAR_Y, WHITE, 6);
            }
            car.y < 1.22
        });
        self.traffic = cars;
    }
    fn near_miss(&self) -> i32 {
        let thrust = if self.mode == Mode::Thrust {
            self.car().bounty
        } else {
            1
        };
        NEAR_MISS * thrust * if self.doubled > 0.0 { 2 } else { 1 }
    }
    fn touches(&self, across: f32, wide: f32) -> bool {
        self.ghost <= 0.0 && !self.crashed && across < wide
    }
    /// The shield takes it, if it is up and has the energy.
    fn absorb(&mut self, cost: f32) -> bool {
        let cost = cost * self.car().shield;
        let holds = self.mode == Mode::Shield && self.energy >= cost;
        if holds {
            self.energy -= cost;
        }
        holds
    }
    fn hit(&mut self, lane: f32, y: f32, color: Color) {
        self.held = 0.045;
        self.shake = 14.0;
        self.trembled = 0.8;
        self.spark(lane, y, color, 14);
    }

    /// A cruiser follows, flashes a warning and lunges.
    fn move_police(&mut self, dt: f32) {
        let mut police = std::mem::take(&mut self.police);
        police.retain_mut(|cop| {
            let calm = matches!(cop.chase, Chase::Follow(_));
            cop.siren += dt * if calm { 10.0 } else { 26.0 };
            if cop.stunned > 0.0 {
                cop.stunned -= dt;
                cop.y += 0.42 * dt;
                return cop.y < 1.2;
            }
            self.chase(cop, dt);
            if self.mode == Mode::Thrust {
                cop.y += 0.24 * dt;
                if cop.chase == Chase::Ram && cop.y > 0.76 {
                    cop.chase = Chase::Follow(2.5);
                }
                if cop.y > 1.15 {
                    self.credits += 150;
                    self.say("Outrun +150".into(), CYAN);
                    return false;
                }
            }
            let across = (cop.lane - self.lane).abs();
            if self.touches(across, 0.52) && (cop.y - CAR_Y).abs() < 0.12 {
                if self.absorb(SHIELD_COST) {
                    self.credits += 350;
                    self.hit(cop.lane, cop.y, RED);
                    self.say("Takedown +350".into(), 0xFF5A_C8FF);
                } else {
                    self.crash();
                }
                return false;
            }
            true
        });
        self.police = police;
    }
    fn chase(&mut self, cop: &mut Cop, dt: f32) {
        let aim = |cop: &mut Cop, quick: f32| {
            cop.lane += (cop.to as f32 - cop.lane) * dt * quick;
        };
        match &mut cop.chase {
            Chase::Ram => {
                cop.y -= 0.72 * dt;
                if cop.y < CAR_Y - 0.14 {
                    cop.chase = Chase::Follow(2.6);
                    if (cop.lane - self.lane).abs() < 1.35 {
                        self.credits += 100;
                        self.say("Evaded +100".into(), CYAN);
                    }
                }
            }
            Chase::Warn(left) => {
                *left -= dt;
                if *left <= 0.0 {
                    cop.chase = Chase::Ram;
                }
                cop.y += (0.70 - cop.y) * dt * 4.0;
                aim(cop, 6.0);
            }
            Chase::Follow(left) => {
                if cop.y < 0.78 {
                    *left -= dt;
                    if *left <= 0.0 {
                        cop.chase = Chase::Warn(0.7);
                        cop.to = self.to;
                        let (lane, y) = (cop.lane, cop.y - 0.1);
                        self.words.push(Word {
                            says: "Look out!".into(),
                            lane,
                            y,
                            color: RED,
                            left: 0.75,
                        });
                    }
                }
                cop.y += (0.72 - cop.y) * dt * 2.2;
                cop.turn -= dt;
                if cop.turn <= 0.0 {
                    cop.to = self.to;
                    cop.turn = 2.4;
                }
                aim(cop, 3.4);
            }
        }
    }
    /// A drone locks on to the player's lane and lunges.
    fn move_drones(&mut self, dt: f32) {
        let mut drones = std::mem::take(&mut self.drones);
        drones.retain_mut(|drone| {
            if drone.stunned > 0.0 {
                drone.stunned -= dt;
                drone.y += 0.45 * dt;
                return drone.y < 1.2;
            }
            // Once it lunges it no longer follows, so a lane change dodges it.
            if drone.charge > 0.0 {
                drone.lane += (self.to as f32 - drone.lane) * dt * 3.0;
                drone.y += (0.78 - drone.y) * dt * 3.2;
                drone.charge -= dt;
            } else {
                drone.y -= 0.72 * dt;
            }
            let across = (drone.lane - self.lane).abs();
            if self.touches(across, 0.5) && (drone.y - CAR_Y).abs() < 0.1 {
                if self.absorb(SHIELD_COST * 0.7) {
                    self.energy = (self.energy + self.car().refund).min(MOST_ENERGY);
                    self.credits += 300;
                    self.hit(drone.lane, drone.y, PINK);
                    self.say("Drone +300".into(), PINK);
                } else {
                    self.crash();
                }
                return false;
            }
            drone.y > -0.15
        });
        self.drones = drones;
    }

    fn crash(&mut self) {
        self.crashed = true;
        self.shake = 22.0;
        self.trembled = 1.0;
        self.spark(self.lane, CAR_Y, PINK, 22);
        self.words.clear();
        store::write(
            "gridrunner.wallet",
            &(self.wallet() + i64::from(self.credits)).to_string(),
        );
        store::best("gridrunner.best", self.metres());
    }
    fn metres(&self) -> i64 {
        (self.km * 1000.0) as i64
    }
    fn wallet(&self) -> i64 {
        store::number("gridrunner.wallet")
    }
    fn say(&mut self, says: String, color: Color) {
        // One line at a time over the car.
        self.words.retain(|w| w.lane != self.lane || w.left < 0.9);
        self.words.push(Word {
            says,
            lane: self.lane,
            y: CAR_Y - 0.14,
            color,
            left: 1.3,
        });
    }
    fn spark(&mut self, lane: f32, y: f32, color: Color, count: usize) {
        for _ in 0..count {
            let speed = ((self.rng.unit() - 0.5) * 3.0, (self.rng.unit() - 0.5) * 0.8);
            let left = 0.4 + self.rng.unit() * 0.2;
            self.sparks.push(Spark {
                lane,
                y,
                color,
                speed,
                left,
            });
        }
    }
}

impl Game for GridRunner {
    fn bar(&self) -> Option<Bar> {
        None
    }
    fn place(&mut self, area: Rect) {
        self.area = area;
    }
    fn option(&mut self, value: usize) {
        self.paint = value.min(PAINTS.len() - 1);
    }
    fn live(&self) -> bool {
        !self.crashed || !self.sparks.is_empty() || self.shake > 0.0
    }
    fn tick(&mut self, dt: f32) {
        self.keys.tick(dt);
        let throttle = -self.keys.now().1;
        let mut left = dt.min(0.05);
        while left > 0.0 {
            let h = left.min(1.0 / 60.0);
            self.step(h, throttle);
            left -= h;
        }
    }
    fn restart(&mut self) {
        let area = self.area;
        *self = Self::new(Rng::now(), self.paint);
        self.area = area;
    }
    fn key(&mut self, key: Key, again: bool) -> bool {
        if self.crashed {
            if again || !key.go() {
                return false;
            }
            self.restart();
            return true;
        }
        match key {
            Key::Char('J') => self.set(Mode::Thrust),
            Key::Char('K') => self.set(Mode::Shield),
            Key::Char('L') if again => {}
            Key::Char('L') => self.set(Mode::Jammer),
            Key::Char('Q') if !again => self.steer(-1),
            Key::Char('E') if !again => self.steer(1),
            Key::Char('Q' | 'E') => {}
            // The trackpad's press is a change between thrust and shield.
            key if key.go() && !again => {
                let thrust = self.mode == Mode::Thrust;
                self.set(if thrust { Mode::Shield } else { Mode::Thrust });
            }
            key => match key.steer() {
                Some((0, _)) => {
                    self.keys.key(key);
                }
                Some((by, _)) if !again => self.steer(by),
                Some(_) => {}
                None => return false,
            },
        }
        true
    }
    fn key_up(&mut self, key: Key) {
        self.keys.key_up(key);
    }
    fn tap(&mut self, x: f32, y: f32) {
        if self.crashed {
            return self.restart();
        }
        if let Some(i) = (0..3).find(|i| grid_art::deck(self.area, *i).has(x, y)) {
            self.set(MODES[i]);
        } else {
            let car = grid_art::lane_x(self.area, self.lane, CAR_Y);
            self.steer(if x > car { 1 } else { -1 });
        }
    }
    fn swipe(&mut self, dx: f32, dy: f32) {
        if dx.abs() > dy.abs() {
            self.steer(dx.signum() as i32);
        }
    }
    fn buzz(&mut self) -> f32 {
        std::mem::take(&mut self.trembled)
    }
    fn draw(&self, c: &mut Canvas) {
        grid_art::draw(c, self.area, self);
        if self.crashed {
            let best = store::number("gridrunner.best").max(self.metres()) as f32 / 1000.0;
            grid_art::crashed(c, self.area, self, best, self.wallet());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DT: f32 = 1.0 / 60.0;

    fn run(seed: u64) -> GridRunner {
        GridRunner::new(Rng::new(seed), 0)
    }

    /// Goes to the lane with the most room, and jams what is about to ram.
    fn drive(g: &mut GridRunner) {
        let room = |g: &GridRunner, lane: i32| {
            let cars = g.traffic.iter().filter(|t| {
                (t.lane - lane as f32).abs() < 0.9 || t.to == lane || t.shift == Some(lane)
            });
            let ahead = cars.map(|t| CAR_Y + 0.13 - t.y).filter(|d| *d > -0.02);
            ahead.fold(1.0, f32::min)
        };
        let here = room(g, g.to);
        if here < 0.45 {
            let sides = [g.to - 1, g.to + 1];
            let free = sides.into_iter().filter(|l| (0..LANES).contains(l));
            let best = free.max_by(|a, b| room(g, *a).total_cmp(&room(g, *b)));
            if let Some(to) = best.filter(|l| room(g, *l) > here + 0.05) {
                g.to = to;
            }
        }
        let danger = g
            .police
            .iter()
            .any(|c| c.stunned <= 0.0 && c.chase == Chase::Ram)
            || g.drones.iter().any(|d| d.stunned <= 0.0 && d.charge < 0.1);
        if danger && g.energy > 55.0 {
            g.set(Mode::Jammer);
        }
        g.mode = Mode::Shield;
    }

    #[test]
    fn a_good_driver_sees_every_stage() {
        let far = (0..12).map(|seed| {
            let mut g = run(seed);
            while !g.crashed && g.km < 23.0 {
                drive(&mut g);
                g.step(DT, 0.0);
            }
            (g.km, g.stage)
        });
        let far: Vec<_> = far.collect();
        assert!(far.iter().any(|f| f.1 == 3), "{far:?}");
    }

    #[test]
    fn whoever_does_nothing_crashes() {
        let mut g = run(3);
        g.mode = Mode::Jammer;
        for _ in 0..60 * 240 {
            g.step(DT, 0.0);
        }
        assert!(g.crashed);
        assert!(!g.live() || g.sparks.is_empty());
    }

    #[test]
    fn gates_give_what_they_say() {
        let mut g = run(1);
        g.energy = 20.0;
        g.to = 0;
        g.take(gate_of(Gives::Energy), 0);
        assert_eq!(g.energy, 70.0);
        g.to = 3;
        g.take(gate_of(Gives::Shield), 0);
        assert_eq!(g.near_miss(), 2 * NEAR_MISS);
        g.take(gate_of(Gives::Bonus), 3);
        assert_eq!(g.credits, 100);
        g.take(gate_of(Gives::Stage), 0);
        assert_eq!((g.stage, g.credits, g.energy), (1, 200, MOST_ENERGY));
    }
    fn gate_of(gives: Gives) -> Gate {
        Gate {
            km: 0.0,
            gives,
            credits: 100,
            then: Scene::Villas,
        }
    }

    #[test]
    fn the_jammer_stuns_and_the_shield_holds() {
        let mut g = run(1);
        g.police.push(Cop {
            lane: 1.0,
            y: 0.7,
            stunned: 0.0,
            siren: 0.0,
            chase: Chase::Ram,
            to: 1,
            turn: 1.0,
        });
        g.set(Mode::Jammer);
        assert!(g.police[0].stunned > 0.0 && g.credits == 250);
        g.police[0].stunned = 0.0;
        g.police[0].y = CAR_Y;
        g.set(Mode::Shield);
        g.move_police(DT);
        assert!(!g.crashed && g.police.is_empty() && g.credits == 600);
    }

    #[test]
    fn a_key_moves_one_lane() {
        let mut g = run(1);
        assert!(g.key(Key::Right, false));
        assert!(g.key(Key::Right, true));
        for _ in 0..40 {
            g.step(DT, 0.0);
        }
        assert!((g.lane - 2.0).abs() < 0.05);
    }
}
