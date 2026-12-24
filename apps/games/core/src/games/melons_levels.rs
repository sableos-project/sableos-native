//! The 36 levels of Bitter Melons, nine to a world. The stage is 100 m wide with
//! the ground at 0, and every place is the middle of a thing, in metres, y up.
//! Slop and batteries are set down on whatever is under them, so their heights
//! only say which floor they are on.

pub const STAGE: f32 = 100.0;
pub const PER_WORLD: usize = 9;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Material {
    Glass,
    Wood,
    Stone,
    Steel,
}
use Material::{Glass, Steel, Stone, Wood};

impl Material {
    pub fn strength(self) -> f32 {
        match self {
            Glass => 15.0,
            Wood => 40.0,
            Stone => 120.0,
            Steel => 200.0,
        }
    }
    pub fn density(self) -> f32 {
        match self {
            Glass => 0.6,
            Wood => 0.5,
            Stone => 2.0,
            Steel => 3.0,
        }
    }
    /// How much of a hit it feels.
    pub fn feels(self) -> f32 {
        match self {
            Glass | Wood => 1.0,
            Stone => 0.7,
            Steel => 0.5,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Melon {
    /// Bursts into three seeds.
    Bitter,
    /// Splits into three smaller ones.
    Split,
    /// Slams straight down.
    Heavy,
    /// Bursts in a wave of juice, by itself when it hits hard.
    Overripe,
}
use Melon::{Bitter, Heavy, Overripe, Split};

impl Melon {
    pub fn r(self) -> f32 {
        match self {
            Bitter | Split => 0.9,
            Heavy => 1.0,
            Overripe => 0.95,
        }
    }
    pub fn density(self) -> f32 {
        if self == Heavy {
            8.0
        } else {
            3.0
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            Bitter => "Bitter Melon",
            Split => "Split Cantaloupe",
            Heavy => "Heavy Honeydew",
            Overripe => "Overripe Melon",
        }
    }
    /// What Space does while it flies.
    pub fn does(self) -> &'static str {
        match self {
            Bitter | Overripe => "Space bursts",
            Split => "Space splits",
            Heavy => "Space slams",
        }
    }
}

/// Who is in there: the AI slop.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Slop {
    App,
    Bot,
    /// Round and golden; while its debris falls, blocks count double.
    Ad,
    Prompt,
}
use Slop::{Ad, App, Bot, Prompt};

impl Slop {
    pub fn points(self) -> i32 {
        match self {
            App => 50,
            Bot => 100,
            Ad => 300,
            Prompt => 150,
        }
    }
    pub fn strength(self) -> f32 {
        match self {
            App => 18.0,
            Bot => 40.0,
            Ad => 60.0,
            Prompt => 70.0,
        }
    }
    pub fn size(self) -> (f32, f32) {
        match self {
            App => (2.0, 2.0),
            Bot | Ad => (2.4, 2.4),
            Prompt => (2.4, 2.2),
        }
    }
}

#[derive(Clone, Copy)]
pub struct Block {
    pub of: Material,
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
    /// Bolted in place: it never moves or breaks.
    pub fixed: bool,
}

const fn block(of: Material, x: f32, y: f32, w: f32, h: f32) -> Block {
    Block {
        of,
        x,
        y,
        w,
        h,
        fixed: false,
    }
}
const fn fixed(of: Material, x: f32, y: f32, w: f32, h: f32) -> Block {
    Block {
        of,
        x,
        y,
        w,
        h,
        fixed: true,
    }
}

pub struct Battery {
    pub x: f32,
    pub y: f32,
    pub reach: f32,
    pub damage: f32,
}

/// A springy plate that throws a melon back harder than it came.
pub struct Banner {
    pub x: f32,
    pub y: f32,
    pub degrees: f32,
    pub w: f32,
}

/// Lifts melons over it, this hard and this high.
pub struct Fan {
    pub x: f32,
    pub high: f32,
    pub lift: f32,
}

/// Hangs on cables, and falls heavier than it was.
pub struct Beam {
    pub x: f32,
    pub y: f32,
    pub cables: f32,
    pub heavier: f32,
}

/// Holds what stands on it until its thrusters break.
pub struct Drone {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub thrusters: f32,
}

/// A ring that only melons hit, with a gap that turns, in degrees and degrees a
/// second. Without `hp` it never breaks.
pub struct Shield {
    pub x: f32,
    pub y: f32,
    pub r: f32,
    pub gap: f32,
    pub turn: f32,
    pub hp: f32,
}

pub struct Level {
    pub name: &'static str,
    pub lesson: &'static str,
    /// How fast a melon leaves at full power.
    pub speed: f32,
    pub queue: &'static [Melon],
    pub blocks: &'static [Block],
    pub slop: &'static [(Slop, f32, f32)],
    pub batteries: &'static [Battery],
    pub banners: &'static [Banner],
    pub fans: &'static [Fan],
    pub beams: &'static [Beam],
    pub drones: &'static [Drone],
    pub shields: &'static [Shield],
    /// The score for one, two and three seeds.
    pub seeds: [i32; 3],
}

impl Level {
    /// From where to where the building stands.
    pub fn fort(&self) -> (f32, f32) {
        let blocks = self
            .blocks
            .iter()
            .map(|b| (b.x - b.w / 2.0, b.x + b.w / 2.0));
        let slop = self.slop.iter().map(|s| (s.1, s.1));
        blocks.chain(slop).fold((STAGE, 0.0), |all, one| {
            (all.0.min(one.0), all.1.max(one.1))
        })
    }
}

pub const WORLDS: [(&str, &str); 4] = [
    (
        "Prompt Valley",
        "Sunny hills, wood, glass and stone. Learn to aim.",
    ),
    (
        "Slop Mall",
        "Neon shops, bouncy banners and the Split Cantaloupe.",
    ),
    (
        "Server Foundry",
        "Steel, fans, hanging beams and the Heavy Honeydew.",
    ),
    ("Storm Citadel", "Firewalls, drones and the Overripe Melon."),
];

const PLAIN: Level = Level {
    name: "",
    lesson: "",
    speed: 35.0,
    queue: &[],
    blocks: &[],
    slop: &[],
    batteries: &[],
    banners: &[],
    fans: &[],
    beams: &[],
    drones: &[],
    shields: &[],
    seeds: [0; 3],
};

pub static LEVELS: [Level; 36] = [
    Level {
        name: "First Prompt",
        lesson: "Up and down aim, left and right set the power.",
        speed: 32.0,
        queue: &[Bitter, Bitter, Bitter],
        blocks: &[
            block(Wood, 63.0, 4.0, 1.2, 8.0),
            block(Wood, 69.0, 4.0, 1.2, 8.0),
            block(Wood, 66.0, 8.5, 8.0, 1.0),
        ],
        slop: &[(App, 66.0, 10.2), (App, 66.0, 12.6)],
        seeds: [200, 800, 1200],
        ..PLAIN
    },
    Level {
        name: "Glass House",
        lesson: "Press Space in the air for a Seed Burst.",
        speed: 32.0,
        queue: &[Bitter, Bitter, Bitter],
        blocks: &[
            block(Glass, 63.0, 2.5, 0.8, 5.0),
            block(Glass, 70.0, 2.5, 0.8, 5.0),
            block(Glass, 77.0, 2.5, 0.8, 5.0),
            block(Glass, 70.0, 5.4, 16.0, 0.8),
        ],
        slop: &[(App, 60.5, 1.5), (App, 66.5, 1.5), (App, 73.5, 1.5)],
        seeds: [300, 1000, 1450],
        ..PLAIN
    },
    Level {
        name: "Domino Stack",
        lesson: "Lob high over the wall. Tab looks ahead.",
        speed: 34.0,
        queue: &[Bitter, Bitter, Bitter, Bitter],
        blocks: &[
            fixed(Stone, 52.0, 5.0, 2.5, 10.0),
            block(Wood, 62.0, 4.5, 1.2, 9.0),
            block(Wood, 68.0, 4.5, 1.2, 9.0),
            block(Wood, 74.0, 4.5, 1.2, 9.0),
        ],
        slop: &[(App, 62.0, 10.2), (App, 68.0, 10.2), (App, 74.0, 10.2)],
        seeds: [400, 1300, 1900],
        ..PLAIN
    },
    Level {
        name: "Overheated",
        lesson: "Hit the red battery to set off a blast.",
        speed: 34.0,
        queue: &[Bitter, Bitter, Bitter],
        blocks: &[
            block(Stone, 62.0, 3.0, 1.5, 6.0),
            block(Stone, 74.0, 3.0, 1.5, 6.0),
            block(Wood, 68.0, 6.5, 15.0, 1.0),
        ],
        slop: &[(App, 64.5, 8.5), (Bot, 68.0, 8.5), (App, 71.5, 8.5)],
        seeds: [500, 1250, 1650],
        batteries: &[Battery {
            x: 68.0,
            y: 2.5,
            reach: 6.0,
            damage: 140.0,
        }],
        ..PLAIN
    },
    Level {
        name: "The Prompt Tower",
        lesson: "Weaken the tower, then crush the gold Ad-Slop.",
        speed: 34.0,
        queue: &[Bitter, Bitter, Bitter, Bitter],
        blocks: &[
            block(Glass, 56.6, 1.6, 0.4, 3.2),
            block(Glass, 59.4, 1.6, 0.4, 3.2),
            block(Glass, 58.0, 3.4, 3.6, 0.4),
            block(Stone, 72.0, 4.0, 1.5, 8.0),
            block(Stone, 82.0, 4.0, 1.5, 8.0),
            block(Wood, 77.0, 8.5, 12.0, 1.0),
            block(Wood, 72.6, 11.25, 0.8, 4.5),
            block(Wood, 81.4, 11.25, 0.8, 4.5),
            block(Wood, 77.0, 14.0, 10.0, 1.0),
        ],
        slop: &[
            (App, 58.0, 6.2),
            (App, 74.5, 10.2),
            (App, 79.5, 10.2),
            (Bot, 74.5, 2.0),
            (Bot, 79.5, 2.0),
            (Ad, 77.0, 11.2),
        ],
        seeds: [900, 1800, 2400],
        batteries: &[Battery {
            x: 58.0,
            y: 1.5,
            reach: 6.0,
            damage: 140.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Hallucination Bridge",
        lesson: "Drop the bridge on the bot below it.",
        speed: 34.0,
        queue: &[Bitter, Bitter, Bitter],
        blocks: &[
            fixed(Stone, 58.0, 4.0, 2.0, 8.0),
            fixed(Stone, 80.0, 4.0, 2.0, 8.0),
            block(Wood, 69.0, 8.5, 22.0, 1.0),
            block(Glass, 69.0, 9.5, 18.0, 0.8),
        ],
        slop: &[(App, 63.0, 11.0), (App, 75.0, 11.0), (Bot, 69.0, 2.0)],
        seeds: [450, 1150, 1550],
        ..PLAIN
    },
    Level {
        name: "Token Limit",
        lesson: "Two melons. Thread the window slit.",
        speed: 35.0,
        queue: &[Bitter, Bitter],
        blocks: &[
            fixed(Stone, 62.0, 2.8, 2.0, 5.6),
            fixed(Stone, 62.0, 11.5, 2.0, 7.0),
            fixed(Stone, 70.0, 15.5, 18.0, 1.5),
            fixed(Stone, 78.0, 8.0, 2.0, 16.0),
        ],
        slop: &[(Bot, 74.5, 3.0), (Bot, 74.5, 7.0)],
        seeds: [400, 850, 1100],
        batteries: &[Battery {
            x: 69.5,
            y: 7.0,
            reach: 7.5,
            damage: 170.0,
        }],
        ..PLAIN
    },
    Level {
        name: "The Clone Farm",
        lesson: "Time your Seed Burst over the terraces.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Bitter],
        blocks: &[
            fixed(Stone, 56.0, 1.0, 8.0, 2.0),
            fixed(Stone, 68.0, 3.0, 8.0, 6.0),
            fixed(Stone, 80.5, 5.0, 9.0, 10.0),
            block(Glass, 53.2, 4.0, 0.4, 4.0),
            block(Glass, 58.8, 4.0, 0.4, 4.0),
            block(Glass, 56.0, 6.2, 6.0, 0.4),
            block(Glass, 65.2, 8.0, 0.4, 4.0),
            block(Glass, 70.8, 8.0, 0.4, 4.0),
            block(Glass, 68.0, 10.2, 6.0, 0.4),
            block(Glass, 77.2, 12.0, 0.4, 4.0),
            block(Glass, 84.4, 12.0, 0.4, 4.0),
            block(Glass, 80.8, 14.2, 7.6, 0.4),
        ],
        slop: &[
            (App, 56.0, 3.5),
            (App, 68.0, 7.5),
            (App, 79.4, 11.5),
            (Bot, 82.2, 11.5),
        ],
        seeds: [700, 1500, 2050],
        ..PLAIN
    },
    Level {
        name: "The Vibe-Coder's Shed",
        lesson: "The boss barn: blast the floor, then the attic.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Bitter, Bitter],
        blocks: &[
            block(Stone, 58.0, 3.5, 1.5, 7.0),
            block(Stone, 71.0, 3.5, 1.5, 7.0),
            block(Stone, 84.0, 3.5, 1.5, 7.0),
            block(Wood, 71.0, 7.5, 28.0, 1.2),
            block(Glass, 68.0, 11.05, 0.6, 5.9),
            block(Glass, 74.0, 11.05, 0.6, 5.9),
            block(Glass, 71.0, 14.5, 14.0, 1.0),
        ],
        slop: &[
            (App, 61.5, 9.2),
            (App, 71.0, 9.2),
            (App, 80.5, 9.2),
            (Bot, 65.0, 9.2),
            (Bot, 77.0, 9.2),
            (Ad, 71.0, 12.2),
        ],
        seeds: [1200, 2300, 3100],
        batteries: &[
            Battery {
                x: 64.5,
                y: 2.0,
                reach: 6.5,
                damage: 150.0,
            },
            Battery {
                x: 77.5,
                y: 2.0,
                reach: 6.5,
                damage: 150.0,
            },
        ],
        ..PLAIN
    },
    Level {
        name: "Pop-Up Ads",
        lesson: "Bounce off the gold AD banner to vault in.",
        speed: 34.0,
        queue: &[Bitter, Bitter, Bitter],
        blocks: &[
            block(Glass, 67.0, 5.0, 1.0, 10.0),
            block(Glass, 75.0, 5.0, 1.0, 10.0),
            block(Glass, 71.0, 10.4, 9.0, 0.8),
        ],
        slop: &[(App, 71.0, 3.0), (App, 71.0, 6.0), (Bot, 71.0, 9.0)],
        seeds: [450, 1150, 1550],
        banners: &[Banner {
            x: 48.0,
            y: 2.0,
            degrees: 20.0,
            w: 7.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Triple Split",
        lesson: "Press Space in the air to split the Cantaloupe in three.",
        speed: 34.0,
        queue: &[Split, Split, Bitter],
        blocks: &[
            block(Glass, 54.7, 2.3, 0.4, 4.6),
            block(Glass, 61.3, 2.3, 0.4, 4.6),
            block(Glass, 58.0, 4.8, 7.0, 0.4),
            block(Glass, 64.7, 2.3, 0.4, 4.6),
            block(Glass, 71.3, 2.3, 0.4, 4.6),
            block(Glass, 68.0, 4.8, 7.0, 0.4),
            block(Glass, 74.7, 2.3, 0.4, 4.6),
            block(Glass, 81.3, 2.3, 0.4, 4.6),
            block(Glass, 78.0, 4.8, 7.0, 0.4),
        ],
        slop: &[(App, 58.0, 2.0), (App, 78.0, 2.0), (Bot, 68.0, 2.0)],
        seeds: [500, 1200, 1600],
        ..PLAIN
    },
    Level {
        name: "Paywall Atrium",
        lesson: "Bank off the wall banner, or set off the battery.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Split],
        blocks: &[
            fixed(Stone, 69.0, 12.0, 16.0, 2.0),
            block(Glass, 63.0, 3.0, 1.0, 6.0),
        ],
        slop: &[(Bot, 66.5, 2.0), (Bot, 72.5, 2.0)],
        seeds: [550, 1400, 1950],
        batteries: &[Battery {
            x: 69.5,
            y: 2.0,
            reach: 6.0,
            damage: 140.0,
        }],
        banners: &[Banner {
            x: 82.0,
            y: 6.0,
            degrees: 90.0,
            w: 8.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Review Bombed",
        lesson: "Topple the tall tower onto the glass case.",
        speed: 35.0,
        queue: &[Split, Split, Bitter, Bitter],
        blocks: &[
            block(Wood, 64.0, 8.0, 1.2, 16.0),
            block(Glass, 68.5, 8.0, 1.0, 16.0),
            block(Glass, 75.7, 2.3, 0.4, 4.6),
            block(Glass, 80.3, 2.3, 0.4, 4.6),
            block(Glass, 78.0, 4.8, 5.0, 0.4),
        ],
        slop: &[
            (App, 66.2, 14.0),
            (App, 66.2, 11.0),
            (Bot, 66.2, 8.0),
            (Bot, 66.2, 5.0),
            (Bot, 78.0, 2.0),
        ],
        seeds: [650, 1600, 2200],
        batteries: &[Battery {
            x: 66.2,
            y: 2.0,
            reach: 6.5,
            damage: 150.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Flash Sale",
        lesson: "Break the gold Ad-Slop: blocks then score double.",
        speed: 35.0,
        queue: &[Split, Split, Bitter, Bitter],
        blocks: &[
            fixed(Stone, 62.0, 6.75, 2.0, 13.5),
            block(Glass, 78.0, 6.75, 1.0, 13.5),
            block(Glass, 70.0, 14.0, 18.0, 1.0),
        ],
        slop: &[
            (App, 65.0, 15.5),
            (App, 75.0, 15.5),
            (Bot, 68.0, 2.0),
            (Bot, 76.0, 2.0),
            (Ad, 70.0, 16.0),
        ],
        seeds: [1000, 1950, 2600],
        batteries: &[Battery {
            x: 72.0,
            y: 2.0,
            reach: 6.0,
            damage: 140.0,
        }],
        banners: &[Banner {
            x: 52.0,
            y: 2.0,
            degrees: 25.0,
            w: 7.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Pinball Promo",
        lesson: "Ricochet off the banners down onto the battery.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter],
        blocks: &[
            fixed(Stone, 75.0, 13.75, 14.0, 1.5),
            fixed(Stone, 82.0, 6.5, 1.5, 13.0),
            block(Glass, 68.5, 4.0, 1.0, 8.0),
        ],
        slop: &[(Bot, 74.0, 2.0), (Bot, 79.0, 2.0)],
        seeds: [550, 1250, 1650],
        batteries: &[Battery {
            x: 76.5,
            y: 2.0,
            reach: 6.5,
            damage: 150.0,
        }],
        banners: &[
            Banner {
                x: 48.0,
                y: 18.0,
                degrees: -35.0,
                w: 7.0,
            },
            Banner {
                x: 56.0,
                y: 4.0,
                degrees: 40.0,
                w: 7.0,
            },
        ],
        ..PLAIN
    },
    Level {
        name: "Free Trial Trap",
        lesson: "Shred the glass skylights from above.",
        speed: 35.0,
        queue: &[Split, Split, Bitter, Bitter],
        blocks: &[
            fixed(Stone, 50.0, 3.5, 2.0, 7.0),
            fixed(Stone, 62.0, 3.5, 2.0, 7.0),
            fixed(Stone, 74.0, 3.5, 2.0, 7.0),
            fixed(Stone, 86.0, 3.5, 2.0, 7.0),
            block(Glass, 56.0, 7.4, 12.6, 0.8),
            block(Glass, 68.0, 7.4, 12.6, 0.8),
            block(Glass, 80.0, 7.4, 12.6, 0.8),
        ],
        slop: &[
            (App, 56.0, 2.0),
            (App, 68.0, 2.0),
            (App, 80.0, 2.0),
            (Bot, 58.0, 2.0),
            (Bot, 82.0, 2.0),
        ],
        seeds: [700, 1550, 2150],
        ..PLAIN
    },
    Level {
        name: "Subscription Wall",
        lesson: "Dive off the ceiling banner behind the wall.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Split],
        blocks: &[
            fixed(Stone, 56.0, 8.0, 2.5, 16.0),
            block(Glass, 64.4, 3.3, 0.8, 6.6),
            block(Glass, 79.6, 3.3, 0.8, 6.6),
            block(Glass, 72.0, 7.0, 16.0, 0.8),
        ],
        slop: &[(App, 76.0, 2.0), (Bot, 66.5, 2.0), (Bot, 73.5, 2.0)],
        seeds: [650, 1500, 2100],
        batteries: &[Battery {
            x: 70.0,
            y: 2.0,
            reach: 6.5,
            damage: 150.0,
        }],
        banners: &[Banner {
            x: 60.0,
            y: 24.0,
            degrees: 180.0,
            w: 9.0,
        }],
        ..PLAIN
    },
    Level {
        name: "The Mega-Mall",
        lesson: "The mall boss: blast the ground floor, then the top.",
        speed: 35.0,
        queue: &[Split, Split, Bitter, Bitter, Bitter],
        blocks: &[
            block(Stone, 60.0, 3.5, 1.5, 7.0),
            block(Stone, 72.0, 3.5, 1.5, 7.0),
            block(Stone, 84.0, 3.5, 1.5, 7.0),
            block(Glass, 72.0, 7.5, 26.0, 1.0),
            block(Glass, 65.4, 11.25, 0.6, 6.5),
            block(Glass, 78.6, 11.25, 0.6, 6.5),
            block(Glass, 72.0, 15.0, 14.0, 1.0),
        ],
        slop: &[
            (App, 64.0, 9.2),
            (App, 80.0, 9.2),
            (Bot, 67.0, 9.2),
            (Bot, 72.0, 9.2),
            (Bot, 77.0, 9.2),
            (Ad, 72.0, 12.2),
        ],
        seeds: [1400, 2600, 3400],
        batteries: &[
            Battery {
                x: 66.0,
                y: 2.0,
                reach: 6.5,
                damage: 150.0,
            },
            Battery {
                x: 78.0,
                y: 2.0,
                reach: 6.5,
                damage: 150.0,
            },
        ],
        banners: &[Banner {
            x: 50.0,
            y: 2.0,
            degrees: 20.0,
            w: 7.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Heavy Slam",
        lesson: "The Honeydew is heavy: press Space to slam it down.",
        speed: 35.0,
        queue: &[Heavy, Heavy, Bitter],
        blocks: &[
            block(Steel, 62.0, 3.5, 1.5, 7.0),
            block(Steel, 74.0, 3.5, 1.5, 7.0),
            block(Steel, 68.0, 7.6, 14.0, 1.2),
        ],
        slop: &[(Prompt, 65.5, 2.2), (Prompt, 70.5, 2.2), (Bot, 68.0, 2.0)],
        seeds: [650, 1400, 1850],
        ..PLAIN
    },
    Level {
        name: "Cooling Updraft",
        lesson: "Fly through the fan's updraft to clear the wall.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Heavy],
        blocks: &[
            fixed(Steel, 56.0, 9.0, 2.5, 18.0),
            block(Wood, 65.6, 3.25, 1.2, 6.5),
            block(Wood, 78.4, 3.25, 1.2, 6.5),
            block(Wood, 72.0, 7.0, 14.0, 1.0),
        ],
        slop: &[
            (Prompt, 68.0, 2.2),
            (Prompt, 76.0, 2.2),
            (Bot, 69.0, 8.8),
            (Bot, 75.0, 8.8),
        ],
        seeds: [750, 1650, 2250],
        fans: &[Fan {
            x: 46.0,
            high: 26.0,
            lift: 16.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Cable Snap",
        lesson: "Hit a hanging beam's cables to drop it.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter],
        blocks: &[
            block(Wood, 66.0, 3.0, 1.2, 6.0),
            block(Wood, 78.0, 3.0, 1.2, 6.0),
        ],
        slop: &[
            (Prompt, 69.0, 2.2),
            (Prompt, 75.0, 2.2),
            (App, 69.0, 4.8),
            (App, 75.0, 4.8),
        ],
        seeds: [700, 1550, 2100],
        batteries: &[Battery {
            x: 72.0,
            y: 2.0,
            reach: 6.5,
            damage: 150.0,
        }],
        beams: &[
            Beam {
                x: 68.0,
                y: 24.0,
                cables: 10.0,
                heavier: 2.0,
            },
            Beam {
                x: 76.0,
                y: 24.0,
                cables: 10.0,
                heavier: 2.0,
            },
        ],
        ..PLAIN
    },
    Level {
        name: "Thermal Throttle",
        lesson: "Ride the fan, then slam down through the racks.",
        speed: 35.0,
        queue: &[Heavy, Heavy, Bitter, Bitter],
        blocks: &[
            block(Steel, 67.6, 3.2, 0.8, 6.4),
            block(Steel, 78.4, 3.2, 0.8, 6.4),
            block(Steel, 73.0, 7.0, 12.0, 1.2),
            block(Steel, 67.6, 10.5, 0.8, 5.8),
            block(Steel, 78.4, 10.5, 0.8, 5.8),
            block(Steel, 73.0, 14.0, 12.0, 1.2),
        ],
        slop: &[(Prompt, 70.0, 9.0), (Prompt, 76.0, 9.0), (Bot, 76.0, 2.0)],
        seeds: [800, 1750, 2350],
        batteries: &[Battery {
            x: 70.0,
            y: 2.0,
            reach: 6.5,
            damage: 160.0,
        }],
        fans: &[Fan {
            x: 50.0,
            high: 26.0,
            lift: 16.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Overclocked Rack",
        lesson: "Drop the beam on the glass, then crack the rack.",
        speed: 35.0,
        queue: &[Heavy, Heavy, Split, Bitter, Bitter],
        blocks: &[
            block(Glass, 54.2, 3.3, 0.4, 6.6),
            block(Glass, 61.8, 3.3, 0.4, 6.6),
            block(Glass, 58.0, 6.8, 8.0, 0.4),
            block(Steel, 74.0, 5.0, 1.5, 10.0),
            block(Steel, 86.0, 5.0, 1.5, 10.0),
            block(Steel, 80.0, 10.6, 14.0, 1.2),
        ],
        slop: &[
            (Bot, 56.0, 2.0),
            (Bot, 60.0, 2.0),
            (Prompt, 77.5, 2.2),
            (Prompt, 82.5, 2.2),
            (Ad, 80.0, 6.5),
        ],
        seeds: [1250, 2400, 3200],
        batteries: &[Battery {
            x: 80.0,
            y: 2.2,
            reach: 6.5,
            damage: 160.0,
        }],
        beams: &[Beam {
            x: 58.0,
            y: 22.0,
            cables: 10.0,
            heavier: 2.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Crosswind Corridor",
        lesson: "Two fans: ride them over both walls.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Heavy],
        blocks: &[
            fixed(Steel, 48.0, 7.0, 2.0, 14.0),
            fixed(Steel, 66.0, 7.0, 2.0, 14.0),
            block(Steel, 74.6, 3.95, 0.8, 7.9),
            block(Steel, 85.4, 3.95, 0.8, 7.9),
            block(Steel, 80.0, 8.5, 12.0, 1.2),
        ],
        slop: &[(Prompt, 77.5, 2.2), (Prompt, 82.5, 2.2), (Bot, 80.0, 5.2)],
        seeds: [800, 1750, 2350],
        batteries: &[Battery {
            x: 80.0,
            y: 2.2,
            reach: 6.5,
            damage: 150.0,
        }],
        fans: &[
            Fan {
                x: 38.0,
                high: 24.0,
                lift: 15.0,
            },
            Fan {
                x: 58.0,
                high: 24.0,
                lift: 15.0,
            },
        ],
        ..PLAIN
    },
    Level {
        name: "Suspended Load",
        lesson: "Snap the heavy beam onto the stacked racks.",
        speed: 35.0,
        queue: &[Heavy, Heavy, Bitter, Bitter],
        blocks: &[
            block(Steel, 64.4, 3.45, 0.8, 6.9),
            block(Steel, 77.6, 3.45, 0.8, 6.9),
            block(Steel, 71.0, 7.5, 14.0, 1.2),
            block(Steel, 64.4, 9.25, 0.8, 2.3),
            block(Steel, 77.6, 9.25, 0.8, 2.3),
            block(Steel, 71.0, 11.0, 14.0, 1.2),
        ],
        slop: &[
            (Prompt, 67.0, 2.2),
            (Prompt, 71.0, 2.2),
            (Prompt, 75.0, 2.2),
            (Bot, 68.5, 5.0),
            (Bot, 73.5, 5.0),
        ],
        seeds: [950, 1950, 2600],
        beams: &[Beam {
            x: 71.0,
            y: 20.0,
            cables: 15.0,
            heavier: 2.5,
        }],
        ..PLAIN
    },
    Level {
        name: "Data Center Maze",
        lesson: "Ride the fan into the corridor and drop in at the end.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Split],
        blocks: &[
            fixed(Steel, 70.0, 20.75, 28.0, 1.5),
            fixed(Steel, 68.0, 16.5, 22.0, 1.5),
            fixed(Steel, 83.0, 10.0, 2.0, 20.0),
        ],
        slop: &[
            (Prompt, 72.0, 2.2),
            (Prompt, 80.0, 2.2),
            (Prompt, 76.0, 5.0),
            (App, 73.0, 5.0),
            (App, 79.0, 5.0),
        ],
        seeds: [950, 1900, 2550],
        batteries: &[Battery {
            x: 76.0,
            y: 2.2,
            reach: 7.0,
            damage: 170.0,
        }],
        fans: &[Fan {
            x: 48.0,
            high: 25.0,
            lift: 16.0,
        }],
        ..PLAIN
    },
    Level {
        name: "The Mainframe",
        lesson: "The foundry boss: fans, beams and a gold Ad-Slop.",
        speed: 36.0,
        queue: &[Heavy, Heavy, Split, Bitter, Bitter],
        blocks: &[
            fixed(Steel, 56.0, 7.0, 2.0, 14.0),
            block(Steel, 68.0, 6.0, 1.5, 12.0),
            block(Steel, 84.0, 6.0, 1.5, 12.0),
            block(Steel, 76.0, 12.6, 18.0, 1.2),
        ],
        slop: &[
            (Prompt, 64.0, 2.2),
            (Prompt, 72.0, 2.2),
            (Prompt, 80.0, 2.2),
            (Bot, 64.0, 5.0),
            (Bot, 88.0, 2.0),
            (Ad, 76.0, 8.0),
        ],
        seeds: [1600, 2900, 3800],
        batteries: &[
            Battery {
                x: 72.0,
                y: 5.0,
                reach: 6.5,
                damage: 160.0,
            },
            Battery {
                x: 80.0,
                y: 5.0,
                reach: 6.5,
                damage: 160.0,
            },
        ],
        fans: &[Fan {
            x: 48.0,
            high: 26.0,
            lift: 16.0,
        }],
        beams: &[
            Beam {
                x: 66.0,
                y: 25.0,
                cables: 10.0,
                heavier: 2.0,
            },
            Beam {
                x: 84.0,
                y: 25.0,
                cables: 10.0,
                heavier: 2.0,
            },
        ],
        ..PLAIN
    },
    Level {
        name: "Juice Shockwave",
        lesson: "Break the firewall, then pop the Overripe Melon inside.",
        speed: 35.0,
        queue: &[Overripe, Overripe, Bitter],
        blocks: &[
            block(Steel, 64.0, 4.0, 1.5, 8.0),
            block(Steel, 78.0, 4.0, 1.5, 8.0),
            block(Steel, 71.0, 8.6, 15.0, 1.2),
        ],
        slop: &[(Prompt, 68.0, 2.2), (Prompt, 74.0, 2.2), (Ad, 71.0, 5.5)],
        seeds: [900, 1850, 2450],
        shields: &[Shield {
            x: 71.0,
            y: 4.5,
            r: 8.5,
            gap: 0.0,
            turn: 0.0,
            hp: 80.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Drone Drop",
        lesson: "Shoot out a drone's thrusters to bring it down.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Split],
        blocks: &[
            block(Steel, 58.6, 2.95, 0.8, 5.9),
            block(Steel, 79.4, 2.95, 0.8, 5.9),
            block(Steel, 69.0, 6.5, 22.0, 1.2),
        ],
        slop: &[
            (Prompt, 62.0, 19.5),
            (Prompt, 76.0, 19.5),
            (Bot, 65.0, 2.0),
            (Bot, 73.0, 2.0),
        ],
        seeds: [950, 1950, 2600],
        batteries: &[Battery {
            x: 69.0,
            y: 2.0,
            reach: 6.5,
            damage: 150.0,
        }],
        drones: &[
            Drone {
                x: 62.0,
                y: 18.0,
                w: 8.0,
                thrusters: 25.0,
            },
            Drone {
                x: 76.0,
                y: 18.0,
                w: 8.0,
                thrusters: 25.0,
            },
        ],
        ..PLAIN
    },
    Level {
        name: "Firewall Gap",
        lesson: "Time your shot through the turning gap.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Bitter, Overripe],
        blocks: &[
            block(Stone, 68.0, 5.0, 1.5, 10.0),
            block(Stone, 78.0, 5.0, 1.5, 10.0),
        ],
        slop: &[(Prompt, 71.0, 2.2), (Prompt, 75.5, 2.2), (Ad, 73.0, 6.5)],
        seeds: [1000, 2050, 2700],
        batteries: &[Battery {
            x: 73.0,
            y: 2.2,
            reach: 6.5,
            damage: 160.0,
        }],
        shields: &[Shield {
            x: 73.0,
            y: 5.5,
            r: 9.0,
            gap: 90.0,
            turn: 45.0,
            hp: 0.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Sky-High Slop",
        lesson: "Ride the fan up to the drone's tower.",
        speed: 35.0,
        queue: &[Overripe, Overripe, Heavy, Heavy],
        blocks: &[
            block(Steel, 68.0, 22.0, 1.0, 5.0),
            block(Steel, 78.0, 22.0, 1.0, 5.0),
            block(Steel, 73.0, 25.0, 11.0, 1.0),
        ],
        slop: &[
            (Prompt, 70.5, 21.0),
            (Prompt, 75.5, 21.0),
            (Bot, 70.0, 2.0),
            (Bot, 76.0, 2.0),
            (Ad, 73.0, 21.5),
        ],
        seeds: [1150, 2250, 2950],
        fans: &[Fan {
            x: 46.0,
            high: 28.0,
            lift: 16.5,
        }],
        drones: &[Drone {
            x: 73.0,
            y: 19.0,
            w: 12.0,
            thrusters: 25.0,
        }],
        ..PLAIN
    },
    Level {
        name: "The Token Gate",
        lesson: "Bounce past the drones and through the gate's gap.",
        speed: 35.0,
        queue: &[Split, Overripe, Overripe, Bitter, Bitter],
        blocks: &[
            block(Steel, 72.0, 5.0, 1.5, 10.0),
            block(Steel, 84.0, 5.0, 1.5, 10.0),
            block(Steel, 78.0, 10.6, 14.0, 1.2),
        ],
        slop: &[
            (Prompt, 75.0, 2.2),
            (Prompt, 81.0, 2.2),
            (Prompt, 78.0, 5.2),
            (Ad, 78.0, 8.0),
        ],
        seeds: [1400, 2650, 3500],
        batteries: &[Battery {
            x: 78.0,
            y: 2.2,
            reach: 6.5,
            damage: 160.0,
        }],
        banners: &[Banner {
            x: 52.0,
            y: 2.0,
            degrees: 20.0,
            w: 7.0,
        }],
        drones: &[
            Drone {
                x: 58.0,
                y: 16.0,
                w: 6.0,
                thrusters: 20.0,
            },
            Drone {
                x: 58.0,
                y: 9.0,
                w: 6.0,
                thrusters: 20.0,
            },
        ],
        shields: &[Shield {
            x: 78.0,
            y: 5.5,
            r: 9.5,
            gap: 90.0,
            turn: 45.0,
            hp: 0.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Ricochet Citadel",
        lesson: "Bank off the banners into the gap.",
        speed: 35.0,
        queue: &[Bitter, Bitter, Overripe, Overripe],
        blocks: &[
            block(Steel, 70.0, 4.5, 1.5, 9.0),
            block(Steel, 84.0, 4.5, 1.5, 9.0),
            block(Steel, 77.0, 9.6, 15.0, 1.2),
        ],
        slop: &[(Prompt, 74.0, 2.2), (Prompt, 80.0, 2.2), (Ad, 77.0, 6.5)],
        seeds: [1150, 2200, 2950],
        batteries: &[Battery {
            x: 77.0,
            y: 2.2,
            reach: 6.5,
            damage: 160.0,
        }],
        banners: &[
            Banner {
                x: 52.0,
                y: 3.0,
                degrees: 35.0,
                w: 7.5,
            },
            Banner {
                x: 88.0,
                y: 10.0,
                degrees: 90.0,
                w: 8.0,
            },
        ],
        shields: &[Shield {
            x: 77.0,
            y: 5.0,
            r: 9.0,
            gap: 90.0,
            turn: 45.0,
            hp: 0.0,
        }],
        ..PLAIN
    },
    Level {
        name: "Drone Fleet",
        lesson: "Bring the stacked drones down on the gold Ad-Slop.",
        speed: 35.0,
        queue: &[Heavy, Heavy, Bitter, Bitter],
        blocks: &[
            block(Steel, 66.0, 4.0, 1.5, 8.0),
            block(Steel, 78.0, 4.0, 1.5, 8.0),
            block(Steel, 72.0, 8.6, 14.0, 1.2),
        ],
        slop: &[
            (Prompt, 72.0, 25.5),
            (Prompt, 72.0, 18.5),
            (Prompt, 72.0, 11.5),
            (Ad, 72.0, 5.5),
        ],
        seeds: [1250, 2450, 3250],
        batteries: &[Battery {
            x: 72.0,
            y: 2.2,
            reach: 6.5,
            damage: 160.0,
        }],
        drones: &[
            Drone {
                x: 72.0,
                y: 23.0,
                w: 8.0,
                thrusters: 25.0,
            },
            Drone {
                x: 72.0,
                y: 17.0,
                w: 8.0,
                thrusters: 25.0,
            },
            Drone {
                x: 72.0,
                y: 10.5,
                w: 8.0,
                thrusters: 25.0,
            },
        ],
        ..PLAIN
    },
    Level {
        name: "The Prompt Gauntlet",
        lesson: "Over the wall on the fan, then through the gap.",
        speed: 35.0,
        queue: &[Overripe, Overripe, Heavy, Split, Bitter],
        blocks: &[
            fixed(Steel, 56.0, 8.0, 2.5, 16.0),
            block(Steel, 72.0, 5.0, 1.5, 10.0),
            block(Steel, 86.0, 5.0, 1.5, 10.0),
            block(Steel, 79.0, 10.6, 15.0, 1.2),
        ],
        slop: &[
            (Prompt, 75.0, 2.2),
            (Prompt, 83.0, 2.2),
            (Prompt, 79.0, 5.2),
            (Ad, 79.0, 8.0),
        ],
        seeds: [1500, 2750, 3650],
        batteries: &[
            Battery {
                x: 76.5,
                y: 2.2,
                reach: 6.5,
                damage: 160.0,
            },
            Battery {
                x: 81.5,
                y: 2.2,
                reach: 6.5,
                damage: 160.0,
            },
        ],
        fans: &[Fan {
            x: 46.0,
            high: 28.0,
            lift: 16.5,
        }],
        shields: &[Shield {
            x: 79.0,
            y: 5.5,
            r: 9.5,
            gap: 90.0,
            turn: 45.0,
            hp: 0.0,
        }],
        ..PLAIN
    },
    Level {
        name: "The Vibe-Code Overlord",
        lesson: "The last boss: every trick you have learned.",
        speed: 36.0,
        queue: &[Split, Heavy, Overripe, Overripe, Bitter, Bitter],
        blocks: &[
            block(Steel, 68.0, 3.9, 1.5, 7.8),
            block(Steel, 84.0, 3.9, 1.5, 7.8),
            block(Steel, 76.0, 8.4, 17.5, 1.2),
            block(Steel, 68.0, 14.125, 1.5, 10.25),
            block(Steel, 84.0, 14.125, 1.5, 10.25),
            block(Steel, 76.0, 20.0, 17.5, 1.5),
        ],
        slop: &[
            (Prompt, 62.0, 8.0),
            (Prompt, 71.5, 11.0),
            (Prompt, 80.5, 11.0),
            (Bot, 62.0, 2.0),
            (Bot, 88.0, 2.0),
            (Ad, 76.0, 12.0),
        ],
        seeds: [2200, 3800, 5000],
        batteries: &[Battery {
            x: 76.0,
            y: 6.0,
            reach: 7.0,
            damage: 180.0,
        }],
        fans: &[Fan {
            x: 46.0,
            high: 28.0,
            lift: 16.0,
        }],
        beams: &[
            Beam {
                x: 70.0,
                y: 25.0,
                cables: 10.0,
                heavier: 2.0,
            },
            Beam {
                x: 82.0,
                y: 25.0,
                cables: 10.0,
                heavier: 2.0,
            },
        ],
        drones: &[
            Drone {
                x: 64.0,
                y: 23.0,
                w: 9.0,
                thrusters: 25.0,
            },
            Drone {
                x: 86.0,
                y: 23.0,
                w: 9.0,
                thrusters: 25.0,
            },
        ],
        shields: &[Shield {
            x: 76.0,
            y: 12.0,
            r: 10.0,
            gap: 90.0,
            turn: 45.0,
            hp: 0.0,
        }],
        ..PLAIN
    },
];
