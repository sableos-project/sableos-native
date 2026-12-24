//! A picture for each game, 100 by 100, for the list and the title menu.

use crate::canvas::{
    fade, pen, round_pen, text, Canvas, Paint, Path, Rect, FILL, GOLD, TEAL, WHITE,
};
use crate::catalog;
use crate::games::boards::COLORS;
use crate::games::cards;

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

fn back(c: &mut Canvas, x: f32, y: f32, turn: f32) {
    c.keep(|c| {
        c.turn(turn, x, y);
        cards::back(c, Rect::new(x - 17.0, y - 24.0, 34.0, 48.0), false);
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
        "ludo" => {
            let yard = [
                (20.0, 20.0, 0),
                (56.0, 20.0, 1),
                (56.0, 56.0, 2),
                (20.0, 56.0, 3),
            ];
            c.round(Rect::new(17.0, 17.0, 66.0, 66.0), 7.0, 0xFFFB_F6EC);
            for (x, y, k) in yard {
                c.round(Rect::new(x, y, 24.0, 24.0), 4.0, COLORS[k]);
                c.circle(x + 12.0, y + 12.0, 6.5, WHITE);
            }
            let (l, m, h) = (45.0, 50.0, 55.0);
            let ways = [
                [(l, l), (h, l), (m, m)],
                [(h, l), (h, h), (m, m)],
                [(h, h), (l, h), (m, m)],
                [(l, h), (l, l), (m, m)],
            ];
            for (k, way) in ways.iter().enumerate() {
                c.poly(way, COLORS[(k + 1) % 4]);
            }
        }
        "snakesladders" => {
            let wood = 0xFFE0_B06A;
            for x in [24.0, 40.0] {
                c.line(x, 80.0, x + 14.0, 20.0, wood, round_pen(4.0));
            }
            for i in 0..5 {
                let y = 72.0 - i as f32 * 11.0;
                let x = 24.0 + (80.0 - y) * 14.0 / 60.0;
                c.line(x, y, x + 16.0, y, wood, round_pen(3.0));
            }
            let mut snake = Path::new();
            snake
                .to(66.0, 28.0)
                .cubic(88.0, 42.0, 48.0, 52.0, 68.0, 64.0)
                .quad(80.0, 72.0, 64.0, 80.0);
            c.path(&snake, 0xFF2E_9E4C, round_pen(8.0));
            c.circle(65.0, 26.0, 7.5, 0xFF5C_C878);
            for dx in [-3.0, 3.0] {
                c.circle(65.0 + dx, 24.5, 1.9, 0xFF0D_2418);
            }
        }
        "callbreak" => {
            for (x, turn, rank) in [(32.0, -16.0, "Q"), (50.0, 0.0, "K"), (68.0, 16.0, "A")] {
                card(c, x, 52.0 + f32::abs(turn) * 0.2, turn, rank, 0);
            }
        }
        "judgement" => {
            card(c, 38.0, 50.0, -8.0, "A", 1);
            c.circle(66.0, 58.0, 17.0, GOLD);
            c.text("3", 66.0, 58.0, text(23.0, 0xFF1C_0913).bold().centre());
        }
        "twothreefive" => {
            for (x, turn, rank, suit) in [
                (30.0, -14.0, "2", 2),
                (50.0, 0.0, "3", 0),
                (70.0, 14.0, "5", 1),
            ] {
                card(c, x, 52.0 + f32::abs(turn) * 0.25, turn, rank, suit);
            }
        }
        "mendicot" => {
            card(c, 36.0, 48.0, -12.0, "10", 0);
            card(c, 62.0, 52.0, 12.0, "10", 1);
        }
        "teenpatti" => {
            card(c, 34.0, 44.0, -14.0, "A", 0);
            card(c, 62.0, 44.0, 12.0, "A", 1);
            for (x, y) in [(38.0, 76.0), (62.0, 76.0), (50.0, 70.0)] {
                c.circle(x, y, 11.0, GOLD);
                c.ring(x, y, 7.0, 0xFF8C_1D3F, 2.5);
            }
        }
        "rummy" => {
            for (x, turn, rank) in [(32.0, -16.0, "J"), (50.0, 0.0, "Q"), (68.0, 16.0, "K")] {
                card(c, x, 52.0 + f32::abs(turn) * 0.2, turn, rank, 1);
            }
        }
        "filmi" => {
            // A clapperboard.
            c.round(Rect::new(20.0, 42.0, 60.0, 38.0), 5.0, 0xFF1B_1F2E);
            c.frame(Rect::new(20.0, 42.0, 60.0, 38.0), 5.0, WHITE, 2.0);
            c.keep(|c| {
                c.turn(-12.0, 21.0, 40.0);
                c.round(Rect::new(20.0, 29.0, 60.0, 11.0), 2.0, WHITE);
                for i in 0..4 {
                    let x = 24.0 + i as f32 * 15.0;
                    let stripe = [
                        (x, 40.0),
                        (x + 7.0, 40.0),
                        (x + 12.0, 29.0),
                        (x + 5.0, 29.0),
                    ];
                    c.poly(&stripe, 0xFF1B_1F2E);
                }
            });
            c.star(50.0, 62.0, 12.0, GOLD, true);
        }
        "bluff" => {
            for turn in [-18.0, 4.0] {
                back(c, 40.0, 54.0, turn);
            }
            card(c, 62.0, 46.0, 14.0, "A", 0);
            c.text("?", 38.0, 53.0, text(26.0, GOLD).bold().centre());
        }
        "donkey" => {
            // The spoon everybody wants.
            c.line(50.0, 48.0, 50.0, 82.0, 0xFFC4_CEDA, round_pen(6.5));
            let bowl = Rect::new(35.0, 16.0, 30.0, 42.0);
            let steel = [0xFFFF_FFFF, 0xFFB7_C2D0, 0xFF7E_8A9C];
            c.oval(bowl, Paint::line(35.0, 16.0, 65.0, 58.0, &steel), FILL);
        }
        "gulamchoor" => {
            back(c, 34.0, 50.0, -12.0);
            card(c, 60.0, 50.0, 10.0, "J", 0);
        }
        "melons" => {
            let whole = Rect::default();
            c.image(
                "melons_slingshot.png",
                whole,
                Rect::new(8.0, 26.0, 52.0, 63.0),
                1.0,
            );
            c.image(
                "melons_melon_ready_1.png",
                whole,
                Rect::new(38.0, 14.0, 52.0, 54.0),
                1.0,
            );
        }
        "gridrunner" => {
            let road = [(34.0, 14.0), (66.0, 14.0), (90.0, 88.0), (10.0, 88.0)];
            c.poly(&road, 0xFF1C_2545);
            for (x0, x1) in [(34.0, 10.0), (66.0, 90.0)] {
                c.line(x0, 14.0, x1, 88.0, 0xFF00_E5FF, round_pen(4.0));
            }
            for (y, h) in [(18.0, 9.0), (34.0, 11.0), (72.0, 14.0)] {
                c.rect(Rect::new(48.5, y, 3.0, h), 0x99FF_FFFF);
            }
            c.image(
                "grid_viper.png",
                Rect::default(),
                Rect::new(33.0, 32.0, 34.0, 53.0),
                1.0,
            );
        }
        "scaffold" => {
            for (y, from) in [(74.0, 14.0), (48.0, 26.0)] {
                c.rect(Rect::new(from, y, 60.0, 6.0), 0xFFC9_8F4E);
            }
            for x in [62.0, 74.0] {
                c.line(x, 48.0, x, 74.0, 0xFF9F_B0C4, pen(3.0));
            }
            for y in [54.0, 61.0, 68.0] {
                c.line(62.0, y, 74.0, y, 0xFFC9_D4E2, pen(2.5));
            }
            c.arc(
                Rect::new(28.0, 18.0, 36.0, 36.0),
                180.0,
                180.0,
                true,
                GOLD,
                FILL,
            );
            c.round(Rect::new(23.0, 34.0, 46.0, 6.0), 3.0, 0xFFE0_A800);
            c.circle(34.0, 64.0, 9.0, 0xFF7F_8DA1);
            c.circle(34.0, 64.0, 4.5, 0xFF2A_3150);
        }
        "ballmaze" => {
            let board = Rect::new(16.0, 16.0, 68.0, 68.0);
            c.image("maze_plastic_round.png", Rect::default(), board, 1.0);
            let wall = 0xFF2F_5DB8;
            c.arc(
                Rect::new(28.0, 28.0, 44.0, 44.0),
                20.0,
                230.0,
                false,
                wall,
                round_pen(4.0),
            );
            c.circle(50.0, 50.0, 9.0, 0xFFF3_D5D8);
            c.arc(
                Rect::new(41.0, 41.0, 18.0, 18.0),
                100.0,
                280.0,
                false,
                0xFFD8_414C,
                round_pen(3.5),
            );
            c.circle(66.0, 63.0, 7.0, 0xFF7E_878E);
            c.circle(64.5, 61.0, 4.5, 0xFFC4_CDD4);
        }
        "tiltcircuit" => {
            c.keep(|c| {
                c.clip_path(Path::new().oval(Rect::new(14.0, 14.0, 72.0, 72.0)));
                c.image(
                    "circuit_easy_0_2.png",
                    Rect::default(),
                    Rect::new(6.0, 4.0, 84.0, 84.0),
                    1.0,
                );
            });
            c.keep(|c| {
                c.turn(40.0, 48.0, 50.0);
                c.image(
                    "f1_yellow.png",
                    Rect::default(),
                    Rect::new(33.0, 31.0, 30.0, 38.0),
                    1.0,
                );
            });
        }
        "skyroll" => {
            for (x, y, w) in [(16.0, 58.0, 44.0), (58.0, 34.0, 28.0)] {
                let rock = Rect::new(x, y + 9.0, w, w * 0.5);
                c.image("sky_rock_0.png", Rect::default(), rock, 1.0);
                c.image(
                    "sky_goal.png",
                    Rect::default(),
                    Rect::new(x, y, w, 12.0),
                    1.0,
                );
            }
            c.image(
                "sky_ball.png",
                Rect::default(),
                Rect::new(26.0, 34.0, 28.0, 28.0),
                1.0,
            );
            c.image(
                "sky_shine.png",
                Rect::default(),
                Rect::new(26.0, 34.0, 28.0, 28.0),
                1.0,
            );
        }
        "ramprush" => {
            c.poly(
                &[(20.0, 84.0), (42.0, 26.0), (58.0, 26.0), (80.0, 84.0)],
                0xFF4A_4A52,
            );
            c.poly(
                &[(36.0, 42.0), (64.0, 42.0), (69.0, 56.0), (31.0, 56.0)],
                GOLD,
            );
            c.keep(|c| {
                c.turn(-9.0, 50.0, 56.0);
                let car = Rect::new(20.0, 39.0, 60.0, 33.0);
                c.image("ramp_car_red.png", Rect::default(), car, 1.0);
            });
        }
        "tiltracer" => {
            c.rect(Rect::new(24.0, 16.0, 52.0, 68.0), 0xFF3A_3A3A);
            for y in [20.0, 44.0, 68.0] {
                c.rect(Rect::new(48.5, y, 3.0, 12.0), 0xFFBF_BFBF);
            }
            c.image(
                "f1_blue.png",
                Rect::default(),
                Rect::new(26.0, 18.0, 21.0, 26.0),
                1.0,
            );
            c.image(
                "f1_red.png",
                Rect::default(),
                Rect::new(52.0, 48.0, 23.0, 29.0),
                1.0,
            );
        }
        _ => {
            let mut p = Path::new();
            p.to(38.0, 30.0).line(72.0, 50.0).line(38.0, 70.0).close();
            c.path(&p, WHITE, FILL);
        }
    }
}
