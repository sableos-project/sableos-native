//! Face unlock. The lock screen and Settings start `sabled face <what>` and
//! read the words it prints, a line each:
//!
//! - `look`: one attempt of a few seconds, ending with `yes`, `other` for a
//!   face that isn't the owner's, `nobody` or `dark`.
//! - `learn`: the owner's face, straight and from both sides. Prints what to
//!   do as that changes, `step <done> <of>`, and `done` at the end; and
//!   `picture <data>` for the owner to see themselves by, which goes no
//!   further than the screen.
//! - `fetch`: the two networks that find and tell faces, once, with percents.
//!
//! No picture is kept, only the numbers that tell the owner's face from
//! others, and nothing leaves the phone. Pictures come from
//! `sable-face-frames` (`sable/face`).

#[allow(
    clippy::cast_precision_loss,
    clippy::cast_possible_truncation,
    clippy::cast_sign_loss,
    reason = "pixels, which are few"
)]
mod see;

use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdout, Command, Stdio};
use std::time::{Duration, Instant};

use base64::engine::general_purpose::STANDARD;
use base64::Engine;

use crate::{service, web, Fault};
use see::{alike, Eyes, Face, Picture, Reading};

const FRAMES: &str = "/usr/libexec/sable-face-frames";
/// The largest picture taken from it.
const LARGEST: usize = 1024;

const FINDER: web::Known = web::Known {
    url: "https://huggingface.co/opencv/face_detection_yunet/resolve/main/face_detection_yunet_2023mar.onnx",
    size: 232_589,
    sum: "8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4",
};
const READER: web::Known = web::Known {
    url: "https://huggingface.co/opencv/face_recognition_sface/resolve/main/face_recognition_sface_2021dec.onnx",
    size: 38_696_353,
    sum: "0ba9fbfa01b5270c96627c4ef784da859931e02f04419c829e83484087c34e79",
};

/// How alike a face must be to the owner's, and in how many pictures. Of
/// 80 000 pairs of strangers in "Labeled Faces in the Wild" about 1 in
/// 30 000 is as alike in one picture.
const ALIKE: f32 = 0.5;
const PICTURES: u32 = 2;
/// A face this unlike in this many pictures is another's; between the two
/// it may be the owner in bad light.
const UNLIKE: f32 = 0.35;
const OTHERS: u32 = 4;
const LOOK: Duration = Duration::from_secs(5);
/// Turned further than this, a face is not compared.
const ASIDE: f32 = 0.4;
/// Darker than this, a face is not seen.
const DARK: f32 = 25.0;

const LEARN: Duration = Duration::from_mins(1);
/// While learning, the face takes up this much of the picture's width.
const NEAR: f32 = 0.22;
/// Pictures of the same person at different angles are at least this alike.
const SAME: f32 = 0.35;

fn file(name: &str) -> PathBuf {
    service::data("face").join(name)
}

fn finder() -> PathBuf {
    file("finder.onnx")
}

fn reader() -> PathBuf {
    file("reader.onnx")
}

/// What the shell looks for to know that a face was learnt.
fn owner() -> PathBuf {
    file("owner.json")
}

/// The middle of a picture as Settings shows it: a square PPM in base64.
fn shown(picture: &Picture) -> String {
    let side = picture.width.min(picture.height);
    let (left, top) = ((picture.width - side) / 2, (picture.height - side) / 2);
    let mut ppm = format!("P6\n{side} {side}\n255\n").into_bytes();
    let rows = picture.rgb.chunks_exact(picture.width * 3);
    for row in rows.skip(top).take(side) {
        ppm.extend(row.iter().skip(left * 3).take(side * 3));
    }
    STANDARD.encode(ppm)
}

fn say(line: &str) -> Result<(), Fault> {
    let mut out = std::io::stdout().lock();
    writeln!(out, "{line}")?;
    Ok(out.flush()?)
}

/// The front camera, until it is dropped.
struct Camera {
    from: Option<BufReader<ChildStdout>>,
    program: Child,
}

impl Camera {
    fn open() -> Result<Self, Fault> {
        let mut program = Command::new(FRAMES)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .spawn()?;
        let from = program.stdout.take().map(BufReader::new);
        Ok(Self { from, program })
    }

    fn next(&mut self) -> Result<Picture, Fault> {
        picture(self.from.as_mut().ok_or("no camera")?)
    }
}

impl Drop for Camera {
    fn drop(&mut self) {
        // It stops the camera once nobody reads.
        self.from = None;
        self.program.wait().ok();
    }
}

/// A line with the width and height, then the pixels.
fn picture(from: &mut impl BufRead) -> Result<Picture, Fault> {
    let mut heading = String::new();
    from.by_ref().take(32).read_line(&mut heading)?;
    let mut sides = heading.split_whitespace().map(str::parse::<usize>);
    let (Some(Ok(width)), Some(Ok(height))) = (sides.next(), sides.next()) else {
        return Err("the camera gives no pictures".into());
    };
    if !(1..=LARGEST).contains(&width) || !(1..=LARGEST).contains(&height) {
        return Err(format!("a picture of {width} by {height}").into());
    }
    let mut rgb = vec![0; width * height * 3];
    from.read_exact(&mut rgb)?;
    Ok(Picture { width, height, rgb })
}

/// What one attempt has seen so far.
#[derive(Default)]
struct Attempt {
    owner: u32,
    other: u32,
}

impl Attempt {
    /// Counts one face; the answer, once there is one.
    fn saw(&mut self, face: &[f32], owner: &[Reading]) -> Option<&'static str> {
        let most = owner.iter().map(|o| alike(o, face)).fold(-1.0, f32::max);
        if most >= ALIKE {
            self.owner += 1;
        } else if most < UNLIKE {
            self.other += 1;
        }
        if self.owner >= PICTURES {
            Some("yes")
        } else if self.other >= OTHERS && self.owner == 0 {
            Some("other")
        } else {
            None
        }
    }
}

fn look() -> Result<(), Fault> {
    let known: Vec<Reading> = serde_json::from_slice(&fs::read(owner())?)?;
    // The camera takes a while to start, so it does while these are read.
    let mut camera = Camera::open()?;
    let eyes = Eyes::open(&finder(), &reader())?;
    let end = Instant::now() + LOOK;
    let mut attempt = Attempt::default();
    let mut light = 0.0_f32;
    while Instant::now() < end {
        let picture = camera.next()?;
        light = light.max(picture.light());
        let Some(face) = eyes.find(&picture)? else {
            continue;
        };
        if face.turned().abs() > ASIDE {
            continue;
        }
        if let Some(answer) = attempt.saw(&eyes.read(&picture, &face)?, &known) {
            return say(answer);
        }
    }
    say(if light < DARK { "dark" } else { "nobody" })
}

/// The turns a face is learnt at, in order.
const TURNS: [Turn; 7] = [
    Turn::Straight,
    Turn::Straight,
    Turn::Straight,
    Turn::Aside,
    Turn::Aside,
    Turn::OtherSide,
    Turn::OtherSide,
];

#[derive(Clone, Copy, PartialEq)]
enum Turn {
    Straight,
    /// To either side,
    Aside,
    /// and then to the other.
    OtherSide,
}

/// Learns a face from picture to picture.
#[derive(Default)]
struct Lesson {
    learnt: Vec<Reading>,
    /// Which way the first turn went.
    side: f32,
}

impl Lesson {
    /// What the owner should do before this picture is of use, or "".
    fn wants(&self, picture: &Picture, face: Option<&Face>) -> &'static str {
        let Some(face) = face else {
            return if picture.light() < DARK {
                "dark"
            } else {
                "nobody"
            };
        };
        #[allow(clippy::cast_precision_loss, reason = "at most LARGEST")]
        let near = picture.width.min(picture.height) as f32 * NEAR;
        if face.width < near {
            return "closer";
        }
        let turned = face.turned();
        match TURNS.get(self.learnt.len()) {
            Some(Turn::Aside) if !(0.12..ASIDE).contains(&turned.abs()) => "aside",
            Some(Turn::OtherSide) if !(0.12..ASIDE).contains(&(turned * -self.side)) => {
                "other-side"
            }
            Some(Turn::Straight) if turned.abs() > 0.1 => "straight",
            _ => "",
        }
    }

    /// Keeps a face; whether that was the last one.
    fn learn(&mut self, turned: f32, face: Reading) -> Result<bool, Fault> {
        if self.learnt.first().is_some_and(|f| alike(f, &face) < SAME) {
            // Another face, or a blurred picture of this one.
            return Ok(false);
        }
        if TURNS.get(self.learnt.len()) == Some(&Turn::Aside) {
            self.side = turned.signum();
        }
        self.learnt.push(face);
        say(&format!("step {} {}", self.learnt.len(), TURNS.len()))?;
        Ok(self.learnt.len() == TURNS.len())
    }
}

fn learn() -> Result<(), Fault> {
    let mut camera = Camera::open()?;
    let eyes = Eyes::open(&finder(), &reader())?;
    let end = Instant::now() + LEARN;
    let mut lesson = Lesson::default();
    let mut told = "";
    while Instant::now() < end {
        let picture = camera.next()?;
        say(&format!("picture {}", shown(&picture)))?;
        let face = eyes.find(&picture)?;
        let wants = lesson.wants(&picture, face.as_ref());
        if wants != told && !wants.is_empty() {
            say(wants)?;
        }
        told = wants;
        let (Some(face), true) = (face, wants.is_empty()) else {
            continue;
        };
        if lesson.learn(face.turned(), eyes.read(&picture, &face)?)? {
            marathon_rt::fs::write_private(&owner(), &serde_json::to_vec(&lesson.learnt)?)?;
            return say("done");
        }
        // Not the same moment again.
        for _ in 0..3 {
            say(&format!("picture {}", shown(&camera.next()?)))?;
        }
    }
    say("late")
}

fn fetch() -> Result<(), Fault> {
    let all = FINDER.size + READER.size;
    let mut before = 0;
    for (known, to) in [(FINDER, finder()), (READER, reader())] {
        if !known.is_at(&to) {
            let mut told = 0;
            known.fetch(&to, |done| {
                let percent = (before + done) * 100 / all;
                if percent > told {
                    told = percent;
                    // Nobody listens any more: stop.
                    return say(&percent.min(99).to_string()).is_err();
                }
                false
            })?;
        }
        before += known.size;
    }
    say("done")
}

pub fn run(what: &str) -> Result<(), Fault> {
    match what {
        "look" => look(),
        "learn" => learn(),
        "fetch" => fetch(),
        _ => Err(format!("unknown face job {what:?}").into()),
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn reads_pictures_one_after_another() {
        let mut from: &[u8] = b"2 1\nabcdef1 1\nxyz";
        assert_eq!(picture(&mut from).unwrap().rgb, b"abcdef");
        assert_eq!(picture(&mut from).unwrap().rgb, b"xyz");
        assert!(picture(&mut from).is_err());
        assert!(picture(&mut &b"9000 9000\n"[..]).is_err());
    }

    #[test]
    fn the_middle_of_a_picture_is_shown() {
        let picture = Picture {
            width: 3,
            height: 1,
            rgb: b"abcdefghi".to_vec(),
        };
        assert_eq!(shown(&picture), STANDARD.encode(b"P6\n1 1\n255\ndef"));
        let upright = Picture {
            width: 1,
            height: 3,
            rgb: picture.rgb,
        };
        assert_eq!(shown(&upright), STANDARD.encode(b"P6\n1 1\n255\ndef"));
    }

    #[test]
    fn two_pictures_of_the_owner_open_and_strangers_do_not() {
        let owner = vec![vec![1.0, 0.0], vec![0.0, 1.0]];
        let mut attempt = Attempt::default();
        assert_eq!(attempt.saw(&[1.0, 0.0], &owner), None);
        assert_eq!(attempt.saw(&[0.0, 1.0], &owner), Some("yes"));
        let mut attempt = Attempt::default();
        for _ in 1..OTHERS {
            assert_eq!(attempt.saw(&[-1.0, 0.0], &owner), None);
        }
        assert_eq!(attempt.saw(&[-1.0, 0.0], &owner), Some("other"));
        // One like the owner's and some in bad light are neither.
        let mut attempt = Attempt::default();
        attempt.saw(&[0.6, 0.0], &owner);
        for _ in 0..9 {
            assert_eq!(attempt.saw(&[0.4, 0.0], &owner), None);
        }
    }

    #[test]
    fn a_face_is_learnt_straight_and_from_both_sides() {
        let picture = Picture {
            width: 100,
            height: 100,
            rgb: vec![200; 30_000],
        };
        let mut lesson = Lesson::default();
        let wants = |lesson: &Lesson, width, turned| {
            lesson.wants(&picture, Some(&Face::looking(width, turned)))
        };
        assert_eq!(lesson.wants(&picture, None), "nobody");
        assert_eq!(wants(&lesson, 10.0, 0.0), "closer");
        assert_eq!(wants(&lesson, 40.0, 0.3), "straight");
        for _ in 0..3 {
            assert_eq!(wants(&lesson, 40.0, 0.0), "");
            assert!(!lesson.learn(0.0, vec![1.0]).unwrap());
        }
        assert_eq!(wants(&lesson, 40.0, 0.0), "aside");
        for _ in 0..2 {
            assert_eq!(wants(&lesson, 40.0, -0.2), "");
            assert!(!lesson.learn(-0.2, vec![1.0]).unwrap());
        }
        assert_eq!(wants(&lesson, 40.0, -0.2), "other-side");
        assert_eq!(wants(&lesson, 40.0, 0.2), "");
        // Someone else's face isn't taken for the owner's.
        assert!(!lesson.learn(0.2, vec![0.0]).unwrap());
        assert_eq!(lesson.learnt.len(), 5);
        assert!(!lesson.learn(0.2, vec![1.0]).unwrap());
        assert!(lesson.learn(0.2, vec![1.0]).unwrap());
    }
}
