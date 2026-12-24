//! Every game: its name, colours, rules, keys and choice, and how to make one.

use crate::canvas::Color;
use crate::game::Game;
use crate::games::{blocks, bricks, mines, snake, solitaire, sudoku, words};
use crate::rng::Rng;

pub const INK: Color = 0xFFFF_FFFF;
const MUTED: Color = 0xFFC3_CBE0;

pub struct Page {
    pub title: &'static str,
    pub rules: &'static [&'static str],
}

/// A choice on the title menu, such as Snake's speed.
pub struct Choice {
    pub name: &'static str,
    pub values: &'static [&'static str],
    pub at_first: usize,
}

pub struct Spec {
    pub id: &'static str,
    pub title: &'static str,
    /// For the bar over the board.
    pub short: &'static str,
    pub tagline: &'static str,
    pub group: &'static str,
    pub field: Color,
    pub bar: Color,
    pub accent: Color,
    pub muted: Color,
    pub pages: &'static [Page],
    /// What a key does, and the key.
    pub keys: &'static [(&'static str, &'static str)],
    pub choice: Option<Choice>,
    /// The game has its own use for P.
    pub own_p: bool,
    pub make: fn() -> Box<dyn Game>,
}

pub fn find(id: &str) -> Option<&'static Spec> {
    GAMES.iter().find(|s| s.id == id)
}

pub static GAMES: &[Spec] = &[
    Spec {
        id: "snake",
        title: "Snake",
        short: "Snake",
        tagline: "Eat, grow and keep clear of the walls and your tail.",
        group: "Arcade",
        field: 0xFF0D_2418,
        bar: 0xFF08_1A10,
        accent: 0xFF8B_E04E,
        muted: MUTED,
        pages: &[Page {
            title: "Grow as long as you can",
            rules: &[
                "Steer the snake around the 16 by 16 field. It never stops moving.",
                "Eat the red apple to grow and score a point.",
                "Hitting a wall or your own tail ends the game.",
                "Each apple makes the snake a little faster. Speed on the title menu sets where it starts.",
            ],
        }],
        keys: &[("Turn", "Trackpad, W A S D"), ("Play again", "Space")],
        choice: Some(Choice {
            name: "Speed",
            values: &["Slow", "Normal", "Fast"],
            at_first: 1,
        }),
        own_p: false,
        make: || Box::new(snake::Snake::new(Rng::now())),
    },
    Spec {
        id: "blocks",
        title: "Blocks",
        short: "Blocks",
        tagline: "Fit the falling pieces into full rows.",
        group: "Arcade",
        field: 0xFF0F_1530,
        bar: 0xFF0A_0E22,
        accent: 0xFF7A_A2FF,
        muted: MUTED,
        pages: &[Page {
            title: "Fill rows to clear them",
            rules: &[
                "Pieces fall into a 16 by 16 well. Move and turn them as they fall.",
                "A full row clears and scores: 100, 300, 500 or 800 for 1 to 4 rows, times the level.",
                "Every 10 rows is a new level, and pieces fall faster.",
                "The dashed ghost shows where a piece will land. The game ends when a new piece has no room.",
            ],
        }],
        keys: &[
            ("Move", "Trackpad, A D"),
            ("Turn", "Up, W, Enter"),
            ("Down a row", "Down, S"),
            ("Drop", "Space"),
        ],
        choice: None,
        own_p: false,
        make: || Box::new(blocks::Blocks::new(Rng::now())),
    },
    Spec {
        id: "bricks",
        title: "Bricks",
        short: "Bricks",
        tagline: "Keep the ball in play and break every brick.",
        group: "Arcade",
        field: 0xFF16_0F2E,
        bar: 0xFF0E_0920,
        accent: 0xFFFF_8A3D,
        muted: MUTED,
        pages: &[
            Page {
                title: "Break the wall",
                rules: &[
                    "Move the paddle to bounce the ball into the wall. The further from the paddle's middle it lands, the wider it goes.",
                    "Clear every brick but steel to finish the level. Lose every ball and you lose a life.",
                    "Four worlds of five walls. A level opens when you clear the one before it.",
                    "Stars: one for clearing a wall, one for losing no life on it, one for beating its par time.",
                    "Difficulty on the title menu sets the paddle, the speed and your lives.",
                ],
            },
            Page {
                title: "Bricks and capsules",
                rules: &[
                    "Gold bricks take 2 hits and orange ones 3. Grey steel never breaks.",
                    "A red brick with a dashed edge explodes and clears the bricks around it.",
                    "Teal capsules help: W wide paddle, M more balls, S slow ball, +1 a life, C catch, L laser, which Space fires.",
                    "Coral capsules hurt: N narrow paddle, F fast ball. Let them fall past.",
                    "In World 4 rows slide and the ceiling drops. If the wall gets too low you lose a life.",
                ],
            },
        ],
        keys: &[
            ("Move", "Trackpad, A D, or drag"),
            ("Let go, fire", "Space"),
            ("Levels", "N"),
        ],
        choice: Some(Choice {
            name: "Difficulty",
            values: &["Easy", "Normal", "Hard"],
            at_first: 1,
        }),
        own_p: false,
        make: || Box::new(bricks::Bricks::new(Rng::now())),
    },
    Spec {
        id: "sudoku",
        title: "Sudoku",
        short: "Sudoku",
        tagline: "A focused number puzzle, made new every time.",
        group: "Puzzles",
        field: 0xFF11_1A33,
        bar: 0xFF0B_1226,
        accent: 0xFF7A_D7FF,
        muted: MUTED,
        pages: &[Page {
            title: "Fill the grid",
            rules: &[
                "Put a digit from 1 to 9 in every empty cell.",
                "Each row, each column and each 3 by 3 box holds every digit once.",
                "The white digits are given and can't change. A digit that clashes shows in coral.",
                "Notes puts small digits in a cell while you work it out.",
                "Your puzzle is kept when you leave.",
            ],
        }],
        keys: &[
            ("Move", "Trackpad"),
            ("Digits", "The number keys, with or without Alt"),
            ("Erase", "Del"),
            ("Notes", "Space or T"),
            ("Undo", "U"),
            ("Fill a cell", "H"),
        ],
        choice: Some(Choice {
            name: "Difficulty",
            values: &["Easy", "Medium", "Hard"],
            at_first: 1,
        }),
        own_p: false,
        make: || Box::new(sudoku::Sudoku::new(Rng::now())),
    },
    Spec {
        id: "minesweeper",
        title: "Minesweeper",
        short: "Mines",
        tagline: "Clear the field without touching a mine.",
        group: "Puzzles",
        field: 0xFF13_1A2E,
        bar: 0xFF0C_1122,
        accent: 0xFFFF_8A3D,
        muted: MUTED,
        pages: &[Page {
            title: "Find the mines",
            rules: &[
                "Open every cell that hides no mine. The first one you open is always safe.",
                "A number tells how many of the eight cells around it hide a mine.",
                "Flag a cell you think holds a mine so you don't open it by mistake.",
                "Open a number whose mines are all flagged to open the rest around it.",
            ],
        }],
        keys: &[
            ("Move", "Trackpad, W A S D"),
            ("Open", "Space, Enter"),
            ("Flag", "F or G"),
        ],
        choice: Some(Choice {
            name: "Field",
            values: &["Small", "Medium", "Large"],
            at_first: 0,
        }),
        own_p: false,
        make: || Box::new(mines::Mines::new(Rng::now())),
    },
    Spec {
        id: "solitaire",
        title: "Solitaire",
        short: "Solitaire",
        tagline: "Build each suit from ace to king.",
        group: "Cards",
        field: 0xFF0F_3326,
        bar: 0xFF0A_2419,
        accent: 0xFFFF_C72C,
        muted: MUTED,
        pages: &[Page {
            title: "Send every card home",
            rules: &[
                "Build the four homes up by suit, from ace to king.",
                "In the seven columns, put a card on one of the other colour that is one higher.",
                "Only a king, or a run starting with one, goes in an empty column.",
                "Turn cards from the stock when you are stuck. You win when all 52 are home.",
            ],
        }],
        keys: &[
            ("Move", "Trackpad"),
            ("Pick up, put down", "Enter"),
            ("Turn the stock", "Space"),
            ("Send home", "A, or Enter twice"),
            ("Send all home", "F"),
            ("Undo", "U"),
        ],
        choice: None,
        own_p: false,
        make: || Box::new(solitaire::Solitaire::new(Rng::now())),
    },
    Spec {
        id: "words",
        title: "Words",
        short: "Words",
        tagline: "Find the five-letter word in six guesses.",
        group: "Puzzles",
        field: 0xFF14_1428,
        bar: 0xFF0D_0D1E,
        accent: 0xFF2F_D0B5,
        muted: MUTED,
        pages: &[Page {
            title: "Guess the word",
            rules: &[
                "Type a five-letter word and press Enter to guess.",
                "Teal: the letter is in the right place. Orange: it is in the word, elsewhere. Slate: it isn't in the word.",
                "You have six guesses. The letters beside the board show what you know.",
            ],
        }],
        keys: &[
            ("Type", "The letter keys"),
            ("Guess", "Enter"),
            ("Delete", "Del"),
        ],
        choice: None,
        own_p: false,
        make: || Box::new(words::Words::new(Rng::now())),
    },
];

fn quoted(s: &str) -> String {
    let mut out = String::from("\"");
    for ch in s.chars() {
        match ch {
            '"' | '\\' => {
                out.push('\\');
                out.push(ch);
            }
            ch if ch < ' ' => out.push(' '),
            ch => out.push(ch),
        }
    }
    out.push('"');
    out
}

fn list(items: impl Iterator<Item = String>) -> String {
    format!("[{}]", items.collect::<Vec<_>>().join(","))
}

/// For the app's own pages.
pub fn json() -> String {
    let color = |c: Color| quoted(&format!("#{:06X}", c & 0x00FF_FFFF));
    list(GAMES.iter().map(|s| {
        let pages = list(s.pages.iter().map(|p| {
            format!(
                "{{\"title\":{},\"rules\":{}}}",
                quoted(p.title),
                list(p.rules.iter().map(|r| quoted(r)))
            )
        }));
        let keys = list(
            s.keys
                .iter()
                .map(|(what, key)| format!("[{},{}]", quoted(what), quoted(key))),
        );
        let choice = s.choice.as_ref().map_or("null".into(), |c| {
            format!(
                "{{\"name\":{},\"values\":{},\"first\":{}}}",
                quoted(c.name),
                list(c.values.iter().map(|v| quoted(v))),
                c.at_first
            )
        });
        format!(
            "{{\"id\":{},\"title\":{},\"tagline\":{},\"group\":{},\"field\":{},\"bar\":{},\
             \"accent\":{},\"muted\":{},\"pages\":{pages},\"keys\":{keys},\"choice\":{choice}}}",
            quoted(s.id),
            quoted(s.title),
            quoted(s.tagline),
            quoted(s.group),
            color(s.field),
            color(s.bar),
            color(s.accent),
            color(s.muted),
        )
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::game::Key;
    use crate::session::Session;

    /// Whatever is pressed, tapped and dragged, a game goes on and draws.
    #[test]
    fn every_game_stands_any_play() {
        let keys = [
            Key::Up,
            Key::Down,
            Key::Left,
            Key::Right,
            Key::Enter,
            Key::Space,
            Key::Delete,
            Key::Tab,
        ];
        for spec in GAMES {
            for (w, h) in [(360.0, 302.0), (360.0, 720.0), (720.0, 360.0)] {
                let mut rng = Rng::new(42);
                let first = spec.choice.as_ref().map_or(0, |c| c.at_first);
                let Some(mut s) = Session::new(spec.id, first) else {
                    panic!("{} is not found", spec.id)
                };
                s.resize(w, h);
                for _ in 0..1500 {
                    let key = if rng.chance(0.6) {
                        *rng.pick(&keys)
                    } else {
                        Key::Char((b'A' + rng.below(26) as u8) as char)
                    };
                    s.key(key, true, rng.chance(0.2));
                    if rng.chance(0.7) {
                        s.key(key, false, false);
                    }
                    let (x, y) = (rng.range(0.0, w), rng.range(0.0, h));
                    s.touch(0, x, y);
                    if rng.chance(0.3) {
                        s.touch(1, x + rng.range(-60.0, 60.0), y + rng.range(-60.0, 60.0));
                    }
                    s.touch(2, x, y);
                    s.game.tilt(rng.range(-1.0, 1.0), rng.range(-1.0, 1.0));
                    for _ in 0..rng.below(8) {
                        s.game.tick(0.03);
                    }
                    if rng.chance(0.1) {
                        assert!(!s.draw().is_empty());
                    }
                    for (_, id) in s.game.extras() {
                        if rng.chance(0.02) {
                            s.game.act(id);
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn ids_and_groups_are_right() {
        for (i, s) in GAMES.iter().enumerate() {
            assert!(GAMES[..i].iter().all(|o| o.id != s.id));
            assert!(["Arcade", "Puzzles", "Board", "Cards", "Tilt"].contains(&s.group));
            assert!(!s.pages.is_empty() && !s.keys.is_empty());
        }
        assert!(json().starts_with("[{\"id\":\"snake\""));
    }
}
