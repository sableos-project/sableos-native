//! The four building sites of Scaffold, on a field 720 by 672. Heights are where
//! feet stand, and grow downwards.

pub const WIDTH: f32 = 720.0;
pub const HEIGHT: f32 = 672.0;
pub const GROUND: f32 = 628.0;
const SECOND: f32 = 500.0;
const THIRD: f32 = 372.0;
const FOURTH: f32 = 244.0;
const TOP: f32 = 116.0;

/// What Clunk throws.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    Pipe,
    Cart,
    Spool,
    Brick,
}
use Kind::{Brick, Cart, Pipe, Spool};

impl Kind {
    /// How wide and high it is where it hurts.
    pub fn size(self) -> (f32, f32) {
        match self {
            Pipe => (22.0, 22.0),
            Cart => (36.0, 20.0),
            Spool => (24.0, 24.0),
            Brick => (20.0, 11.0),
        }
    }
}

/// Somewhere to stand. Things roll along it to the left (-1), the right (1) or
/// as they were thrown (0). A stair stops whoever walks into its side.
#[derive(Clone, Copy)]
pub struct Floor {
    pub from: f32,
    pub to: f32,
    pub y: f32,
    pub flow: f32,
    pub stair: bool,
}

const fn floor(from: f32, to: f32, y: f32, flow: f32) -> Floor {
    Floor {
        from,
        to,
        y,
        flow,
        stair: false,
    }
}
const fn stair(from: f32, to: f32, y: f32, flow: f32) -> Floor {
    Floor {
        from,
        to,
        y,
        flow,
        stair: true,
    }
}

/// A hoist that stops at each height in turn and back.
pub struct Lift {
    pub from: f32,
    pub to: f32,
    pub stops: &'static [f32],
    pub speed: f32,
    pub wait: f32,
}

pub type Spot = (f32, f32);

pub struct Level {
    pub name: &'static str,
    pub concrete: bool,
    pub floors: &'static [Floor],
    /// Where along, and from which height down to which.
    pub ladders: &'static [(f32, f32, f32)],
    pub lifts: &'static [Lift],
    pub bolts: &'static [Spot],
    pub hats: &'static [Spot],
    pub start: Spot,
    pub juno: Spot,
    pub clunk: Spot,
    pub flipped: bool,
    /// What, from where, and which way.
    pub throws: &'static [(Kind, f32, f32, f32)],
    pub every: f32,
    pub speed: f32,
    pub bonus: i32,
    /// The wrecking ball swings here.
    pub ball: bool,
}

impl Level {
    /// What a deck or a stair stands on: the next floor down.
    pub fn under(&self, f: &Floor) -> f32 {
        let mid = (f.from + f.to) / 2.0;
        let below = |o: &&Floor| (o.from..=o.to).contains(&mid) && o.y > f.y + 20.0;
        let below = self.floors.iter().filter(below);
        below.map(|o| o.y).fold(GROUND, f32::min)
    }
}

pub static LEVELS: [Level; 4] = [
    Level {
        name: "Groundworks",
        concrete: false,
        floors: &[
            floor(0.0, WIDTH, GROUND, 1.0),
            floor(70.0, WIDTH, SECOND, -1.0),
            floor(0.0, 650.0, THIRD, 1.0),
            floor(70.0, WIDTH, FOURTH, -1.0),
            floor(190.0, 520.0, TOP, 0.0),
        ],
        ladders: &[
            (560.0, SECOND, GROUND),
            (130.0, THIRD, SECOND),
            (540.0, FOURTH, THIRD),
            (300.0, TOP, FOURTH),
        ],
        lifts: &[],
        bolts: &[
            (250.0, 480.0),
            (290.0, 480.0),
            (400.0, 352.0),
            (440.0, 352.0),
            (200.0, 224.0),
            (240.0, 224.0),
            (610.0, 224.0),
            (400.0, 96.0),
        ],
        hats: &[(300.0, THIRD)],
        start: (470.0, GROUND),
        juno: (470.0, TOP),
        clunk: (240.0, TOP),
        flipped: true,
        throws: &[(Pipe, 185.0, 100.0, -1.0), (Pipe, 185.0, 100.0, 1.0)],
        every: 3.0,
        speed: 80.0,
        bonus: 4000,
        ball: false,
    },
    Level {
        name: "Scaffold Tower",
        concrete: false,
        floors: &[
            floor(0.0, WIDTH, GROUND, -1.0),
            floor(40.0, 300.0, SECOND, -1.0),
            floor(420.0, 700.0, SECOND, -1.0),
            floor(0.0, 260.0, THIRD, 1.0),
            floor(360.0, WIDTH, THIRD, -1.0),
            floor(120.0, 600.0, FOURTH, 1.0),
            floor(220.0, 500.0, TOP, 0.0),
        ],
        ladders: &[
            (100.0, SECOND, GROUND),
            (610.0, SECOND, GROUND),
            (220.0, THIRD, SECOND),
            (640.0, THIRD, SECOND),
            (150.0, FOURTH, THIRD),
            (520.0, FOURTH, THIRD),
            (420.0, TOP, FOURTH),
        ],
        lifts: &[Lift {
            from: 300.0,
            to: 360.0,
            stops: &[GROUND, SECOND, THIRD, FOURTH],
            speed: 70.0,
            wait: 1.0,
        }],
        bolts: &[
            (80.0, 480.0),
            (120.0, 480.0),
            (480.0, 480.0),
            (520.0, 480.0),
            (60.0, 352.0),
            (420.0, 352.0),
            (680.0, 352.0),
            (200.0, 224.0),
            (470.0, 224.0),
            (340.0, 96.0),
        ],
        hats: &[(260.0, FOURTH)],
        start: (200.0, GROUND),
        juno: (270.0, TOP),
        clunk: (470.0, TOP),
        flipped: false,
        throws: &[(Cart, 510.0, 100.0, 1.0), (Cart, 510.0, 100.0, -1.0)],
        every: 2.4,
        speed: 110.0,
        bonus: 5000,
        ball: false,
    },
    Level {
        name: "Concrete Frame",
        concrete: true,
        floors: &[
            floor(0.0, WIDTH, GROUND, -1.0),
            stair(100.0, 140.0, 585.0, -1.0),
            stair(140.0, 180.0, 542.0, -1.0),
            floor(0.0, 100.0, SECOND, -1.0),
            floor(180.0, WIDTH, SECOND, -1.0),
            stair(300.0, 340.0, 457.0, -1.0),
            stair(340.0, 380.0, 414.0, -1.0),
            floor(0.0, 300.0, THIRD, -1.0),
            floor(380.0, WIDTH, THIRD, -1.0),
            stair(500.0, 540.0, 329.0, -1.0),
            stair(540.0, 580.0, 286.0, -1.0),
            floor(0.0, 500.0, FOURTH, 1.0),
            floor(580.0, WIDTH, FOURTH, -1.0),
            floor(0.0, 340.0, TOP, 0.0),
            floor(590.0, WIDTH, TOP, 0.0),
        ],
        ladders: &[],
        lifts: &[Lift {
            from: 620.0,
            to: 700.0,
            stops: &[FOURTH, TOP],
            speed: 60.0,
            wait: 1.5,
        }],
        bolts: &[
            (60.0, 608.0),
            (230.0, 480.0),
            (270.0, 480.0),
            (450.0, 480.0),
            (500.0, 480.0),
            (360.0, 394.0),
            (420.0, 352.0),
            (470.0, 352.0),
            (660.0, 352.0),
            (560.0, 266.0),
            (610.0, 224.0),
            (660.0, 224.0),
        ],
        hats: &[(400.0, SECOND)],
        start: (40.0, GROUND),
        juno: (670.0, TOP),
        clunk: (80.0, TOP),
        flipped: false,
        throws: &[(Spool, 350.0, 100.0, 1.0)],
        every: 2.2,
        speed: 100.0,
        bonus: 6000,
        ball: false,
    },
    Level {
        name: "Crane Top",
        concrete: false,
        floors: &[
            floor(0.0, WIDTH, GROUND, 1.0),
            floor(60.0, 400.0, SECOND, -1.0),
            floor(320.0, WIDTH, THIRD, -1.0),
            floor(200.0, 700.0, FOURTH, 0.0),
            floor(60.0, 400.0, TOP, 0.0),
        ],
        ladders: &[
            (140.0, SECOND, GROUND),
            (360.0, THIRD, SECOND),
            (620.0, FOURTH, THIRD),
            (240.0, TOP, FOURTH),
        ],
        lifts: &[],
        bolts: &[
            (100.0, 480.0),
            (200.0, 480.0),
            (300.0, 480.0),
            (540.0, 352.0),
            (580.0, 352.0),
            (660.0, 352.0),
            (260.0, 224.0),
            (320.0, 224.0),
            (500.0, 224.0),
            (660.0, 224.0),
            (160.0, 96.0),
            (230.0, 96.0),
            (300.0, 96.0),
            (300.0, 608.0),
        ],
        hats: &[(420.0, THIRD)],
        start: (60.0, GROUND),
        juno: (110.0, TOP),
        clunk: (350.0, TOP),
        flipped: false,
        throws: &[
            (Pipe, 410.0, 100.0, -1.0),
            (Brick, 450.0, 70.0, 0.0),
            (Spool, 410.0, 100.0, 1.0),
            (Cart, 410.0, 100.0, -1.0),
            (Brick, 520.0, 70.0, 0.0),
            (Pipe, 410.0, 100.0, 1.0),
        ],
        every: 2.0,
        speed: 120.0,
        bonus: 8000,
        ball: true,
    },
];
