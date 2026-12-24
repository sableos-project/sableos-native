//! How Grid Runner looks: the city, the road into the distance and the cars.

use super::grid_data::{Gives, Scene, MOST_ENERGY};
use super::gridrunner::{Ahead, Chase, Cop, Drone, GridRunner, Mode, Sort, Traffic};
use super::gridrunner::{CAR_Y, LANES, MODES};
use super::verdict;
use crate::canvas::{
    fade, pen, round_pen, text, Canvas, Color, Paint, Path, Rect, FILL, GOLD, WHITE,
};

const FAR: Color = 0xFF0D_132B;
const NEAR: Color = 0xFF16_1D3B;
const PILLAR: Color = 0xFF17_1633;
const POST: Color = 0xFF47_4B75;
const GLASS: Color = 0xCC0A_1124;
const PINK: Color = 0xFFFF_5CA8;
const CYAN: Color = 0xFF00_E5FF;
const TEAL: Color = 0xFF00_F5D4;
const AMBER: Color = 0xFFFF_B703;
const RED: Color = 0xFFFF_1E42;
/// Where the sky meets the road's sides.
const HORIZON: f32 = 0.37;
const TOP: f32 = 34.0;

fn edge(a: Rect, y: f32, side: f32) -> f32 {
    a.cx() + side * a.w * (0.29 + 0.14 * y)
}
pub fn lane_x(a: Rect, lane: f32, y: f32) -> f32 {
    let (left, right) = (edge(a, y, -1.0), edge(a, y, 1.0));
    left + (right - left) / LANES as f32 * (lane + 0.5)
}
fn down(a: Rect, y: f32) -> f32 {
    a.y + a.h * y
}
/// Things grow as they come nearer.
fn near(y: f32) -> f32 {
    (0.58 + 0.52 * y).clamp(0.45, 1.25)
}
/// The three buttons of the reactor.
pub fn deck(a: Rect, i: usize) -> Rect {
    let w = (a.w - 24.0) / 3.0;
    Rect::new(a.x + 6.0 + i as f32 * (w + 6.0), a.bottom() - 34.0, w, 28.0)
}

pub fn draw(c: &mut Canvas, a: Rect, g: &GridRunner) {
    c.keep(|c| {
        c.clip(a);
        c.rect(a, g.now().sky);
        c.keep(|c| {
            if g.shake > 0.2 {
                let (x, y) = ((g.time * 91.0).sin(), (g.time * 73.0).cos());
                c.shift(x * g.shake * 0.4, y * g.shake * 0.4);
            }
            world(c, a, g);
        });
        if g.flash > 0.02 {
            c.rect(a, fade(g.now().rail, g.flash * 0.6));
        }
        dials(c, a, g);
    });
}

fn world(c: &mut Canvas, a: Rect, g: &GridRunner) {
    let rail = g.now().rail;
    scene(c, a, g);
    sides(c, a, g);
    road(c, a, rail, g.road);
    for t in &g.traffic {
        traffic(c, a, t, g.time);
    }
    for cop in &g.police {
        cruiser(c, a, cop);
    }
    for d in &g.drones {
        drone(c, a, d);
    }
    let (x, y) = (lane_x(a, g.lane, CAR_Y), down(a, CAR_Y));
    if let Some(r) = g.pulse {
        c.ring(x, y, r * a.w, 0xBB9D_4EDD, 4.5);
    }
    player(c, a, g, x, y);
    if let Some(gate) = &g.gate {
        arch(c, a, gate, rail);
    }
    for s in &g.sparks {
        c.circle(lane_x(a, s.lane, s.y), down(a, s.y), 2.8, s.color);
    }
    for w in &g.words {
        let t = text(14.0, w.color).bold().centre();
        let x = lane_x(a, w.lane, w.y).clamp(a.x + 60.0, a.right() - 60.0);
        c.text(&w.says, x, down(a, w.y), t);
    }
}

// The road.

fn road(c: &mut Canvas, a: Rect, rail: Color, scroll: f32) {
    let (tl, tr) = (edge(a, 0.0, -1.0), edge(a, 0.0, 1.0));
    let (bl, br) = (edge(a, 1.0, -1.0), edge(a, 1.0, 1.0));
    let ground = [(tl, a.y), (tr, a.y), (br, a.bottom()), (bl, a.bottom())];
    let paint = Paint::down(a.y, a.bottom(), &[0xFF11_172E, 0xFF1C_2545]);
    c.poly(&ground, paint);
    let mut dashes = |lane: f32, from: f32, every: f32, long: f32, color, width| {
        let mut p = Path::new();
        let mut y = scroll % every - every + from;
        while y < 1.0 {
            let (y0, y1) = (y.max(0.0), (y + long).min(1.0));
            if y1 > y0 {
                p.to(lane_x(a, lane, y0), down(a, y0))
                    .line(lane_x(a, lane, y1), down(a, y1));
            }
            y += every;
        }
        c.path(&p, color, pen(width));
    };
    for lane in 0..LANES {
        let lane = lane as f32;
        dashes(lane, lane * 0.05, 0.22, 0.08, 0x24FF_FFFF, 1.3);
    }
    dashes(0.5, 0.0, 0.11, 0.055, fade(rail, 0.6), 2.5);
    dashes(2.5, 0.0, 0.11, 0.055, fade(rail, 0.6), 2.5);
    for way in [-1.0, 1.0] {
        let x = a.cx();
        let end = (x + way * 4.5, a.bottom());
        c.line(x + way * 2.5, a.y, end.0, end.1, fade(rail, 0.72), pen(2.2));
    }
    for (x0, x1) in [(tl, bl), (tr, br)] {
        for (color, w) in [
            (fade(rail, 0.25), 13.0),
            (fade(rail, 0.85), 5.0),
            (WHITE, 1.8),
        ] {
            c.line(x0, a.y, x1, a.bottom(), color, round_pen(w));
        }
    }
}

/// A beam of light, `long` down the board, fading out.
fn beam(c: &mut Canvas, x: f32, y: f32, wide: f32, long: f32, color: Color) {
    let points = [
        (x - wide * 0.3, y),
        (x + wide * 0.3, y),
        (x + wide * 0.65, y + long),
        (x - wide * 0.65, y + long),
    ];
    let paint = Paint::line(x, y, x, y + long, &[color, fade(color, 0.0)]);
    c.poly(&points, paint);
}

/// A car's picture over its shadow.
fn car(c: &mut Canvas, picture: &str, x: f32, y: f32, w: f32, h: f32, alpha: f32) {
    let shadow = Rect::new(x - w * 0.56, y - h * 0.42, w * 1.12, h * 0.97);
    c.round(shadow, w * 0.38, 0x8C04_0712);
    let to = Rect::new(x - w / 2.0, y - h / 2.0, w, h);
    c.image(picture, Rect::default(), to, alpha);
}
fn lights(c: &mut Canvas, x: f32, y: f32, w: f32, h: f32, head: Color, tail: Color) {
    for side in [-1.0, 1.0] {
        beam(
            c,
            x + side * w * 0.25,
            y - h * 0.44,
            w * 0.34,
            -h * 0.62,
            head,
        );
        beam(
            c,
            x + side * w * 0.26,
            y + h * 0.46,
            w * 0.26,
            h * 0.4,
            tail,
        );
    }
}

fn traffic(c: &mut Canvas, a: Rect, t: &Traffic, time: f32) {
    let (x, y) = (lane_x(a, t.lane, t.y), down(a, t.y));
    let (picture, wide, tall) = match t.sort {
        Sort::Sedan => ("grid_sedan.png", 0.106, 1.6),
        Sort::Truck => ("grid_truck.png", 0.118, 2.05),
        Sort::Van => ("grid_van.png", 0.106, 1.68),
    };
    let w = a.w * wide * near(t.y);
    let h = w * tall;
    lights(c, x, y, w, h, 0x50FF_F1B8, 0x55FF_6B35);
    car(c, picture, x, y, w, h, 1.0);
    if let Some(to) = t.shift {
        if ((time * 12.0) as i32) % 2 == 0 {
            let side = (to as f32 - t.lane).signum();
            for along in [-0.4, 0.4] {
                c.circle(x + side * w * 0.52, y + along * h, 4.0, AMBER);
            }
        }
    }
}

fn cruiser(c: &mut Canvas, a: Rect, cop: &Cop) {
    let (x, y) = (lane_x(a, cop.lane, cop.y), down(a, cop.y));
    let w = a.w * 0.112 * near(cop.y);
    let h = w * 1.62;
    lights(c, x, y, w, h, 0x55FF_FFFF, 0x55FF_2A55);
    let awake = cop.stunned <= 0.0;
    if awake {
        let red = cop.siren.sin() > 0.0;
        for (side, color, on) in [(-1.0, RED, red), (1.0, 0xFF00_A8FF, !red)] {
            let color = fade(color, if on { 0.6 } else { 0.16 });
            beam(
                c,
                x + side * w * 0.26,
                y - h * 0.08,
                w * 0.85,
                -h * 0.85,
                color,
            );
        }
        let long = match cop.chase {
            Chase::Follow(_) => 0.0,
            Chase::Warn(_) => 0.45,
            Chase::Ram => 0.95,
        };
        if long > 0.0 {
            beam(c, x, y + h * 0.45, w * 0.55, h * long, fade(RED, 0.8));
            c.frame(
                Rect::new(x - w * 0.62, y - h * 0.56, w * 1.24, h * 1.12),
                8.0,
                RED,
                2.0,
            );
        }
    }
    let alpha = if awake { 1.0 } else { 0.43 };
    car(c, "grid_cruiser.png", x, y, w, h, alpha);
}

fn drone(c: &mut Canvas, a: Rect, d: &Drone) {
    let (x, y) = (lane_x(a, d.lane, d.y), down(a, d.y));
    let w = a.w * 0.105 * near(d.y);
    let awake = d.stunned <= 0.0;
    if awake {
        for side in [-0.22, 0.22] {
            beam(
                c,
                x + side * w,
                y + w * 0.36,
                w * 0.65,
                w * 1.45,
                0x88FF_2A55,
            );
        }
    }
    let alpha = if awake { 1.0 } else { 0.43 };
    car(c, "grid_drone.png", x, y, w, w, alpha);
}

fn player(c: &mut Canvas, a: Rect, g: &GridRunner, x: f32, y: f32) {
    let w = a.w * 0.122 * near(CAR_Y);
    let h = w * 1.56;
    let glow = g.glow();
    c.keep(|c| {
        c.shift(x, y);
        c.turn(g.lean, 0.0, 0.0);
        let thrust = g.mode == Mode::Thrust;
        let trail = if thrust {
            h * (1.05 + 0.12 * (g.time * 60.0).sin())
        } else {
            h * 0.62
        };
        let shine = fade(glow, if thrust { 0.8 } else { 0.45 });
        for side in [-1.0, 1.0] {
            beam(
                c,
                side * w * 0.26,
                -h * 0.45,
                w * 0.36,
                -h * 0.72,
                0x44E0_FBFC,
            );
            beam(c, side * w * 0.24, h * 0.44, w * 0.28, trail, shine);
        }
        // The paint is a glow round the car.
        let halo = Rect::new(-w * 0.62, -h * 0.55, w * 1.24, h * 1.1);
        c.round(halo, w * 0.45, fade(glow, 0.22));
        let alpha = if g.ghost > 0.0 { 0.45 } else { 1.0 };
        car(c, g.car().picture, 0.0, 0.0, w, h, alpha);
        if g.mode == Mode::Shield && g.energy >= 15.0 {
            let shield = Rect::new(-w * 0.72, -h * 0.6, w * 1.44, h * 1.2);
            c.oval(shield, fade(glow, 0.1), FILL);
            c.oval(shield, fade(glow, 0.6), pen(2.0));
        }
    });
}

fn arch(c: &mut Canvas, a: Rect, ahead: &Ahead, rail: Color) {
    let y = ahead.y;
    let ground = down(a, y);
    let (left, right) = (edge(a, y, -1.0), edge(a, y, 1.0));
    let s = near(y);
    let low = ground - a.h * 0.065 * s;
    let top = low - 30.0 * s;
    c.line(left, ground, right, ground, fade(rail, 0.43), pen(2.0 * s));
    for x in [left, right] {
        c.line(x, ground, x, top, 0xFF33_4155, pen(3.5 * s));
    }
    let mut board = |x0: f32, x1: f32, from: Color, to: Color, says: &str| {
        let on = Rect::new(x0 + 2.0, top, x1 - x0 - 4.0, low - top);
        c.round(on, 7.0 * s, Paint::down(top, low, &[from, to]));
        c.frame(on, 7.0 * s, fade(WHITE, 0.8), 1.8 * s);
        let t = text(13.0 * s, WHITE).bold().centre().within(on.w - 6.0);
        c.text(says, on.cx(), on.cy(), t);
    };
    let gate = &ahead.gate;
    let (green, gold) = ((0xDD00_A67C, 0xCC00_5F4B), (0xDDC9_8A00, 0xCC8A_5A00));
    if gate.gives.split() {
        let (first, second) = match gate.gives {
            Gives::Shield => ("Full shield", "2x credits"),
            Gives::Sweep => ("+50% energy", "Clear road"),
            _ => ("+50% energy", "2x credits"),
        };
        let mid = a.cx();
        board(left, mid, green.0, green.1, first);
        board(mid, right, gold.0, gold.1, second);
    } else if gate.gives.one_lane() {
        let w = (right - left) / LANES as f32;
        let x = left + w * ahead.lane as f32;
        board(x, x + w, gold.0, gold.1, &format!("+{}", gate.credits));
        c.line(left, top, right, top, 0xFF33_4155, pen(3.0 * s));
        let lit = Rect::new(x + 2.0, low, w - 4.0, ground - low);
        c.rect(lit, 0x40FF_B703);
    } else {
        board(left, right, fade(rail, 0.6), GLASS, "Next stage, new car");
    }
}

// The dials.

fn dials(c: &mut Canvas, a: Rect, g: &GridRunner) {
    let rail = g.now().rail;
    let top = Rect::new(a.x + 6.0, a.y + 5.0, a.w - 12.0, TOP);
    c.round(top, 9.0, GLASS);
    c.frame(top, 9.0, fade(rail, 0.8), 1.5);
    let (y1, y2) = (top.y + 11.0, top.y + 24.5);
    let big = |color| text(12.5, color).bold();
    let small = |color| text(10.5, color);
    let (left, mid, right) = (top.x + 9.0, a.cx(), top.right() - 9.0);
    c.text(&format!("{:.2} km", g.km), left, y1, big(0xFFE6_F7FF));
    c.text(&format!("Stage {}", g.stage + 1), left, y2, small(rail));
    c.text(g.now().name, mid, y1, big(0xFFFF_9E5E).centre());
    c.text(g.scene.name(), mid, y2, small(WHITE).centre());
    let credits = format!("{} credits", g.credits);
    c.text(&credits, right, y1, big(0xFFFF_D166).right());
    let speed = format!("{} km/h", g.speed as i32);
    c.text(&speed, right, y2, small(0xFF72_EFDD).right());

    if g.doubled > 0.0 && g.banner.2 <= 0.0 {
        let says = format!("2x credits {}", g.doubled.ceil());
        let t = text(12.0, GOLD).bold().centre();
        c.text(&says, mid, top.bottom() + 12.0, t);
    }
    if g.banner.2 > 0.0 && !g.crashed {
        let on = Rect::new(a.cx() - 130.0, top.bottom() + 7.0, 260.0, 36.0);
        c.round(on, 9.0, GLASS);
        c.frame(on, 9.0, rail, 1.5);
        let t = text(14.0, rail).bold().centre().within(250.0);
        c.text(&g.banner.0, on.cx(), on.y + 12.0, t);
        let t = text(10.5, WHITE).centre().within(250.0);
        c.text(&g.banner.1, on.cx(), on.y + 26.0, t);
    }
    for (i, mode) in MODES.iter().enumerate() {
        button(c, deck(a, i), g, i, *mode);
    }
}

fn button(c: &mut Canvas, r: Rect, g: &GridRunner, i: usize, mode: Mode) {
    let (letter, name, color) = [
        ("J", "Thrust", CYAN),
        ("K", "Shield", TEAL),
        ("L", "Jammer", 0xFFC7_7DFF),
    ][i];
    let on = g.mode == mode;
    c.round(r, 10.0, GLASS);
    if on {
        let full = r.inset(3.0);
        let part = (g.energy / MOST_ENERGY).clamp(0.0, 1.0);
        let bar = Rect {
            w: full.w * part,
            ..full
        };
        c.round(bar, 7.0, fade(color, 0.42));
    }
    let edge = if on { color } else { 0xFF47_5569 };
    c.frame(r, 10.0, edge, if on { 2.0 } else { 1.2 });
    let ink = if on { WHITE } else { 0xFF94_A3B8 };
    let cap = Rect::new(r.x + 7.0, r.cy() - 8.5, 17.0, 17.0);
    c.round(cap, 4.0, ink);
    let t = text(11.5, 0xFF06_0A15).bold().centre();
    c.text(letter, cap.cx(), cap.cy(), t);
    c.text(name, cap.right() + 7.0, r.cy(), text(13.0, ink).bold());
    if on {
        let says = format!("{}%", g.energy as i32);
        let t = text(11.0, WHITE).right();
        c.text(&says, r.right() - 8.0, r.cy(), t);
    }
}

pub fn crashed(c: &mut Canvas, a: Rect, g: &GridRunner, best: f32, wallet: i64) {
    let note = format!(
        "{:.2} km, best {best:.2}. {} credits, {wallet} in all. Enter rides again",
        g.km, g.credits
    );
    verdict(c, a, "Grid breached", &note, CYAN);
}

// The city.

fn sides(c: &mut Canvas, a: Rect, g: &GridRunner) {
    let rail = g.now().rail;
    let base = down(a, HORIZON);
    let fence = base - 7.0;
    let mut posts = Path::new();
    for y in [fence, fence + 3.0] {
        posts.to(a.x, y).line(a.right(), y);
    }
    for i in 0..37 {
        let x = a.x + a.w * 0.028 * i as f32;
        posts.to(x, fence).line(x, base);
    }
    c.path(&posts, POST, pen(1.3));
    let mut band = |from: f32, to: f32, color: Color| {
        c.rect(
            Rect::new(a.x, base + a.h * from, a.w, a.h * (to - from)),
            color,
        );
    };
    band(0.0, 0.032, 0xFF2A_2648);
    band(0.032, 0.095, 0xFF1E_1B38);
    band(0.095, 0.7, 0xFF0F_0E22);
    band(0.03, 0.035, fade(rail, 0.22));
    let every = 0.22;
    let mut y = 0.46 + (g.side * 0.65) % every - every;
    while y < 1.05 {
        if y > 0.44 {
            let (top, h) = (down(a, y), a.h * 0.052);
            let (left, right) = (edge(a, y, -1.0), edge(a, y, 1.0));
            c.rect(Rect::new(a.x, top, left - a.x, h), PILLAR);
            c.rect(Rect::new(right, top, a.right() - right, h), PILLAR);
            let lit = fade(rail, if g.scene == Scene::Tunnel { 0.6 } else { 0.3 });
            for x in [0.02, 0.945] {
                let at = Rect::new(a.x + a.w * x, top + h * 0.4, a.w * 0.035, h * 0.15);
                c.rect(at, lit);
            }
        }
        y += every;
    }
}

/// Draws on both sides of the road: `x` from the left edge in, or mirrored,
/// and `y` up from the horizon, in parts of the board.
struct City<'a> {
    c: &'a mut Canvas,
    a: Rect,
    base: f32,
}

impl City<'_> {
    fn block(&mut self, x: f32, w: f32, from: f32, to: f32, color: Color) {
        let a = self.a;
        let top = self.base - a.h * to;
        let (w, h) = (a.w * w, a.h * (to - from));
        self.c.rect(Rect::new(a.x + a.w * x, top, w, h), color);
    }
    fn both(&mut self, x: f32, w: f32, from: f32, to: f32, color: Color) {
        self.block(x, w, from, to, color);
        self.block(1.0 - x - w, w, from, to, color);
    }
    fn wire(&mut self, x0: f32, y0: f32, x1: f32, y1: f32, color: Color, width: f32) {
        let a = self.a;
        let y = |y: f32| self.base - a.h * y;
        for (from, way) in [(a.x, a.w), (a.right(), -a.w)] {
            let (x0, x1) = (from + way * x0, from + way * x1);
            self.c.line(x0, y(y0), x1, y(y1), color, pen(width));
        }
    }
}

fn scene(c: &mut Canvas, a: Rect, g: &GridRunner) {
    let (high, low) = match g.stage {
        0 => (0xFF07_0B1A, 0xFF1C_1940),
        1 => (0xFF0C_101C, 0xFF2E_2118),
        2 => (0xFF0D_071C, 0xFF33_123D),
        _ => (0xFF03_0612, 0xFF0C_243B),
    };
    let base = down(a, HORIZON);
    let sky = Rect::new(a.x, a.y, a.w, base - a.y);
    c.rect(sky, Paint::down(a.y, base, &[high, low]));
    let rail = g.now().rail;
    let wave = |quick: f32, i: usize| (g.time * quick + i as f32).sin();
    let mut city = City { c, a, base };
    match g.scene {
        Scene::Towers => {
            for (x, w, h) in [(0.0, 0.08, 0.25), (0.07, 0.07, 0.19), (0.13, 0.08, 0.28)] {
                city.both(x, w, 0.0, h, FAR);
            }
            let towers = [
                (0.01, 0.055, 0.18),
                (0.08, 0.055, 0.24),
                (0.145, 0.045, 0.14),
            ];
            for (i, (x, w, h)) in towers.into_iter().enumerate() {
                let color = if i % 2 == 0 { PINK } else { rail };
                city.both(x, w, 0.0, h, NEAR);
                city.both(x, w, h - 0.006, h, color);
                let lit = fade(color, 0.7);
                city.both(x + w * 0.22, 0.004, 0.02, h - 0.02, lit);
                city.both(x + w * 0.55, w * 0.35, h - 0.046, h - 0.04, lit);
                city.both(x + w * 0.55, w * 0.3, h - 0.096, h - 0.09, lit);
            }
        }
        Scene::Villas => {
            city.both(0.0, 0.2, 0.0, 0.16, FAR);
            city.both(0.0, 0.2, 0.0, 0.1, NEAR);
            city.both(0.02, 0.16, 0.1, 0.14, 0xFF2A_2648);
            city.both(0.014, 0.172, 0.038, 0.055, CYAN);
            city.both(0.02, 0.16, 0.102, 0.11, PINK);
            for x in [0.04, 0.14] {
                city.wire(x, 0.1, x, 0.21, TEAL, 1.5);
                for (dx, dy) in [
                    (-0.033, 0.014),
                    (-0.016, 0.02),
                    (0.016, 0.02),
                    (0.033, 0.014),
                ] {
                    city.wire(x, 0.21, x + dx, 0.21 - dy, PINK, 1.5);
                }
            }
        }
        Scene::Hood => {
            for i in 0..3 {
                let x = 0.065 * i as f32;
                let h = 0.12 + i as f32 * 0.045;
                let color = if i % 2 == 0 { 0xFFFF_2A85 } else { CYAN };
                city.both(x, 0.062, 0.0, h, NEAR);
                city.both(x + 0.008, 0.046, h - 0.021, h - 0.014, color);
                city.both(x + 0.011, 0.04, 0.047, 0.055, AMBER);
            }
        }
        Scene::Docks => {
            let slate = 0xFF47_5569;
            city.wire(0.05, 0.0, 0.05, 0.25, slate, 2.5);
            city.wire(0.12, 0.0, 0.05, 0.22, slate, 2.5);
            city.wire(0.01, 0.21, 0.21, 0.28, slate, 2.5);
            city.both(0.01, 0.16, 0.0, 0.07, NEAR);
            city.both(0.195, 0.012, 0.268, 0.28, rail);
        }
        Scene::Foundry => {
            for (i, x) in [0.02, 0.09].into_iter().enumerate() {
                let h = 0.22 + i as f32 * 0.06;
                let heat = 0.55 + 0.27 * wave(5.0, i);
                city.both(x, 0.052, 0.0, h, NEAR);
                city.both(
                    x + 0.005,
                    0.042,
                    h - 0.005,
                    h + 0.011,
                    fade(0xFFFF_6B00, heat),
                );
            }
            city.both(0.01, 0.16, 0.075, 0.09, rail);
        }
        Scene::Maglev => {
            city.both(0.02, 0.08, 0.0, 0.2, FAR);
            city.both(0.0, 0.2, 0.117, 0.123, rail);
            let x = 0.02 + 0.12 * (0.5 + 0.5 * wave(0.7, 0));
            city.both(x, 0.06, 0.123, 0.15, 0xFF9F_B0C4);
        }
        Scene::Plaza | Scene::Holo => {
            for (i, x) in [0.01, 0.085].into_iter().enumerate() {
                let h = 0.25 + i as f32 * 0.06;
                city.both(x, 0.068, 0.0, h, NEAR);
                city.both(x + 0.031, 0.007, 0.0, h - 0.01, rail);
            }
            if g.scene == Scene::Holo {
                let lit = 0.55 + 0.23 * wave(4.0, 0);
                for (x, y, color) in [(0.02, 0.12, TEAL), (0.83, 0.14, rail)] {
                    let top = base - a.h * (y + 0.1);
                    let on = Rect::new(a.x + a.w * x, top, a.w * 0.15, a.h * 0.1);
                    city.c.frame(on, 4.0, fade(color, lit), 1.5);
                }
            }
        }
        Scene::Citadel => {
            city.both(0.0, 0.16, 0.0, 0.26, FAR);
            let sweep = wave(1.6, 0) * 0.14;
            for (from, way) in [(a.x, a.w), (a.right(), -a.w)] {
                let x = |x: f32| from + way * x;
                let ray = [
                    (x(0.08), base - a.h * 0.24),
                    (x(0.12 + sweep), a.y),
                    (x(0.2 + sweep), a.y),
                ];
                city.c.poly(&ray, fade(rail, 0.18));
            }
        }
        Scene::Orbital => {
            for (x, y) in [
                (0.04, 0.14),
                (0.11, 0.21),
                (0.17, 0.16),
                (0.84, 0.15),
                (0.91, 0.23),
                (0.96, 0.13),
            ] {
                city.c.circle(a.x + a.w * x, a.y + a.h * y, 1.3, WHITE);
            }
            city.wire(0.08, 0.0, 0.08, 0.24, rail, 1.5);
        }
        Scene::Tunnel | Scene::Core => {
            let every = a.h * 0.055;
            let mut y = (g.side * a.h) % every;
            while y < base - a.y {
                for x in [a.x, a.x + a.w * 0.78] {
                    let line = Rect::new(x, a.y + y, a.w * 0.22, 1.5);
                    city.c.rect(line, fade(rail, 0.43));
                }
                y += every;
            }
            if g.scene == Scene::Core {
                for x in [0.06, 0.14] {
                    city.wire(x, 0.0, x, HORIZON, fade(TEAL, 0.35), 1.5);
                }
            }
        }
    }
}
