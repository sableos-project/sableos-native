//! How Bitter Melons looks. A metre is `m` wide on the board; `View` knows
//! where the camera is.

use super::melons::Melons;
use super::melons_levels::{Material, Melon, Slop, LEVELS, PER_WORLD, STAGE, WORLDS};
use super::melons_world::{
    Hangs, Kind, Phase, Piece, World, BLAST_TAKES, GAP_AT, PART_R, SEED_R, SLING, WORD_TAKES,
};
use crate::canvas::{dashed, fade, pen, round_pen, text, Canvas, Color, Rect, FILL, WHITE};
use crate::physics::V;

pub const INK: Color = 0xFF1C_2331;
pub const YELLOW: Color = 0xFFFF_D400;
const RED: Color = 0xFFFF_3B4E;
const MUTED: Color = 0xFFC3_CAD9;
const CELL: Color = 0xFF14_1A26;
const EDGE: Color = 0xFF33_415C;
const BREEZE: Color = 0xFFBF_EFFF;
const SEED: Color = 0xFFFF_F1C1;
/// How much of the stage a board is high, in metres, and what of it is ground.
const HIGH: f32 = 30.0;
const GROUND: f32 = 4.0;
/// Where the ground starts down each world's picture, 1280 by 543.
const PATHS: [f32; 4] = [0.86, 0.9, 0.8, 0.9];
const PICTURE: V = (1280.0, 543.0);

/// A window on the stage.
#[derive(Clone, Copy)]
pub struct View {
    pub area: Rect,
    /// The metre at its left edge, and the size of one.
    pub left: f32,
    pub m: f32,
    ground: f32,
}

impl View {
    pub fn new(area: Rect, left: f32) -> Self {
        let m = area.h / HIGH;
        Self {
            area,
            left,
            m,
            ground: area.bottom() - GROUND * m,
        }
    }
    pub fn wide(area: Rect) -> f32 {
        area.w / area.h.max(1.0) * HIGH
    }
    /// The camera that has the whole building in the middle.
    pub fn at_fort(area: Rect, world: &World) -> f32 {
        let (from, to) = world.level.fort();
        let wide = Self::wide(area);
        ((from + to - wide) / 2.0).clamp(0.0, STAGE - wide)
    }
    fn at(&self, p: V) -> V {
        let x = self.area.x + (p.0 - self.left) * self.m;
        (x, self.ground - p.1 * self.m)
    }
}

/// Draws a whole picture, `w` wide and `h` high with its middle at x, y.
fn picture(c: &mut Canvas, name: &str, x: f32, y: f32, w: f32, h: f32) {
    let to = Rect::new(x - w / 2.0, y - h / 2.0, w, h);
    c.image(name, Rect::default(), to, 1.0);
}

#[derive(Clone, Copy, PartialEq)]
enum Pose {
    Ready,
    Flying,
    Landed,
}

/// A melon's picture and its size in pixels, where the body is 100 across. A
/// Bitter Melon gets angrier with each throw and each world.
fn melon_picture(melon: Melon, pose: Pose, rage: usize) -> (String, V) {
    let at = pose as usize;
    let pose = ["ready", "flying", "landed"][at];
    let (name, sizes) = match melon {
        Melon::Bitter => {
            const SIZES: [[V; 4]; 3] = [
                [
                    (104.0, 117.0),
                    (112.0, 117.0),
                    (118.0, 117.0),
                    (124.0, 130.0),
                ],
                [
                    (123.0, 103.0),
                    (105.0, 100.0),
                    (117.0, 93.0),
                    (122.0, 106.0),
                ],
                [(120.0, 72.0), (104.0, 73.0), (116.0, 70.0), (103.0, 39.0)],
            ];
            let rage = rage.min(3);
            return (format!("melons_melon_{pose}_{rage}.png"), SIZES[at][rage]);
        }
        Melon::Split => ("split", [(106.0, 122.0), (117.0, 104.0), (112.0, 82.0)]),
        Melon::Heavy => ("heavy", [(109.0, 122.0), (117.0, 97.0), (116.0, 75.0)]),
        Melon::Overripe => ("overripe", [(104.0, 115.0), (105.0, 74.0), (103.0, 56.0)]),
    };
    (format!("melons_{name}_{pose}.png"), sizes[at])
}
fn melon(c: &mut Canvas, of: Melon, pose: Pose, rage: usize, at: V, r: f32, degrees: f32) {
    let (name, (w, h)) = melon_picture(of, pose, rage);
    let k = r / 50.0;
    let (w, h) = (w * k, h * k);
    if pose == Pose::Landed {
        picture(c, &name, at.0, at.1 + r - h * 0.44, w, h);
        return;
    }
    c.keep(|c| {
        c.turn(degrees, at.0, at.1);
        // The stem stands over the body, so its middle is a little lower.
        picture(c, &name, at.0, at.1 - h * 0.06, w, h);
    });
}
fn rage(world: &World, stage: usize, before: usize) -> usize {
    debug_assert!(!world.level.queue.is_empty());
    before.min(2) + stage
}

/// The world's picture with its ground where the ground is.
fn backdrop(c: &mut Canvas, v: &View, stage: usize) {
    let on = v.area;
    let path = PATHS[stage] * PICTURE.1;
    let k = ((v.ground - on.y) / path).max(on.h / PICTURE.1);
    let (w, h) = (PICTURE.0 * k, PICTURE.1 * k);
    let part = v.left / (STAGE - on.w / v.m).max(1.0);
    let x = on.x - (w - on.w).max(0.0) * part.clamp(0.0, 1.0);
    // Where its ground is thin, it goes down to the bottom all the same.
    let y = (v.ground - path * k).max(on.bottom() - h);
    let to = Rect::new(x, y, w, h);
    let name = format!("melons_world{}.jpg", stage + 1);
    c.image(&name, Rect::default(), to, 1.0);
}

pub fn draw(c: &mut Canvas, g: &Melons) {
    let v = View::new(g.area, g.camera);
    c.keep(|c| {
        c.clip(g.area);
        stage(c, g, &v);
        if matches!(g.world.phase, Phase::Cleared | Phase::Failed) {
            verdict(c, g);
        }
    });
}

fn stage(c: &mut Canvas, g: &Melons, v: &View) {
    let (w, m) = (&g.world, v.m);
    let world = g.level / PER_WORLD;
    backdrop(c, v, world);
    let aiming = w.phase == Phase::Aiming;
    slingshot(c, g, v, world);
    fans(c, w, v);
    pieces(c, w, v, rage(w, world, w.thrown.saturating_sub(1)));
    for b in &w.blasts {
        let t = b.age / BLAST_TAKES;
        let (x, y) = v.at(b.at);
        c.circle(x, y, b.reach * m * t, fade(YELLOW, (1.0 - t) * 0.5));
        c.ring(x, y, b.reach * m * t, fade(RED, 1.0 - t), m * 0.3);
    }
    for word in &w.words {
        let t = word.age / WORD_TAKES;
        let at = v.at((word.at.0, word.at.1 + t * 2.0));
        shout(c, &word.says, at, m * 1.5, 1.0 - t * t);
    }
    // A melon over the top edge shows where it is.
    if let Some((x, _)) = w.flying().filter(|p| v.at(*p).1 < v.area.y) {
        let (x, y) = (v.at((x, 0.0)).0, v.area.y + 3.0);
        c.poly(&[(x, y), (x - 6.0, y + 9.0), (x + 6.0, y + 9.0)], RED);
    }
    if aiming && w.level.fort().0 > v.left + v.area.w / m {
        target(c, g, v, world);
    }
    // The melons still to come.
    let next = w.thrown + usize::from(aiming);
    for (i, kind) in w.level.queue.iter().skip(next).enumerate() {
        let at = (v.area.x + 12.0 + i as f32 * 15.0, v.area.bottom() - 11.0);
        let angry = rage(w, world, next + i);
        melon(c, *kind, Pose::Ready, angry, at, 6.0, 0.0);
    }
    if w.double > 0.0 {
        let at = (v.area.cx(), v.area.y + 24.0);
        shout(c, "Debris counts double", at, 15.0, 1.0);
    }
}

fn slingshot(c: &mut Canvas, g: &Melons, v: &View, world: usize) {
    let (w, m) = (&g.world, v.m);
    // Its picture is 137 by 167, with the ties at 0.14 and the roots at 0.97.
    let tie = v.at((SLING.0, SLING.1 + 0.2));
    let high = (v.ground - tie.1) / 0.83;
    let wide = high * 137.0 / 167.0;
    let top = v.ground - 0.97 * high;
    let to = Rect::new(tie.0 - 0.62 * wide, top, wide, high);
    c.image("melons_slingshot.png", Rect::default(), to, 1.0);
    let Some(kind) = w.loaded().filter(|_| w.phase == Phase::Aiming) else {
        return;
    };
    let path = w.path();
    for p in path.iter().step_by(6).skip(1).take(11) {
        let (x, y) = v.at(*p);
        c.circle(x, y, m * 0.2, 0xC0FF_FFFF);
        c.circle(x, y, m * 0.15, INK);
    }
    let pull = 1.6 * w.power / 100.0;
    let (s, k) = w.angle.to_radians().sin_cos();
    let pouch = v.at((SLING.0 - k * pull, SLING.1 - s * pull));
    let angry = rage(w, world, w.thrown);
    melon(c, kind, Pose::Ready, angry, pouch, kind.r() * m, 0.0);
    for side in [-0.26, 0.26] {
        let from = tie.0 + side * wide;
        c.line(
            from,
            tie.1,
            pouch.0,
            pouch.1,
            0xFF4A_2E17,
            round_pen(m * 0.22),
        );
    }
}

fn fans(c: &mut Canvas, w: &World, v: &View) {
    let m = v.m;
    for f in w.level.fans {
        let (x, y) = v.at((f.x, 0.0));
        let (wide, high) = (8.0 * m, f.high * m);
        let on = Rect::new(x - wide / 2.0, y - high, wide, high);
        c.rect(on, fade(BREEZE, 0.12));
        for i in 0..8 {
            let up = ((i as f32 + w.time * 3.0) % 8.0) / 8.0;
            let x = x + wide * ((i as f32 * 0.37) % 1.0 - 0.5) * 0.8;
            let y = y - up * high;
            let streak = fade(BREEZE, 0.45);
            c.line(x, y, x, y - high / 16.0, streak, round_pen(wide * 0.03));
        }
        let (wide, high) = (3.6 * m, 3.6 * m * 164.0 / 150.0);
        picture(c, "melons_fan.png", x, y - high / 2.0, wide, high);
    }
}

fn pieces(c: &mut Canvas, w: &World, v: &View, angry: usize) {
    let m = v.m;
    for piece in &w.pieces {
        let (at, angle) = w.place(piece);
        let (x, y) = v.at(at);
        let far = piece.size.0.max(piece.size.1) * m;
        if x + far < v.area.x || x - far > v.area.right() {
            continue;
        }
        let degrees = -angle.to_degrees();
        let (wide, high) = (piece.size.0 * m, piece.size.1 * m);
        match piece.kind {
            Kind::Block(of) => match piece.hangs {
                None => block(c, piece, of, (x, y), m, degrees),
                Some(Hangs::Thrusters(_)) => {
                    let w = wide * 1.15;
                    let h = (w * 128.0 / 152.0).min(high * 4.5);
                    let to = Rect::new(x - w / 2.0, y - high / 2.0 - h * 0.12, w, h);
                    c.image("melons_drone.png", Rect::default(), to, 1.0);
                }
                Some(Hangs::Cables(..)) => {
                    let w = wide / 0.95;
                    let h = high * 1.4 / 0.42;
                    let top = y + high * 0.7 - h;
                    let to = Rect::new(x - w / 2.0, top, w, h);
                    c.image("melons_beam.png", Rect::default(), to, 1.0);
                    for side in [-0.2, 0.31] {
                        let x = x + w * side;
                        c.line(x, v.area.y, x, top + h * 0.02, INK, pen(high * 0.08));
                    }
                }
            },
            Kind::Slop(_) | Kind::Battery(..) => enemy(c, piece, (x, y), m, degrees),
            Kind::Melon(kind) => {
                let current = w.follows(piece);
                let down = !current || w.phase != Phase::Flying || w.quick(piece) < 1.0;
                let pose = if down { Pose::Landed } else { Pose::Flying };
                let angry = if current { angry } else { 0 };
                melon(c, kind, pose, angry, (x, y), kind.r() * m, degrees);
            }
            Kind::Part => {
                let down = w.quick(piece) < 1.0;
                let pose = if down { Pose::Landed } else { Pose::Flying };
                melon(c, Melon::Split, pose, 0, (x, y), PART_R * m, degrees);
            }
            Kind::Seed => c.keep(|c| {
                c.turn(degrees, x, y);
                let r = SEED_R * m;
                let on = Rect::new(x - r * 0.75, y - r, r * 1.5, r * 2.0);
                c.oval(on, SEED, FILL);
                c.oval(on, INK, pen(r * 0.25));
            }),
            Kind::Banner => c.keep(|c| {
                c.turn(degrees, x, y);
                picture(c, "melons_banner.png", x, y + wide * 0.1, wide, wide * 0.5);
            }),
            Kind::Shield(gap) => {
                let r = wide / 2.0;
                let on = Rect::new(x - r, y - r, wide, wide);
                let from = degrees - GAP_AT + gap / 2.0;
                let left = piece.hp / piece.most.max(1.0);
                let whole = piece.most <= 0.0 || left > 0.5;
                for (color, w) in [(0x5596_3CFF, 1.2), (0xFFA6_4DFF, 0.5), (0xFFF3_DDFF, 0.16)] {
                    let line = if whole {
                        round_pen(m * w)
                    } else {
                        dashed(m * w, m * 1.5, m)
                    };
                    c.arc(on, from, 360.0 - gap, false, color, line);
                }
            }
        }
    }
}

/// The pictures of a block are square, so a long one is laid from several.
fn block(c: &mut Canvas, piece: &Piece, of: Material, at: V, m: f32, degrees: f32) {
    let name = match of {
        Material::Glass => "glass",
        Material::Wood => "wood",
        Material::Stone => "stone",
        Material::Steel => "steel",
    };
    let worn = if piece.fixed {
        0
    } else {
        (((1.0 - piece.hp / piece.most) * 4.0) as usize).min(3)
    };
    let name = format!("melons_block_{name}_{worn}.png");
    let (w, h) = (piece.size.0 * m, piece.size.1 * m);
    let (long, thin) = (w.max(h), w.min(h));
    let tiles = (long / (thin * 3.0)).round().max(1.0);
    let each = long / tiles;
    let (left, top) = (at.0 - w / 2.0, at.1 - h / 2.0);
    c.keep(|c| {
        c.turn(degrees, at.0, at.1);
        for i in 0..tiles as usize {
            let off = i as f32 * each;
            let to = if w >= h {
                Rect::new(left + off, top, each, h)
            } else {
                Rect::new(left, top + off, w, each)
            };
            c.image(&name, Rect::default(), to, 1.0);
        }
        if piece.fixed {
            let r = (thin * 0.06).clamp(1.0, 2.0);
            for x in [left + r * 3.0, left + w - r * 3.0] {
                c.circle(x, top + r * 3.0, r, INK);
            }
        }
    });
}

/// An enemy stands on the bottom of its box, a fifth bigger than it: legs,
/// antennas and crowns stick out.
fn enemy(c: &mut Canvas, piece: &Piece, at: V, m: f32, degrees: f32) {
    let (name, whole, hit) = match piece.kind {
        Kind::Slop(Slop::App) => ("app", (78.0, 84.0), (99.0, 97.0)),
        Kind::Slop(Slop::Bot) => ("bot", (88.0, 103.0), (88.0, 117.0)),
        Kind::Slop(Slop::Ad) => ("ad", (100.0, 121.0), (76.0, 116.0)),
        Kind::Slop(Slop::Prompt) => ("prompt", (93.0, 88.0), (101.0, 98.0)),
        _ => ("battery", (66.0, 98.0), (89.0, 98.0)),
    };
    let (w, h) = (piece.size.0 * m, piece.size.1 * m);
    let k = (w * 1.2 / whole.0).min(h * 1.2 / whole.1);
    let hurt = piece.hp < piece.most * 0.5;
    let size: V = if hurt { hit } else { whole };
    let name = format!("melons_enemy_{name}{}.png", if hurt { "_hit" } else { "" });
    let (iw, ih) = (size.0 * k, size.1 * k);
    c.keep(|c| {
        c.turn(degrees, at.0, at.1);
        let y = at.1 + h * 0.58 - ih / 2.0;
        picture(c, &name, at.0, y, iw, ih);
    });
}

/// While the building is out of sight: a small live view of it, with where
/// the aimed melon comes down.
fn target(c: &mut Canvas, g: &Melons, v: &View, world: usize) {
    let w = &g.world;
    let on = Rect::new(v.area.right() - 152.0, v.area.y + 6.0, 146.0, 92.0);
    let (from, to) = w.level.fort();
    let (from, to) = (from - 1.5, to + 1.5);
    let tops = w.pieces.iter().map(|p| w.place(p).0 .1 + p.size.1 / 2.0);
    let high = tops.fold(6.0, f32::max) + 1.5;
    let m = (on.w / (to - from)).min(on.h / (high + 1.0));
    let view = View {
        area: on,
        left: from - (on.w / m - (to - from)) / 2.0,
        m,
        ground: on.bottom() - m,
    };
    let path = w.path();
    c.keep(|c| {
        c.clip(on);
        backdrop(c, &view, world);
        fans(c, w, &view);
        pieces(c, w, &view, 0);
        for p in path.iter().step_by(3) {
            let (x, y) = view.at(*p);
            c.circle(x, y, 1.0, INK);
        }
        let Some(end) = path.last() else { return };
        let (x, y) = view.at(*end);
        let r = (0.9 * m).max(4.0);
        c.ring(x, y, r, INK, 2.2);
        c.ring(x, y, r, RED, 1.3);
        c.line(x - r * 1.5, y, x + r * 1.5, y, RED, pen(0.8));
        c.line(x, y - r * 1.5, x, y + r * 1.5, RED, pen(0.8));
        // Too short or too far shows at that side.
        let side = if end.0 < view.left {
            Some((on.x + 4.0, 7.0))
        } else if x > on.right() {
            Some((on.right() - 4.0, -7.0))
        } else {
            None
        };
        if let Some((x, d)) = side {
            let y = on.cy();
            c.poly(&[(x, y), (x + d, y - 6.0), (x + d, y + 6.0)], RED);
        }
    });
    c.frame(on, 3.0, INK, 2.5);
    c.frame(on, 3.0, YELLOW, 1.2);
    let says = format!("Target, {} m", (w.level.fort().0 - SLING.0) as i32);
    shout(c, &says, (on.cx(), on.bottom() + 9.0), 11.5, 1.0);
}

/// Yellow words with a dark rim, to be read over any picture.
fn shout(c: &mut Canvas, says: &str, at: V, size: f32, alpha: f32) {
    let dark = text(size, fade(INK, alpha)).bold().centre();
    for (dx, dy) in [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0)] {
        let by = size / 13.0;
        c.text(says, at.0 + dx * by, at.1 + dy * by, dark);
    }
    let light = text(size, fade(YELLOW, alpha)).bold().centre();
    c.text(says, at.0, at.1, light);
}

fn seeds(c: &mut Canvas, x: f32, y: f32, r: f32, won: usize) {
    for i in 0..3 {
        let x = x + (i as f32 - 1.0) * r * 2.6;
        let on = Rect::new(x - r * 0.75, y - r, r * 1.5, r * 2.0);
        if i < won {
            c.oval(on, YELLOW, FILL);
        } else {
            c.oval(on, 0x33FF_FFFF, FILL);
        }
    }
}

fn verdict(c: &mut Canvas, g: &Melons) {
    let w = &g.world;
    let cleared = w.phase == Phase::Cleared;
    c.rect(g.area, fade(INK, 0.35));
    let on = Rect::new(g.area.cx() - 115.0, g.area.cy() - 58.0, 230.0, 116.0);
    c.round(on, 10.0, fade(INK, 0.94));
    c.frame(on, 10.0, YELLOW, 1.5);
    let title = if cleared {
        "Level cleared!"
    } else {
        "Out of melons"
    };
    let line = |size, color| text(size, color).bold().centre();
    c.text(title, on.cx(), on.y + 22.0, line(18.0, YELLOW));
    if cleared {
        seeds(c, on.cx(), on.y + 46.0, 8.0, w.seeds());
    }
    let best = g.best[g.level].max(w.score);
    let score = format!("{} points, best {best}", w.score);
    c.text(&score, on.cx(), on.y + 69.0, line(12.5, WHITE));
    let button = Rect::new(on.cx() - 75.0, on.bottom() - 34.0, 150.0, 25.0);
    c.round(button, 6.0, YELLOW);
    let says = match (cleared, g.level + 1 < LEVELS.len()) {
        (false, _) => "Try again  Space",
        (true, true) => "Next level  Space",
        (true, false) => "All levels  Space",
    };
    c.text(says, button.cx(), button.cy(), line(12.5, INK));
}

/// The nine levels of the cursor's world.
pub fn cell(a: Rect, i: usize) -> Rect {
    let w = (a.w - 16.0) / 3.0;
    let h = (a.h - 78.0) / 3.0;
    let (col, row) = ((i % 3) as f32, (i / 3) as f32);
    Rect::new(
        a.x + 4.0 + col * (w + 4.0),
        a.y + 42.0 + row * (h + 4.0),
        w,
        h,
    )
}
/// The tabs of the four worlds.
pub fn tab(a: Rect, i: usize) -> Rect {
    let w = 26.0;
    Rect::new(
        a.right() - 4.0 * (w + 4.0) + i as f32 * (w + 4.0),
        a.y + 5.0,
        w,
        20.0,
    )
}

pub fn levels(c: &mut Canvas, g: &Melons) {
    let a = g.area;
    let world = g.cursor / PER_WORLD;
    let (name, about) = WORLDS[world];
    let title = format!("World {}: {name}", world + 1);
    c.text(&title, a.x + 6.0, a.y + 14.0, text(15.0, WHITE).bold());
    let line = text(11.5, MUTED).within(a.w - 12.0);
    c.text(about, a.x + 6.0, a.y + 32.0, line);
    for i in 0..WORLDS.len() {
        let on = tab(a, i);
        let here = i == world;
        let open = g.open(i * PER_WORLD);
        c.round(on, 5.0, if here { YELLOW } else { CELL });
        c.frame(on, 5.0, if here { YELLOW } else { EDGE }, 1.0);
        let ink = match (here, open) {
            (true, _) => INK,
            (_, true) => WHITE,
            _ => fade(MUTED, 0.5),
        };
        let t = text(12.0, ink).bold().centre();
        c.text(&(i + 1).to_string(), on.cx(), on.cy(), t);
    }
    for i in 0..PER_WORLD {
        let index = world * PER_WORLD + i;
        let on = cell(a, i);
        let (open, here) = (g.open(index), index == g.cursor);
        c.round(on, 7.0, if here { 0xFF2A_3450 } else { CELL });
        let (edge, wide) = if here { (YELLOW, 2.0) } else { (EDGE, 1.0) };
        c.frame(on, 7.0, edge, wide);
        let shade = if open { 1.0 } else { 0.45 };
        let number = format!("{}-{}", world + 1, i + 1);
        let t = text(14.0, fade(YELLOW, shade)).bold();
        c.text(&number, on.x + 8.0, on.y + 14.0, t);
        let name = Rect::new(on.x + 8.0, on.y + 23.0, on.w - 14.0, 31.0);
        c.paragraph(LEVELS[index].name, name, text(11.0, fade(WHITE, shade)));
        if open {
            seeds(c, on.right() - 22.0, on.y + 14.0, 5.0, g.seeds[index]);
        }
        if g.best[index] > 0 {
            let best = format!("Best {}", g.best[index]);
            c.text(&best, on.x + 8.0, on.bottom() - 8.0, text(10.0, MUTED));
        }
    }
    let line = text(12.0, MUTED).within(a.w - 12.0);
    c.text(LEVELS[g.cursor].lesson, a.x + 6.0, a.bottom() - 12.0, line);
}
