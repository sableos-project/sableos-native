//! What Grid Runner is made of: its four stages and cars, and its gates.

use crate::canvas::Color;

pub const MOST_ENERGY: f32 = 100.0;
/// A second.
pub const REGAIN: f32 = 11.0;
pub const THRUST_COST: f32 = 9.0;
pub const SHIELD_COST: f32 = 30.0;
pub const JAMMER_COST: f32 = 20.0;

pub struct Car {
    pub picture: &'static str,
    pub name: &'static str,
    pub perk: &'static str,
    /// How hard it snaps into a lane.
    pub snap: f32,
    /// Of the usual cost of a hit, a pulse and thrust.
    pub shield: f32,
    pub jammer: f32,
    pub thrust: f32,
    /// Energy back from a drone rammed.
    pub refund: f32,
    /// Seconds as a ghost after a pulse.
    pub ghost: f32,
    /// Near misses pay this many times over in thrust.
    pub bounty: i32,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Gives {
    /// Energy to the left, double credits to the right.
    Energy,
    /// A full shield to the left, double credits to the right.
    Shield,
    /// Energy to the left, a road without pursuers to the right.
    Sweep,
    /// Credits in one lane.
    Bonus,
    /// The same, and it stuns the pursuers.
    Stun,
    /// The next stage, and its car.
    Stage,
}

impl Gives {
    pub fn split(self) -> bool {
        matches!(self, Gives::Energy | Gives::Shield | Gives::Sweep)
    }
    pub fn one_lane(self) -> bool {
        matches!(self, Gives::Bonus | Gives::Stun)
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Scene {
    Towers,
    Villas,
    Hood,
    Docks,
    Foundry,
    Maglev,
    Plaza,
    Holo,
    Citadel,
    Orbital,
    Tunnel,
    Core,
}

impl Scene {
    pub fn name(self) -> &'static str {
        match self {
            Scene::Towers => "Metro Towers",
            Scene::Villas => "Synth Villas",
            Scene::Hood => "Outer Hood",
            Scene::Docks => "Cargo Docks",
            Scene::Foundry => "Plasma Foundry",
            Scene::Maglev => "Maglev Yards",
            Scene::Plaza => "Financial Plaza",
            Scene::Holo => "Holo District",
            Scene::Citadel => "Citadel Approach",
            Scene::Orbital => "Orbital Skyway",
            Scene::Tunnel => "Data Tunnel",
            Scene::Core => "Hyper Core",
        }
    }
}

#[derive(Clone, Copy)]
pub struct Gate {
    pub km: f32,
    pub gives: Gives,
    pub credits: i32,
    pub then: Scene,
}

const fn gate(km: f32, gives: Gives, credits: i32, then: Scene) -> Gate {
    Gate {
        km,
        gives,
        credits,
        then,
    }
}

pub struct Stage {
    pub name: &'static str,
    pub from: f32,
    pub rail: Color,
    pub sky: Color,
    pub speed: f32,
    /// Seconds between cars, and how many come at once.
    pub every: f32,
    pub wave: usize,
    pub police: f32,
    pub drones: f32,
    pub gates: &'static [Gate],
}

pub static CARS: [Car; 4] = [
    Car {
        picture: "grid_viper.png",
        name: "Viper-01",
        perk: "Snaps between lanes",
        snap: 330.0,
        shield: 1.0,
        jammer: 1.0,
        thrust: 1.0,
        refund: 0.0,
        ghost: 0.0,
        bounty: 2,
    },
    Car {
        picture: "grid_aegis.png",
        name: "Aegis-X",
        perk: "Shield at half the cost",
        snap: 250.0,
        shield: 0.5,
        jammer: 1.0,
        thrust: 1.0,
        refund: 15.0,
        ghost: 0.0,
        bounty: 2,
    },
    Car {
        picture: "grid_spectre.png",
        name: "Spectre-9",
        perk: "The Jammer makes it a ghost",
        snap: 310.0,
        shield: 1.0,
        jammer: 0.75,
        thrust: 1.0,
        refund: 0.0,
        ghost: 0.65,
        bounty: 2,
    },
    Car {
        picture: "grid_hyperion.png",
        name: "Hyperion-V",
        perk: "Three times the bounty in Thrust",
        snap: 340.0,
        shield: 0.8,
        jammer: 0.85,
        thrust: 0.7,
        refund: 10.0,
        ghost: 0.3,
        bounty: 3,
    },
];

pub static STAGES: [Stage; 4] = [
    Stage {
        name: "Neon Suburbs",
        from: 0.0,
        rail: 0xFF00_E5FF,
        sky: 0xFF08_0D1F,
        speed: 145.0,
        every: 1.48,
        wave: 1,
        police: 0.3,
        drones: 0.0,
        gates: &[
            gate(1.7, Gives::Energy, 0, Scene::Villas),
            gate(3.4, Gives::Bonus, 400, Scene::Hood),
            gate(5.1, Gives::Stage, 250, Scene::Docks),
        ],
    },
    Stage {
        name: "Industrial Viaduct",
        from: 5.1,
        rail: 0xFFFF_B703,
        sky: 0xFF11_1622,
        speed: 185.0,
        every: 1.22,
        wave: 2,
        police: 0.35,
        drones: 0.28,
        gates: &[
            gate(7.2, Gives::Shield, 0, Scene::Foundry),
            gate(9.3, Gives::Stun, 500, Scene::Maglev),
            gate(11.4, Gives::Stage, 500, Scene::Plaza),
        ],
    },
    Stage {
        name: "Corporate Core",
        from: 11.4,
        rail: 0xFFFF_2A85,
        sky: 0xFF12_0820,
        speed: 230.0,
        every: 0.98,
        wave: 2,
        police: 0.45,
        drones: 0.45,
        gates: &[
            gate(14.0, Gives::Sweep, 0, Scene::Holo),
            gate(16.6, Gives::Bonus, 600, Scene::Citadel),
            gate(19.2, Gives::Stage, 750, Scene::Orbital),
        ],
    },
    Stage {
        name: "Overdrive Grid",
        from: 19.2,
        rail: 0xFFE0_FBFC,
        sky: 0xFF05_070E,
        speed: 275.0,
        every: 0.82,
        wave: 2,
        police: 0.5,
        drones: 0.55,
        gates: &[],
    },
];

/// The last stage never ends: a gate every so often, and always faster.
pub const ENDLESS_FROM: f32 = 22.3;
pub const ENDLESS_EVERY: f32 = 3.1;
pub const ENDLESS_FASTER: f32 = 8.0;
pub const ENDLESS_CREDITS: i32 = 800;
pub const ENDLESS_SCENES: [Scene; 3] = [Scene::Orbital, Scene::Tunnel, Scene::Core];

/// The glow of the car's lights, by paint.
pub const PAINTS: [Color; 5] = [
    0xFF00_E5FF,
    0xFFFF_2A55,
    0xFFFF_B703,
    0xFFFF_5CA8,
    0xFFE2_E8F0,
];
