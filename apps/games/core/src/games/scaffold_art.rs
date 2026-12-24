//! How Scaffold looks: a building site at dusk, in the field's own units.

use super::scaffold::{ball_at, Scaffold, State, Thing, BALL_FROM, BALL_SIZE, BALL_TAKES, HEARTS};
use super::scaffold_levels::{Floor, Kind, Level, Lift, GROUND, HEIGHT, WIDTH};
use crate::canvas::{
    fade, pen, round_pen, text, Canvas, Color, Paint, Path, Rect, FILL, TEAL, WHITE,
};

const NIGHT: Color = 0xFF12_1A38;
const DUSK: Color = 0xFF2D_2B5A;
const GLOW: Color = 0xFFC8_603C;
const SKYLINE: Color = 0xFF1C_2346;
const LATTICE: Color = 0xCC3B_4672;
const HAZARD: Color = 0xFFFF_C72C;
const DARK: Color = 0xFF14_1A2E;
const STEEL: Color = 0xFF9F_B0C4;
const LIGHT: Color = 0xFFC9_D4E2;
const HEART: Color = 0xFFFF_5A4D;
const DECK: f32 = 14.0;
const CELL: f32 = 30.0;

/// Where the field goes: its left edge, and how big a unit is. It stands on
/// the bottom of the board.
pub fn fit(area: Rect) -> (f32, f32) {
    let s = (area.w / WIDTH).min(area.h / HEIGHT);
    (area.cx() - WIDTH * s / 2.0, s)
}

pub fn draw(c: &mut Canvas, area: Rect, g: &Scaffold) {
    let (left, s) = fit(area);
    let top = area.bottom() - HEIGHT * s;
    c.keep(|c| {
        c.clip(area);
        c.rect(
            area,
            Paint::down(area.y, area.bottom(), &[NIGHT, DUSK, GLOW]),
        );
        c.shift(left, top);
        c.scale(s, s);
        // The town goes on to both sides of the field.
        for x in [-WIDTH, 0.0, WIDTH] {
            c.keep(|c| {
                c.shift(x, 0.0);
                c.path(&skyline(), SKYLINE, FILL);
            });
        }
        let side = left / s + 2.0;
        for x in [-side, WIDTH] {
            c.rect(Rect::new(x, GROUND, side, HEIGHT - GROUND), 0xFF36_3949);
        }
        field(c, g);
    });
}

fn skyline() -> Path {
    let mut p = Path::new();
    p.to(0.0, HEIGHT);
    let roofs = [
        (40.0, 430.0),
        (46.0, 360.0),
        (34.0, 450.0),
        (56.0, 320.0),
        (40.0, 470.0),
        (54.0, 390.0),
        (40.0, 490.0),
        (50.0, 320.0),
        (56.0, 490.0),
        (50.0, 380.0),
        (44.0, 500.0),
        (60.0, 430.0),
        (150.0, 430.0),
    ];
    let mut x = 0.0;
    for (w, y) in roofs {
        p.line(x, y);
        x += w;
        p.line(x, y);
    }
    p.line(WIDTH, HEIGHT).close();
    p
}

fn field(c: &mut Canvas, g: &Scaffold) {
    let plan = g.plan();
    lattices(c, plan);
    if plan.ball {
        crane(c, g.time);
    }
    for f in plan.floors {
        floor(c, plan, f);
    }
    for (lift, hoist) in plan.lifts.iter().zip(&g.hoists) {
        shaft(c, lift, hoist.y);
    }
    for (x, top, bottom) in plan.ladders {
        ladder(c, *x, *top, *bottom);
    }
    for ((x, y), got) in plan.bolts.iter().zip(&g.bolts_got) {
        if !got {
            bolt(c, *x, *y);
        }
    }
    for ((x, y), got) in plan.hats.iter().zip(&g.hats_got) {
        if !got {
            hat(c, *x, *y, 1.9);
        }
    }
    juno(c, g);
    clunk(c, g);
    for t in &g.things {
        thing(c, t);
    }
    if plan.ball {
        let (x, y) = ball_at(g.time);
        c.line(BALL_FROM.0, BALL_FROM.1, x, y, LIGHT, pen(3.0));
        c.circle(x, y, BALL_SIZE, 0xFF2B_3150);
        c.ring(x, y, BALL_SIZE, STEEL, 3.0);
    }
    let blink = g.safe > 0.0 && ((g.time * 14.0) as i32) % 2 == 0;
    if !blink {
        pip(c, g);
    }
    // Hearts and hats, on the ground under it all.
    for i in 0..HEARTS {
        let color = if i < g.hearts {
            HEART
        } else {
            fade(HEART, 0.25)
        };
        c.heart(26.0 + i as f32 * 34.0, 652.0, 13.0, color);
    }
    for i in 0..g.hats {
        hat(c, 150.0 + i as f32 * 36.0, 658.0, 1.3);
    }
    if g.time < 2.2 {
        let alpha = 1.0 - (g.time - 1.4).max(0.0) / 0.8;
        c.round(
            Rect::new(120.0, 300.0, 480.0, 70.0),
            14.0,
            fade(0xD90C_1020, alpha),
        );
        let title = format!("{}. {}", g.level + 1, plan.name);
        let t = text(32.0, fade(HAZARD, alpha)).bold().centre();
        c.text(&title, 360.0, 335.0, t);
    }
}

fn lattices(c: &mut Canvas, plan: &Level) {
    let mut p = Path::new();
    let mut fill = |x0: f32, y0: f32, x1: f32, y1: f32| {
        let (cols, rows) = ((x1 - x0) / CELL, (y1 - y0) / CELL);
        for row in 0..(rows + 0.02) as usize {
            for col in 0..(cols + 0.02) as usize {
                let (x, y) = (x0 + col as f32 * CELL, y0 + row as f32 * CELL);
                p.to(x, y).line(x + CELL, y + CELL);
                p.to(x + CELL, y).line(x, y + CELL);
            }
        }
    };
    if !plan.concrete {
        for f in plan.floors.iter().filter(|f| f.y < GROUND) {
            fill(f.from, f.y + DECK, f.to, plan.under(f));
        }
    }
    if plan.ball {
        fill(460.0, 64.0, 510.0, GROUND);
        fill(60.0, 34.0, 700.0, 64.0);
    }
    c.path(&p, LATTICE, pen(2.0));
}

fn floor(c: &mut Canvas, plan: &Level, f: &Floor) {
    let w = f.to - f.from;
    let bottom = plan.under(f);
    if f.y == GROUND {
        c.rect(Rect::new(f.from, f.y, w, HEIGHT - f.y), 0xFF44_475A);
        stripes(c, f.from, f.y, f.to, 6.0);
    } else if f.stair {
        c.rect(Rect::new(f.from, f.y, w, bottom - f.y), 0xFF9A_9CAB);
        c.rect(Rect::new(f.from, f.y, w, 3.0), 0xFFB5_B8C6);
    } else if plan.concrete {
        let mut x = f.from + 40.0;
        while x < f.to - 8.0 {
            let post = Rect::new(x, f.y + 16.0, 16.0, bottom - f.y - 16.0);
            c.rect(post, 0xFF5D_6178);
            x += 240.0;
        }
        c.rect(Rect::new(f.from, f.y, w, 16.0), 0xFF8D_8F9C);
        c.rect(Rect::new(f.from, f.y, w, 3.0), 0xFFB5_B8C6);
    } else {
        c.rect(Rect::new(f.from, f.y, w, DECK), 0xFFC9_8F4E);
        c.rect(Rect::new(f.from, f.y, w, 3.0), 0xFFE0_AA6A);
        c.rect(Rect::new(f.from, f.y + 11.0, w, 3.0), 0xFF8A_5A2B);
        let mut x = f.from + 24.0;
        while x < f.to {
            c.rect(Rect::new(x, f.y, 1.5, DECK), 0xFF8A_5A2B);
            x += 24.0;
        }
    }
}

fn stripes(c: &mut Canvas, from: f32, y: f32, to: f32, h: f32) {
    c.rect(Rect::new(from, y, to - from, h), DARK);
    let mut x = from;
    while x < to {
        c.rect(Rect::new(x, y, (to - x).min(14.0), h), HAZARD);
        x += 28.0;
    }
}

fn ladder(c: &mut Canvas, x: f32, top: f32, bottom: f32) {
    let mut y = top + 5.0;
    while y < bottom - 3.0 {
        c.rect(Rect::new(x - 7.0, y, 14.0, 3.0), LIGHT);
        y += 14.0;
    }
    for left in [x - 10.0, x + 7.0] {
        c.rect(Rect::new(left, top, 3.0, bottom - top), STEEL);
    }
}

fn shaft(c: &mut Canvas, lift: &Lift, y: f32) {
    let top = lift.stops.iter().copied().fold(f32::MAX, f32::min);
    let bottom = lift.stops.iter().copied().fold(0.0, f32::max);
    let h = bottom - top;
    c.rect(
        Rect::new(lift.from, top, lift.to - lift.from, h),
        0x990F_1530,
    );
    c.rect(Rect::new(lift.from - 1.0, top, 3.0, h), STEEL);
    c.rect(Rect::new(lift.to - 2.0, top, 3.0, h), STEEL);
    stripes(c, lift.from, y, lift.to, 10.0);
    let mid = (lift.from + lift.to) / 2.0;
    for way in [-1.0, 1.0] {
        let head = [
            (mid, y + 34.0 * way),
            (mid - 8.0, y + 22.0 * way),
            (mid + 8.0, y + 22.0 * way),
        ];
        c.poly(&head, HAZARD);
    }
}

fn crane(c: &mut Canvas, time: f32) {
    c.rect(Rect::new(60.0, 62.0, 640.0, 4.0), STEEL);
    c.round(Rect::new(BALL_FROM.0 - 12.0, 64.0, 24.0, 14.0), 2.0, HAZARD);
    // Where it will be half a swing on.
    let (x, y) = ball_at(time + BALL_TAKES / 2.0);
    c.line(BALL_FROM.0, BALL_FROM.1, x, y, fade(STEEL, 0.25), pen(2.0));
    c.circle(x, y, BALL_SIZE, 0x4D4B_5370);
}

fn bolt(c: &mut Canvas, x: f32, y: f32) {
    let s = 2.6;
    let nut = [
        (0.0, -7.0),
        (6.0, -3.5),
        (6.0, 3.5),
        (0.0, 7.0),
        (-6.0, 3.5),
        (-6.0, -3.5),
    ]
    .map(|(a, b)| (x + a * s, y + b * s));
    c.poly(&nut, HAZARD);
    c.path(&Path::poly(&nut), 0xFF8A_5A00, pen(1.6 * s));
    c.circle(x, y, 2.6 * s, 0xFF8A_5A00);
    c.circle(x - 1.6 * s, y - 3.4 * s, 1.2 * s, 0xFFFF_E9A0);
}

/// Half a circle, flat side down.
fn dome(c: &mut Canvas, x: f32, y: f32, r: f32, color: Color) {
    let on = Rect::new(x - r, y - r, r * 2.0, r * 2.0);
    c.arc(on, 180.0, 180.0, true, color, FILL);
}

fn hat(c: &mut Canvas, x: f32, y: f32, s: f32) {
    dome(c, x, y, 10.0 * s, TEAL);
    let brim = Rect::new(x - 12.0 * s, y - s, 24.0 * s, 3.0 * s);
    c.round(brim, 1.5 * s, 0xFF1E_9C86);
}

fn pip(c: &mut Canvas, g: &Scaffold) {
    let step = ((g.time * 10.0) as i32) % 2 == 0;
    let climbing = g.ladder.is_some();
    c.keep(|c| {
        c.shift(g.x, g.y);
        c.scale(1.1 * g.facing, 1.1);
        let lift = match (g.moving && !climbing, step) {
            (true, true) => (2.0, 0.0),
            (true, false) => (0.0, 2.0),
            _ => (0.0, 0.0),
        };
        c.round(
            Rect::new(-8.0, -14.0 + lift.0, 7.0, 14.0 - lift.0),
            2.0,
            0xFF2A_3B7A,
        );
        c.round(
            Rect::new(1.0, -14.0 + lift.1, 7.0, 14.0 - lift.1),
            2.0,
            0xFF2A_3B7A,
        );
        for x in [-10.0, 1.0] {
            c.round(Rect::new(x, -3.0, 9.0, 4.0), 2.0, 0xFF3B_2A20);
        }
        c.round(Rect::new(-10.0, -30.0, 20.0, 18.0), 5.0, 0xFFFF_6B2C);
        c.rect(Rect::new(-10.0, -23.0, 20.0, 3.0), 0xFFFF_E27A);
        let hands = match (climbing, step) {
            (true, true) => (-42.0, -36.0),
            (true, false) => (-36.0, -42.0),
            _ => (-20.0, -20.0),
        };
        c.circle(-11.0, hands.0, 4.0, TEAL);
        c.circle(11.0, hands.1, 4.0, TEAL);
        c.circle(0.0, -38.0, 9.0, 0xFFF2_B88C);
        dome(c, 0.0, -40.0, 10.0, HAZARD);
        c.round(Rect::new(-12.0, -41.0, 24.0, 3.0), 1.5, 0xFFE0_A800);
        if !climbing {
            c.circle(3.0, -37.0, 1.5, DARK);
        }
        if g.hats > 0 {
            c.frame(
                Rect::new(-14.0, -52.0, 28.0, 54.0),
                12.0,
                fade(TEAL, 0.45),
                1.5,
            );
        }
    });
}

fn juno(c: &mut Canvas, g: &Scaffold) {
    let (x, y) = g.plan().juno;
    let wave = (g.time * 6.0).sin() * 3.0;
    c.keep(|c| {
        c.shift(x, y);
        c.scale(1.4, 1.4);
        let skin = 0xFFC9_8A60;
        for left in [-6.0, 1.0] {
            c.rect(Rect::new(left, -14.0, 5.0, 14.0), 0xFF3A_3F66);
        }
        c.line(-9.0, -27.0, -17.0, -42.0 + wave, skin, round_pen(4.0));
        c.line(9.0, -27.0, 17.0, -42.0 - wave, skin, round_pen(4.0));
        c.round(Rect::new(-9.0, -30.0, 18.0, 17.0), 5.0, 0xFFF4_F0E6);
        c.rect(Rect::new(-9.0, -22.0, 18.0, 3.0), TEAL);
        c.round(Rect::new(-9.0, -46.0, 18.0, 17.0), 8.0, 0xFF2A_1A14);
        c.circle(0.0, -37.0, 7.0, skin);
        dome(c, 0.0, -39.0, 9.0, TEAL);
    });
    if g.state == State::Playing {
        let on = Rect::new((x - 42.0).clamp(2.0, WIDTH - 86.0), y - 114.0, 84.0, 36.0);
        c.round(on, 12.0, WHITE);
        let tip = y - 79.0;
        c.poly(
            &[(x - 6.0, tip), (x - 2.0, tip + 12.0), (x + 8.0, tip)],
            WHITE,
        );
        let says = if g.plan().ball { "Pip!" } else { "Help!" };
        c.text(says, on.cx(), on.cy(), text(23.0, DARK).bold().centre());
    }
}

fn clunk(c: &mut Canvas, g: &Scaffold) {
    let (x, y) = g.plan().clunk;
    let up = if g.thrown < 0.4 { -10.0 } else { 0.0 };
    let flip = if g.plan().flipped { -1.3 } else { 1.3 };
    c.keep(|c| {
        c.shift(x, y);
        c.scale(flip, 1.3);
        let (body, eye, arm) = (0xFF2B_3150, 0xFFFF_4D3D, 0xFFE0_9A00);
        c.round(Rect::new(-26.0, -8.0, 52.0, 8.0), 4.0, body);
        for x in [-18.0, 0.0, 18.0] {
            c.circle(x, -4.0, 3.0, 0xFF58_6088);
        }
        c.round(Rect::new(-22.0, -40.0, 44.0, 32.0), 6.0, HAZARD);
        c.rect(Rect::new(-22.0, -20.0, 44.0, 6.0), body);
        c.round(Rect::new(-14.0, -36.0, 28.0, 12.0), 3.0, DARK);
        c.circle(-5.0, -30.0, 3.0, eye);
        c.circle(6.0, -30.0, 3.0, eye);
        let mut claw = Path::new();
        claw.to(22.0, -30.0)
            .line(38.0, -42.0 + up)
            .line(44.0, -34.0 + up);
        c.path(&claw, arm, pen(5.0));
        c.rect(Rect::new(-2.0, -48.0, 4.0, 8.0), arm);
        c.circle(0.0, -50.0, 3.0, eye);
    });
}

fn thing(c: &mut Canvas, t: &Thing) {
    const S: f32 = 1.5;
    if t.warn > 0.0 {
        let (x, y) = (t.x, t.lands);
        c.poly(
            &[(x, y - 24.0), (x - 12.0, y - 2.0), (x + 12.0, y - 2.0)],
            HAZARD,
        );
        c.rect(Rect::new(x - 1.5, y - 17.0, 3.0, 8.0), DARK);
        c.rect(Rect::new(x - 1.5, y - 7.0, 3.0, 3.0), DARK);
    }
    c.keep(|c| {
        c.shift(t.x, t.y);
        c.scale(S, S);
        match t.kind {
            Kind::Pipe => {
                c.shift(0.0, -11.0);
                c.turn(t.angle.to_degrees(), 0.0, 0.0);
                c.circle(0.0, 0.0, 11.0, 0xFF7F_8DA1);
                c.ring(0.0, 0.0, 11.0, LIGHT, 2.0);
                c.circle(0.0, 0.0, 6.0, 0xFF2A_3150);
                c.rect(Rect::new(-1.0, -11.0, 2.0, 6.0), HAZARD);
            }
            Kind::Spool => {
                c.shift(0.0, -12.0);
                c.turn(t.angle.to_degrees(), 0.0, 0.0);
                c.circle(0.0, 0.0, 12.0, 0xFFE0_7A2E);
                c.ring(0.0, 0.0, 12.0, 0xFFFF_B066, 2.0);
                c.circle(0.0, 0.0, 5.0, 0xFF5A_2F10);
                for (x, y) in [(0.0, 1.0), (1.0, 0.0), (0.0, -1.0), (-1.0, 0.0)] {
                    let (a, b) = (5.0, 10.0);
                    c.line(x * a, y * a, x * b, y * b, 0xFF5A_2F10, pen(2.0));
                }
            }
            Kind::Cart => {
                c.shift(0.0, -8.0);
                c.scale(-t.dir, 1.0);
                let tub = [(-16.0, -12.0), (12.0, -12.0), (8.0, 2.0), (-10.0, 2.0)];
                c.poly(&tub, 0xFF2F_A6D0);
                c.line(-16.0, -12.0, -24.0, -16.0, STEEL, pen(3.0));
                c.circle(14.0, 2.0, 6.0, 0xFF22_2A45);
                c.ring(14.0, 2.0, 6.0, STEEL, 2.0);
                c.rect(Rect::new(-10.0, 2.0, 3.0, 6.0), STEEL);
            }
            Kind::Brick => {
                c.shift(0.0, -4.0);
                c.turn(-14.0, 0.0, 0.0);
                c.round(Rect::new(-10.0, -5.5, 20.0, 11.0), 2.0, 0xFFC4_553A);
                c.rect(Rect::new(-10.0, -0.5, 20.0, 1.0), 0xFF7D_2F1E);
            }
        }
    });
}
