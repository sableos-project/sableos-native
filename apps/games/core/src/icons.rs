//! A picture for each game, 100 by 100, for the list and the title menu.

use crate::canvas::{
    fade, pen, round_pen, text, Canvas, Paint, Path, Rect, FILL, GOLD, TEAL, WHITE,
};
use crate::catalog;

pub fn draw(id: &str) -> Vec<u8> {
    let mut c = Canvas::new(100.0, 100.0);
    if let Some(spec) = catalog::find(id) {
        let tile = Rect::new(2.0, 2.0, 96.0, 96.0);
        let top = crate::canvas::mix(spec.field, spec.accent, 0.38);
        c.round(tile, 20.0, Paint::down(0.0, 100.0, &[top, spec.field]));
        c.frame(tile, 20.0, fade(spec.accent, 0.7), 1.5);
        picture(id, &mut c);
    }
    c.out
}

fn card(c: &mut Canvas, x: f32, y: f32, turn: f32, rank: &str, suit: u8) {
    let ink = if suit == 1 || suit == 2 {
        0xFFD6_304A
    } else {
        0xFF1B_1F2E
    };
    c.keep(|c| {
        c.turn(turn, x, y);
        let r = Rect::new(x - 17.0, y - 24.0, 34.0, 48.0);
        c.round(r, 5.0, WHITE);
        c.frame(r, 5.0, 0xFF9A_A3B8, 1.0);
        c.text(rank, r.x + 4.0, r.y + 10.0, text(14.0, ink).bold());
        c.suit(suit, x, y + 6.0, 11.0, ink);
    });
}

fn picture(id: &str, c: &mut Canvas) {
    let square = |c: &mut Canvas, x: f32, y: f32, s: f32, color: u32| {
        c.round(Rect::new(x, y, s - 1.5, s - 1.5), s * 0.2, color);
    };
    match id {
        "snake" => {
            for (x, y) in [(22, 62), (36, 62), (50, 62), (50, 48), (50, 34), (64, 34)] {
                square(c, x as f32, y as f32, 14.0, 0xFF2E_9E4C);
            }
            square(c, 64.0, 34.0, 14.0, 0xFF8B_E04E);
            c.circle(73.0, 38.0, 2.0, 0xFF0D_2418);
            c.circle(73.0, 43.5, 2.0, 0xFF0D_2418);
            c.circle(76.0, 68.0, 7.0, 0xFFFF_5A4E);
        }
        "blocks" => {
            let bricks = [
                (0, 3, 0),
                (1, 3, 0),
                (2, 3, 1),
                (3, 3, 1),
                (0, 2, 2),
                (2, 2, 1),
                (3, 2, 1),
                (1, 0, 3),
                (1, 1, 3),
                (2, 1, 3),
            ];
            let colors = [0xFF7A_A2FF, GOLD, 0xFFFF_5A8A, 0xFF8B_E04E];
            for (x, y, k) in bricks {
                square(
                    c,
                    20.0 + x as f32 * 15.0,
                    20.0 + y as f32 * 15.0,
                    15.0,
                    colors[k],
                );
            }
        }
        "bricks" => {
            let colors = [0xFFFF_5A8A, 0xFFFF_8A3D, GOLD];
            for (row, color) in colors.iter().enumerate() {
                for col in 0..4 {
                    let r = Rect::new(
                        16.0 + col as f32 * 17.5,
                        20.0 + row as f32 * 10.0,
                        15.5,
                        8.0,
                    );
                    c.round(r, 2.0, *color);
                }
            }
            c.circle(56.0, 62.0, 5.0, WHITE);
            c.round(Rect::new(34.0, 76.0, 34.0, 7.0), 3.5, TEAL);
        }
        "sudoku" => {
            let g = Rect::new(20.0, 20.0, 60.0, 60.0);
            c.round(g, 5.0, 0xFF18_223F);
            for i in 1..3 {
                let d = i as f32 * 20.0;
                c.line(20.0 + d, 20.0, 20.0 + d, 80.0, 0xFF7A_8BC0, pen(1.5));
                c.line(20.0, 20.0 + d, 80.0, 20.0 + d, 0xFF7A_8BC0, pen(1.5));
            }
            c.frame(g, 5.0, 0xFF7A_8BC0, 2.0);
            for (n, x, y, ink) in [
                ("5", 30.0, 30.0, WHITE),
                ("3", 50.0, 50.0, GOLD),
                ("9", 70.0, 30.0, WHITE),
                ("7", 30.0, 70.0, 0xFF7A_D7FF),
            ] {
                c.text(n, x, y, text(15.0, ink).bold().centre());
            }
        }
        "minesweeper" => {
            c.circle(50.0, 52.0, 20.0, 0xFF0F_1528);
            for i in 0..4 {
                let a = (i as f32 * 45.0).to_radians();
                let (x, y) = (a.cos() * 30.0, a.sin() * 30.0);
                let p = round_pen(6.0);
                c.line(50.0 - x, 52.0 - y, 50.0 + x, 52.0 + y, 0xFF0F_1528, p);
            }
            c.circle(43.0, 45.0, 5.0, WHITE);
        }
        "solitaire" => {
            card(c, 36.0, 48.0, -14.0, "K", 0);
            card(c, 62.0, 52.0, 10.0, "A", 1);
        }
        "words" => {
            for (i, (l, fill)) in [
                ("S", 0xFF2F_D0B5),
                ("A", 0xFFFF_8A3D),
                ("B", 0xFF5A_5F70),
                ("L", 0xFF2F_D0B5),
            ]
            .iter()
            .enumerate()
            {
                let r = Rect::new(
                    20.0 + (i % 2) as f32 * 31.0,
                    20.0 + (i / 2) as f32 * 31.0,
                    28.0,
                    28.0,
                );
                c.round(r, 5.0, *fill);
                c.text(l, r.cx(), r.cy(), text(18.0, WHITE).bold().centre());
            }
        }
        _ => {
            let mut p = Path::new();
            p.to(38.0, 30.0).line(72.0, 50.0).line(38.0, 70.0).close();
            c.path(&p, WHITE, FILL);
        }
    }
}
