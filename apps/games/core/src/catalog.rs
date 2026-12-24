//! Every game: its name, colours, rules, keys and choice, and how to make one.

use crate::canvas::Color;
use crate::game::Game;
use crate::games::cards::Style;
use crate::games::{
    blocks, bluff, bricks, circuit, donkey, gridrunner, gulam, ladders, ludo, maze, melons, mines,
    racer, ramp, rummy, scaffold, skyroll, snake, solitaire, sudoku, teenpatti, tricks, words,
};
use crate::rng::Rng;

pub const INK: Color = 0xFFFF_FFFF;
const MUTED: Color = 0xFFC3_CBE0;
const GOLD: Color = 0xFFFF_C72C;
/// The card table's room.
const TABLE: Color = 0xFF2A_0F1C;
const TABLE_BAR: Color = 0xFF1C_0913;
const TABLE_MUTED: Color = 0xFFE6_C7D3;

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
    Spec {
        id: "ludo",
        title: "Ludo",
        short: "Ludo",
        tagline: "Bring all four tokens home.",
        group: "Board",
        field: 0xFF16_1A30,
        bar: 0xFF0E_1122,
        accent: 0xFFFF_5A6A,
        muted: MUTED,
        pages: &[Page {
            title: "Four tokens to bring home",
            rules: &[
                "You are red, with a star on your tokens. Roll a six to bring a token out of your yard.",
                "Move a token round the track by the number rolled, then up your home column to the centre, which needs the exact roll.",
                "Land on another player's token to send it back to its yard. Start squares and stars are safe.",
                "A six, a token sent back and a token home each give another roll. Three sixes in a row lose the turn.",
            ],
        }],
        keys: &[
            ("Roll, move", "Space, Enter"),
            ("Choose a token", "Trackpad, or 1 to 4"),
        ],
        choice: None,
        own_p: false,
        make: || Box::new(ludo::Ludo::new(Rng::now())),
    },
    Spec {
        id: "snakesladders",
        title: "Snakes and Ladders",
        short: "Snakes and Ladders",
        tagline: "Climb ladders, dodge snakes, land exactly on 100.",
        group: "Board",
        field: 0xFF1A_1430,
        bar: 0xFF11_0D22,
        accent: 0xFF8B_E04E,
        muted: MUTED,
        pages: &[Page {
            title: "First to a hundred",
            rules: &[
                "Roll the die and move your token that many squares along the board, from 1 towards 100.",
                "Land at the foot of a ladder to climb it. Land on a snake's head to slide down to its tail.",
                "A six gives you another roll. You must land exactly on 100 to win.",
                "Play with 2 to 4 players. You are the token with the star.",
            ],
        }],
        keys: &[("Roll", "Space, Enter"), ("Players", "2, 3 or 4")],
        choice: Some(Choice {
            name: "Players",
            values: &["2", "3", "4"],
            at_first: 1,
        }),
        own_p: false,
        make: || Box::new(ladders::Ladders::new(Rng::now())),
    },
    Spec {
        id: "callbreak",
        title: "Callbreak",
        short: "Callbreak",
        tagline: "Bid your tricks. Spades are trump.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Win what you bid",
            rules: &["Four players, thirteen cards each and five rounds. Spades are always trump.", "Follow the suit led if you can. The highest card of that suit wins the trick, and any trump beats it.", "Go over the best card there if you can. If you can't follow, play a spade that beats the ones there.", "Win at least what you bid and you score it, with a tenth for each trick more. Win less and you lose it."],
        }],
        keys: &[("Pick a card or a bid", "Trackpad"), ("Play it, bid", "Enter"), ("Bid by number", "0 to 9"), ("Don't wait for the others", "Space")],
        choice: None,
        own_p: false,
        make: || Box::new(tricks::Tricks::new(tricks::Rules::Callbreak, Rng::now())),
    },
    Spec {
        id: "judgement",
        title: "Judgement",
        short: "Judgement",
        tagline: "Bid your tricks and win exactly that many.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Exactly what you bid",
            rules: &["Seven rounds, from seven cards each down to one. Trump changes every round.", "Follow the suit led if you can. The highest card of that suit wins the trick, and any trump beats it.", "Bid how many tricks you will win. The last to bid may not make the bids add up to the number of cards.", "Win exactly your bid for ten points and the bid. Anything else scores nothing."],
        }],
        keys: &[("Pick a card or a bid", "Trackpad"), ("Play it, bid", "Enter"), ("Bid by number", "0 to 9"), ("Don't wait for the others", "Space")],
        choice: None,
        own_p: false,
        make: || Box::new(tricks::Tricks::new(tricks::Rules::Judgement, Rng::now())),
    },
    Spec {
        id: "twothreefive",
        title: "2-3-5",
        short: "2-3-5",
        tagline: "Three players who must win five, three and two.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Five, three and two",
            rules: &["Three players and thirty cards, sevens and up. Whoever must win five tricks chooses trump from the first five cards.", "Follow the suit led if you can. The highest card of that suit wins the trick, and any trump beats it.", "You must win five, three or two tricks, and that goes round with the rounds.", "Each trick over your number is a point, and each one short costs a point. Six rounds."],
        }],
        keys: &[("Pick a card or trump", "Trackpad"), ("Play it, choose", "Enter"), ("Don't wait for the others", "Space")],
        choice: None,
        own_p: false,
        make: || Box::new(tricks::Tricks::new(tricks::Rules::TwoThreeFive, Rng::now())),
    },
    Spec {
        id: "mendicot",
        title: "Mendicot",
        short: "Mendicot",
        tagline: "Partners collect the tens. Trump is hidden.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Collect the tens",
            rules: &["You and the player across from you are partners. The side with more of the four tens wins, and the side with more tricks if they share the tens.", "Follow the suit led if you can. The highest card of that suit wins the trick, and any trump beats it.", "Trump is hidden until somebody can't follow suit. Then it is turned up for everyone.", "All four tens is a Mendicot. All thirteen tricks is a whitewash."],
        }],
        keys: &[("Pick a card", "Trackpad"), ("Play it", "Enter"), ("Don't wait for the others", "Space")],
        choice: None,
        own_p: false,
        make: || Box::new(tricks::Tricks::new(tricks::Rules::Mendicot, Rng::now())),
    },
    Spec {
        id: "teenpatti",
        title: "Teen Patti",
        short: "Teen Patti",
        tagline: "Three cards, for practice chips.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Three cards and a pot",
            rules: &["You and three others get three cards and put 20 in the pot. The chips are for practice: they are worth nothing and can't be bought.", "Play blind, or look at your cards. Once you have looked you pay double.", "Chaal pays the stake, Raise doubles it and Pack drops out. With two left, either may ask for a show.", "Best first: a trail (three alike), a pure sequence, a sequence, a colour, a pair, a high card."],
        }],
        keys: &[("Look at your cards", "L"), ("Chaal", "C"), ("Raise", "R"), ("Show", "T"), ("Pack", "P"), ("Pick a button", "Trackpad, Enter")],
        choice: None,
        own_p: true,
        make: || Box::new(teenpatti::TeenPatti::new(Rng::now())),
    },
    Spec {
        id: "rummy",
        title: "Indian Rummy",
        short: "Indian Rummy",
        tagline: "Thirteen cards into sets and sequences.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Make thirteen cards fit",
            rules: &["You hold 13 cards against two others. Draw from the stock or the open pile, then throw one card.", "Win with two or more sequences, at least one of them pure, and every other card in sets or sequences. A set is three or four of a rank in different suits.", "The wild rank and the jokers stand in for any card, but not in a pure sequence.", "Put the cursor on the card to finish on and declare. A wrong declaration costs 80 points, and losers pay for the cards in no meld."],
        }],
        keys: &[("Draw: stock, open pile", "Z, X"), ("Throw a card", "Enter"), ("Pick up and move a card", "Space, trackpad"), ("Split or join a group", "V"), ("Group for me, sort", "G, O"), ("Hint", "H"), ("Declare", "M")],
        choice: None,
        own_p: false,
        make: || Box::new(rummy::Rummy::new(Style::Plain, Rng::now())),
    },
    Spec {
        id: "filmi",
        title: "Filmi Rummy",
        short: "Filmi Rummy",
        tagline: "Rummy with a film's cast for suits.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Rummy on a film set",
            rules: &["It plays like Indian Rummy. In place of suits there are the hero, the heroine, the villain and the haveli, and the joker is a plot twist.", "Win with two or more sequences, at least one of them pure, and every other card in sets or sequences. A set is three or four of a rank in different suits.", "The wild rank and the jokers stand in for any card, but not in a pure sequence.", "Put the cursor on the card to finish on and declare. A wrong declaration costs 80 points, and losers pay for the cards in no meld."],
        }],
        keys: &[("Draw: stock, open pile", "Z, X"), ("Throw a card", "Enter"), ("Pick up and move a card", "Space, trackpad"), ("Split or join a group", "V"), ("Group for me, sort", "G, O"), ("Hint", "H"), ("Declare", "M")],
        choice: None,
        own_p: false,
        make: || Box::new(rummy::Rummy::new(Style::Filmi, Rng::now())),
    },
    Spec {
        id: "bluff",
        title: "Bluff",
        short: "Bluff",
        tagline: "Put cards face down. Say what they are.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Say it with a straight face",
            rules: &["All 52 cards are dealt. In turn, put one to four cards face down and say they are the rank whose turn it is: aces, twos and on to kings.", "You may lie. The next player can call your bluff.", "If you lied, you take the whole pile. If you told the truth, the one who called takes it.", "The first one out of cards wins."],
        }],
        keys: &[("Pick up to four cards", "Trackpad, Space"), ("Put them down", "Enter"), ("Call a bluff", "B"), ("Pick none", "Delete")],
        choice: None,
        own_p: false,
        make: || Box::new(bluff::Bluff::new(Rng::now())),
    },
    Spec {
        id: "donkey",
        title: "Donkey",
        short: "Donkey",
        tagline: "Four alike, then grab a spoon.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Be quick with the spoon",
            rules: &["Everyone passes a card to the left at the same time, to get four of a kind.", "As soon as somebody has four alike and grabs a spoon, everybody grabs. There is one spoon too few.", "Without a spoon, or if you grab too soon, you get a letter. Whoever spells DONKEY loses."],
        }],
        keys: &[("Pick a card", "Trackpad"), ("Pass it", "Enter"), ("Grab a spoon", "Space")],
        choice: None,
        own_p: false,
        make: || Box::new(donkey::Donkey::new(Rng::now())),
    },
    Spec {
        id: "gulamchoor",
        title: "Gulam Choor",
        short: "Gulam Choor",
        tagline: "Don't be left with the odd jack.",
        group: "Cards",
        field: TABLE,
        bar: TABLE_BAR,
        accent: GOLD,
        muted: TABLE_MUTED,
        pages: &[Page {
            title: "Get rid of the jack",
            rules: &["One jack is taken out of the pack, so one of the other three has no partner.", "Pairs are thrown away. In turn, take a card you can't see from the next player and throw the pair if it makes one.", "Whoever is left with the last jack is the Gulam Choor."],
        }],
        keys: &[("Pick one of their cards", "Trackpad"), ("Take it", "Enter"), ("Don't wait for the others", "Space")],
        choice: None,
        own_p: false,
        make: || Box::new(gulam::Gulam::new(Rng::now())),
    },
    Spec {
        id: "ballmaze",
        title: "Ball Maze",
        short: "Ball Maze",
        tagline: "Lean the board and bring every ball home.",
        group: "Tilt",
        field: 0xFF14_1C2E,
        bar: 0xFF0D_1320,
        accent: 0xFF7A_D7FF,
        muted: MUTED,
        pages: &[Page {
            title: "All the balls to the middle",
            rules: &["Lean the phone and the steel balls roll. Get every one into the middle at the same time.", "A new maze is made each time, round or square, in plastic or wood.", "Harder mazes have more balls and narrower ways."],
        }],
        keys: &[("Lean the board", "Lean, trackpad or W A S D"), ("Round or square board", "B"), ("Plastic or wood", "F"), ("New maze", "N")],
        choice: Some(Choice { name: "Maze", values: &["Easy", "Medium", "Hard", "Expert"], at_first: 0 }),
        own_p: false,
        make: || Box::new(maze::Maze::new(Rng::now())),
    },
    Spec {
        id: "tiltcircuit",
        title: "Tilt Circuit",
        short: "Tilt Circuit",
        tagline: "Three laps against two rivals.",
        group: "Tilt",
        field: 0xFF1A_3323,
        bar: 0xFF10_2217,
        accent: 0xFFFF_C72C,
        muted: MUTED,
        pages: &[Page {
            title: "Three laps, two rivals",
            rules: &["Lean left and right to steer. The car drives by itself: lean the phone back to brake.", "The grass slows you down, and so does touching a rival.", "The easy oval is for starters. The twisty circuit has faster rivals.", "The track pictures are by TRBRY (CC BY 3.0) and the cars by EdSquare (CC0), from OpenGameArt."],
        }],
        keys: &[("Steer", "Lean, trackpad or A D"), ("Brake", "Lean back, or S"), ("Next car colour", "C")],
        choice: Some(Choice { name: "Circuit", values: &["Easy oval", "Twisty"], at_first: 0 }),
        own_p: false,
        make: || Box::new(circuit::Circuit::default()),
    },
    Spec {
        id: "skyroll",
        title: "Sky Roll",
        short: "Sky Roll",
        tagline: "Roll a ball across platforms in the sky.",
        group: "Tilt",
        field: 0xFF16_3A5C,
        bar: 0xFF0E_2840,
        accent: 0xFF7F_E3FF,
        muted: MUTED,
        pages: &[Page {
            title: "Mind the edge",
            rules: &["Lean the phone to roll the ball. Reach the goal before the time runs out.", "Gems are ten points each, and every second left is two more.", "Over an edge the ball is lost. You have four for the eight levels.", "Green fields have wind over them. Lifts carry you along, and rails stop you."],
        }],
        keys: &[("Roll", "Lean, trackpad or W A S D"), ("Start the level again", "R")],
        choice: None,
        own_p: false,
        make: || Box::new(skyroll::SkyRoll::default()),
    },
    Spec {
        id: "ramprush",
        title: "Ramp Rush",
        short: "Ramp Rush",
        tagline: "Over ramps and gaps into the sunset.",
        group: "Tilt",
        field: 0xFF3A_1F2A,
        bar: 0xFF26_131B,
        accent: 0xFFFF_B26B,
        muted: MUTED,
        pages: &[Page {
            title: "Take off and land on your wheels",
            rules: &["Lean to steer, and lean back to brake. Ramps throw the car over the gaps, so keep your speed.", "In the air, leaning rolls the car. Each full roll you land takes a second off and fills the boost.", "Land on your wheels, or you start again from the last flag, a second later.", "Three tracks, and the time is for all of them."],
        }],
        keys: &[("Steer, roll in the air", "Lean, trackpad or A D"), ("Brake", "Lean back, or S"), ("Boost", "Space"), ("Next car colour", "C")],
        choice: None,
        own_p: false,
        make: || Box::new(ramp::RampRush::default()),
    },
    Spec {
        id: "tiltracer",
        title: "Tilt Racer",
        short: "Tilt Racer",
        tagline: "Weave through traffic that never slows.",
        group: "Tilt",
        field: 0xFF24_2A33,
        bar: 0xFF17_1B22,
        accent: 0xFFFF_7A6B,
        muted: MUTED,
        pages: &[Page {
            title: "How far can you get?",
            rules: &["Lean to steer clear of the traffic. The road gets faster as you go.", "Space gives a short boost. Then it needs four seconds.", "The cars are EdSquare's, from OpenGameArt (CC0)."],
        }],
        keys: &[("Steer", "Lean, trackpad or A D"), ("Boost", "Space"), ("Next car colour", "C")],
        choice: None,
        own_p: false,
        make: || Box::new(racer::Racer::new(Rng::now())),
    },
    Spec {
        id: "scaffold",
        title: "Scaffold",
        short: "Scaffold",
        tagline: "Climb the site, dodge what rolls down and rescue Juno.",
        group: "Arcade",
        field: 0xFF12_1A38,
        bar: 0xFF0B_1026,
        accent: GOLD,
        muted: MUTED,
        pages: &[Page {
            title: "Get to Juno at the top",
            rules: &[
                "Pip climbs the building site while Clunk, a robot stuck on throw, sends pipes, carts and bricks down.",
                "Things pass in front of you on a ladder. On a deck, jump over them for 100 points each.",
                "A hard hat takes one hit for you. Eight bolts make a hat.",
                "Four sites. The bonus runs down with time.",
            ],
        }],
        keys: &[
            ("Run left, right", "Trackpad, or A and K"),
            ("Climb up, down", "Trackpad, or T and V"),
            ("Jump", "Space, or press the trackpad"),
            ("With a finger", "Drag to run and climb, tap to jump"),
        ],
        choice: Some(Choice {
            name: "Level",
            values: &["1", "2", "3", "4"],
            at_first: 0,
        }),
        own_p: false,
        make: || Box::new(scaffold::Scaffold::default()),
    },
    Spec {
        id: "gridrunner",
        title: "Grid Runner: Overdrive",
        short: "Grid Runner",
        tagline: "Weave through night traffic with the police behind you.",
        group: "Arcade",
        field: 0xFF08_0D1F,
        bar: 0xFF06_0A15,
        accent: 0xFF00_E5FF,
        muted: MUTED,
        pages: &[
            Page {
                title: "Four lanes, one reactor",
                rules: &[
                    "Change lanes to pass the traffic. Passing close pays credits, and more in Thrust.",
                    "Shield takes a hit if the reactor has the energy. Thrust is faster and burns energy.",
                    "The Jammer stuns every cruiser and drone on the road. Your shield is down until you turn it on again.",
                ],
            },
            Page {
                title: "Gates and pursuers",
                rules: &[
                    "Each gate pays what is written over your lane: energy, a shield, credits or double credits.",
                    "The gate at the end of a stage gives you the next car. There are four, each with its own strength.",
                    "Cruisers flash red before they ram and drones lunge from behind. Change lanes, ram them with the shield, jam them or outrun them.",
                ],
            },
        ],
        keys: &[
            ("Change lanes", "Trackpad, A and D, or Q and E"),
            ("Faster, slower", "W and S, or trackpad up and down"),
            ("Thrust, Shield, Jammer", "J, K, L"),
            ("Thrust on and off", "Space, or press the trackpad"),
            ("With a finger", "Tap a side of the road, or a button"),
        ],
        choice: Some(Choice {
            name: "Lights",
            values: &["Cyan", "Crimson", "Gold", "Magenta", "White"],
            at_first: 0,
        }),
        own_p: false,
        make: || Box::new(gridrunner::GridRunner::default()),
    },
    Spec {
        id: "melons",
        title: "Bitter Melons",
        short: "Melons",
        tagline: "Fling angry melons and topple the AI slop.",
        group: "Arcade",
        field: 0xFF1C_2331,
        bar: 0xFF14_1A26,
        accent: 0xFFFF_D400,
        muted: MUTED,
        pages: &[
            Page {
                title: "Topple the slop",
                rules: &[
                    "Aim the slingshot, set the power and let go. Break every AI bot in the building to clear the level.",
                    "The small window shows the building and where your melon comes down.",
                    "Every melon left over is worth 500 points. The score wins one, two or three seeds.",
                ],
            },
            Page {
                title: "Melons and buildings",
                rules: &[
                    "Press Space once in the air: the Bitter Melon bursts into seeds, the Cantaloupe splits, the Honeydew slams down and the Overripe Melon explodes.",
                    "Red batteries blow up. Glass breaks first, then wood, stone and steel.",
                    "Golden banners bounce, fans lift, cables snap, drones crash, and a firewall has a gap or a limit.",
                ],
            },
        ],
        keys: &[
            ("Aim", "Trackpad up and down, or W and S"),
            ("Power", "Trackpad left and right, or A and D"),
            ("Throw, then the melon's trick", "Space, or press the trackpad"),
            ("Look at the building", "V"),
            ("Start the level again", "R"),
            ("With a finger", "Drag to aim, tap to throw"),
        ],
        choice: None,
        own_p: false,
        make: || Box::new(melons::Melons::default()),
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
