//! Cosgrove's ears: the microphone and `whisper-cli`, all on the phone.
//!
//! pilotd asks for the words of one thing said (`org.shipwright.Pilot.Voice`,
//! the name of Shipwright's own speech service). The microphone is open from
//! that call until the key is let go, or, when it was only tapped, until the
//! speaker stops. The recording is gone once it has been read. The model is
//! fetched only when the owner asks for it.

use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::{mpsc, Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use marathon_rt::log;
use zbus::object_server::SignalEmitter;
use zbus::{fdo, interface};

use crate::service::{self, failed};
use crate::{web, Fault};

const NAME: &str = "org.shipwright.Pilot.Voice";
const PATH: &str = "/org/shipwright/Pilot/Voice";

const RATE: usize = 16_000;
/// 60 ms: how often the level is told.
const PIECE: usize = RATE * 60 / 1000;
/// The longest recording, in pieces: 60 s.
const LONGEST: usize = 1000;
/// Tapped, not held: this long without a word ends it, 1.3 s and 7 s.
const PAUSE: usize = 22;
const NOBODY: usize = 117;
/// The key let go: the end of the last word is still on its way, 180 ms.
const TAIL: usize = 3;
/// A microphone that gives nothing for this long will not.
const DEAF: Duration = Duration::from_secs(5);
/// Speech is this much louder than the quietest moment, and never as quiet
/// as this (of 1).
const LOUDER: f32 = 3.0;
const QUIETEST: f32 = 0.004;

/// Where the image keeps `whisper-cli` and its libraries (extras.sh).
const WHISPER: &str = "/usr/lib/sable-whisper";

const MODELS: &str = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/";

/// A model by its file, how large it is and its SHA-256.
struct Model {
    name: &'static str,
    size: u64,
    sum: &'static str,
}

const ENGLISH: Model = Model {
    name: "ggml-base.en-q5_1.bin",
    size: 59_721_011,
    sum: "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f",
};
const MANY: Model = Model {
    name: "ggml-base-q5_1.bin",
    size: 59_707_625,
    sum: "422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898",
};

const GO_ON: u8 = 0;
const FINISH: u8 = 1;
const CANCEL: u8 = 2;

/// The language spoken: the phone's own, as `whisper-cli` calls it.
fn language() -> String {
    ["LC_ALL", "LC_MESSAGES", "LANG"]
        .iter()
        .filter_map(|v| std::env::var(v).ok())
        .find(|v| !v.is_empty())
        .and_then(|v| v.split(['_', '.', '@']).next().map(str::to_lowercase))
        .filter(|l| (2..=3).contains(&l.len()) && l != "c")
        .unwrap_or_else(|| "en".into())
}

fn model_for(language: &str) -> &'static Model {
    if language == "en" {
        &ENGLISH
    } else {
        &MANY
    }
}

/// Where pilotd looks for speech models too, to say how large they are and
/// to remove them.
fn model() -> PathBuf {
    marathon_rt::dirs::data()
        .join("shoal-pilot/models")
        .join(model_for(&language()).name)
}

/// How loud a piece is, 0 to 1.
fn loudness(piece: &[i16]) -> f32 {
    if piece.is_empty() {
        return 0.0;
    }
    let sum: f32 = piece
        .iter()
        .map(|s| (f32::from(*s) / f32::from(i16::MAX)).powi(2))
        .sum();
    #[allow(clippy::cast_precision_loss, reason = "a piece is 960 samples")]
    let mean = sum / piece.len() as f32;
    mean.sqrt()
}

/// Tells speech from the room, piece by piece.
#[derive(Default)]
struct Ear {
    pieces: usize,
    quietest: Option<f32>,
    spoke: bool,
    silent_for: usize,
}

impl Ear {
    fn hear(&mut self, loud: f32) {
        self.pieces += 1;
        // The microphone gives nothing at all while it opens.
        if loud > 0.0 {
            self.quietest = Some(self.quietest.map_or(loud, |q| q.min(loud)));
        }
        let floor = self.quietest.unwrap_or(0.0);
        if loud > (floor * LOUDER).max(QUIETEST) {
            self.spoke = true;
            self.silent_for = 0;
        } else {
            self.silent_for += 1;
        }
    }

    /// A tapped question is over.
    fn over(&self) -> bool {
        if self.spoke {
            self.silent_for >= PAUSE
        } else {
            self.pieces >= NOBODY
        }
    }
}

/// Closes the microphone however the recording ends.
struct Microphone(Child);

impl Drop for Microphone {
    fn drop(&mut self) {
        self.0.kill().ok();
        self.0.wait().ok();
    }
}

/// Records until `until` says so; None when nobody spoke or it was cancelled.
fn record(
    held: bool,
    until: &AtomicU8,
    level: &async_channel::Sender<f64>,
) -> Result<Option<Vec<i16>>, Fault> {
    let mut microphone = Microphone(
        Command::new("pw-cat")
            .args(["--record", "--raw", "--format", "s16", "--channels", "1"])
            .args(["--rate", "16000", "--latency", "40ms"])
            .args(["--media-role", "Communication", "-"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("pw-cat: {e}"))?,
    );
    let sound = microphone.0.stdout.take().ok_or("no microphone")?;
    listen(sound, held, until, level)
}

/// The same from what the microphone gives. It is read apart, so that one
/// that gives nothing cannot hold up a key let go; the reading ends with the
/// microphone.
fn listen(
    mut sound: impl Read + Send + 'static,
    held: bool,
    until: &AtomicU8,
    level: &async_channel::Sender<f64>,
) -> Result<Option<Vec<i16>>, Fault> {
    let (give, pieces) = mpsc::sync_channel(LONGEST);
    std::thread::spawn(move || loop {
        let mut bytes = vec![0; PIECE * 2];
        let piece = sound.read_exact(&mut bytes).map(|()| bytes);
        let over = piece.is_err();
        if give.send(piece).is_err() || over {
            return;
        }
    });
    let mut heard: Vec<i16> = Vec::with_capacity(RATE * 10);
    let mut ear = Ear::default();
    let mut tail = 0;
    let mut last = Instant::now();
    while ear.pieces < LONGEST {
        let finishing = match until.load(Ordering::Relaxed) {
            CANCEL => return Ok(None),
            FINISH => true,
            _ => false,
        };
        if (finishing && tail >= TAIL) || (!held && ear.over()) {
            break;
        }
        let bytes = match pieces.recv_timeout(Duration::from_millis(100)) {
            Ok(piece) => piece.map_err(|e| format!("the microphone gave nothing: {e}"))?,
            Err(mpsc::RecvTimeoutError::Timeout) if finishing => break,
            Err(mpsc::RecvTimeoutError::Timeout) if last.elapsed() < DEAF => continue,
            Err(_) => return Err("the microphone gave nothing".into()),
        };
        last = Instant::now();
        tail += usize::from(finishing);
        let from = heard.len();
        heard.extend(bytes.as_chunks().0.iter().map(|b| i16::from_le_bytes(*b)));
        let loud = loudness(&heard[from..]);
        ear.hear(loud);
        // Louder by the ear, not by the number.
        level.try_send(f64::from(loud.sqrt().min(1.0))).ok();
    }
    Ok(ear.spoke.then_some(heard))
}

/// `sound` as a WAV file.
fn wav(sound: &[i16]) -> Vec<u8> {
    let number = |n: usize| u32::try_from(n).unwrap_or(u32::MAX).to_le_bytes();
    let bytes = sound.len() * 2;
    let mut file = Vec::with_capacity(44 + bytes);
    file.extend(b"RIFF");
    file.extend(number(36 + bytes));
    file.extend(b"WAVEfmt \x10\0\0\0\x01\0\x01\0");
    file.extend(number(RATE));
    file.extend(number(RATE * 2));
    file.extend(b"\x02\0\x10\0data");
    file.extend(number(bytes));
    file.extend(sound.iter().flat_map(|s| s.to_le_bytes()));
    file
}

/// The fast cores, which do the work alone: the slow ones would hold them
/// up at each step.
fn fast_cores() -> usize {
    let speeds: Vec<u32> = (0..64)
        .map_while(|n| {
            let file = format!("/sys/devices/system/cpu/cpu{n}/cpu_capacity");
            fs::read_to_string(file).ok()?.trim().parse().ok()
        })
        .collect();
    let fastest = speeds.iter().max().copied().unwrap_or(0);
    let fast = speeds.iter().filter(|s| **s == fastest).count();
    if fast == 0 {
        std::thread::available_parallelism().map_or(2, usize::from)
    } else {
        fast
    }
    .clamp(2, 4)
}

/// How much of its 30 seconds the model looks at: what was said and a
/// little more, which is most of the time it takes.
fn window(samples: usize) -> usize {
    (samples * 50 / RATE + 256).clamp(1024, 1500)
}

/// `[BLANK_AUDIO]`, `(wind blowing)` and the like are not words.
fn words(printed: &str) -> String {
    let mut said = String::new();
    let mut inside = 0_usize;
    for c in printed.chars() {
        match c {
            '[' | '(' => inside += 1,
            ']' | ')' => inside = inside.saturating_sub(1),
            c if inside == 0 => said.push(c),
            _ => {}
        }
    }
    said.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// Removes the recording however reading it ends.
struct Recording(PathBuf);

impl Drop for Recording {
    fn drop(&mut self) {
        fs::remove_file(&self.0).ok();
    }
}

/// `before`: words the model takes as said just before, so that names in it
/// are not heard as other words.
fn read(sound: &[i16], model: &Path, language: &str, before: &str) -> Result<String, Fault> {
    // In memory, never on the disk.
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").ok_or("no XDG_RUNTIME_DIR")?;
    let file = Recording(PathBuf::from(runtime).join("sable-said.wav"));
    marathon_rt::fs::write_private(&file.0, &wav(sound))?;
    let (program, libraries) = if Path::new(WHISPER).is_dir() {
        (format!("{WHISPER}/whisper-cli"), WHISPER)
    } else {
        ("whisper-cli".into(), "")
    };
    let out = Command::new(program)
        .env("LD_LIBRARY_PATH", libraries)
        .args(["--no-prints", "--no-timestamps", "--suppress-nst"])
        // Once: trying again hotter only makes things up, slowly.
        .arg("--no-fallback")
        // The likeliest word each time: weighing five sentences at once took
        // a quarter longer and heard the same.
        .args(["--beam-size", "1", "--best-of", "1"])
        .args(["--prompt", before])
        .args(["--language", language])
        .args(["--threads", &fast_cores().to_string()])
        .args(["--audio-ctx", &window(sound.len()).to_string()])
        .arg("--model")
        .arg(model)
        .arg("--file")
        .arg(&file.0)
        .stdin(Stdio::null())
        .output()
        .map_err(|e| format!("whisper-cli: {e}"))?;
    if !out.status.success() {
        let why = String::from_utf8_lossy(&out.stderr);
        let last = why.lines().last().unwrap_or("no reason given");
        return Err(format!("whisper-cli: {last}").into());
    }
    Ok(words(&String::from_utf8_lossy(&out.stdout)))
}

struct Voice {
    until: Arc<AtomicU8>,
    state: Mutex<&'static str>,
    /// People who may be named.
    names: Mutex<Vec<String>>,
    /// Percent of the model fetched, while it is being fetched.
    fetching: Mutex<Option<u64>>,
}

impl Voice {
    fn now(&self) -> &'static str {
        *self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    async fn become_(&self, state: &'static str, e: &SignalEmitter<'_>) {
        *self.state.lock().unwrap_or_else(PoisonError::into_inner) = state;
        self.state_changed(e).await.ok();
    }

    fn fetched(&self) -> Option<u64> {
        *self.fetching.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn set_fetched(&self, percent: Option<u64>) {
        *self.fetching.lock().unwrap_or_else(PoisonError::into_inner) = percent;
    }

    async fn hear(&self, held: bool, e: &SignalEmitter<'_>) -> Result<String, Fault> {
        let model = model();
        if !model.is_file() {
            return Err("NoModel: speech recognition is not downloaded".into());
        }
        if self.now() != "idle" {
            return Err("already listening".into());
        }
        self.until.store(GO_ON, Ordering::Relaxed);
        self.become_("listening", e).await;
        let (level, levels) = async_channel::bounded(8);
        let until = Arc::clone(&self.until);
        let recording = blocking::unblock(move || record(held, &until, &level));
        while let Ok(loud) = levels.recv().await {
            service::used();
            Self::level(e, loud).await.ok();
        }
        let Some(sound) = recording.await? else {
            return Ok(String::new());
        };
        self.become_("transcribing", e).await;
        let language = language();
        let names = self
            .names
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .join(", ");
        // What came before, as far as the model knows: with a question and a
        // text in it, those are what it hears best.
        let before = match (language.as_str(), names.as_str()) {
            ("en", "") => "What's my schedule?".into(),
            ("en", _) => format!("What's my schedule? Text {names}."),
            _ => names,
        };
        let started = Instant::now();
        let heard = blocking::unblock(move || read(&sound, &model, &language, &before)).await;
        let took = started.elapsed().as_millis();
        log::warn("listen", format_args!("heard it in {took} ms"));
        heard
    }
}

#[interface(name = "org.shipwright.Pilot.Voice1")]
impl Voice {
    /// The words of one thing said, `{"text"}`, until the speaker stops.
    async fn listen(&self, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> fdo::Result<String> {
        self.answer(false, &e).await
    }

    /// The same for as long as the key is held: `Finish` ends it.
    async fn listen_held(
        &self,
        #[zbus(signal_emitter)] e: SignalEmitter<'_>,
    ) -> fdo::Result<String> {
        self.answer(true, &e).await
    }

    /// Names that may be said, for what is heard from now on.
    fn expect(&self, names: Vec<String>) {
        *self.names.lock().unwrap_or_else(PoisonError::into_inner) = names;
    }

    fn finish(&self) {
        self.until.store(FINISH, Ordering::Relaxed);
    }

    fn cancel(&self) {
        self.until.store(CANCEL, Ordering::Relaxed);
    }

    /// Fetches the model, for as long as that takes; `Model` tells how far.
    async fn download(&self, #[zbus(signal_emitter)] e: SignalEmitter<'_>) -> fdo::Result<()> {
        let to = model();
        if to.is_file() || self.fetched().is_some() {
            return Ok(());
        }
        self.set_fetched(Some(0));
        self.model_changed(&e).await.ok();
        let (told, tells) = async_channel::bounded(1);
        let fetch = blocking::unblock(move || fetch(model_for(&language()), &to, &told));
        while let Ok(percent) = tells.recv().await {
            service::used();
            if self.fetched() != Some(percent) {
                self.set_fetched(Some(percent));
                self.model_changed(&e).await.ok();
            }
        }
        let done = fetch.await;
        self.set_fetched(None);
        self.model_changed(&e).await.ok();
        done.map_err(failed)
    }

    /// `idle`, `listening` or `transcribing`.
    #[zbus(property)]
    fn state(&self) -> String {
        self.now().into()
    }

    /// `ready`, `absent`, or the percent of it there is.
    #[zbus(property)]
    fn model(&self) -> String {
        match self.fetched() {
            Some(percent) => percent.to_string(),
            None if model().is_file() => "ready".into(),
            None => "absent".into(),
        }
    }

    /// How loud it is, 0 to 1.
    #[zbus(signal)]
    async fn level(emitter: &SignalEmitter<'_>, level: f64) -> zbus::Result<()>;
}

impl Voice {
    async fn answer(&self, held: bool, e: &SignalEmitter<'_>) -> fdo::Result<String> {
        service::used();
        let busy = self.now() != "idle";
        let said = self.hear(held, e).await;
        if !busy {
            self.become_("idle", e).await;
        }
        service::used();
        let said = said.map_err(failed)?;
        Ok(serde_json::json!({ "text": said }).to_string())
    }
}

fn fetch(model: &Model, to: &Path, told: &async_channel::Sender<u64>) -> Result<(), Fault> {
    // Under another name until it is known to be what it should.
    let new = to.with_extension("new");
    web::download(
        &format!("{MODELS}{}", model.name),
        &new,
        model.size,
        |done| {
            told.try_send((done * 100 / model.size).min(99)).ok();
            false
        },
    )?;
    if sum(&fs::read(&new)?) != model.sum {
        fs::remove_file(&new)?;
        return Err("the download is damaged".into());
    }
    Ok(fs::rename(&new, to)?)
}

fn sum(bytes: &[u8]) -> String {
    ring::digest::digest(&ring::digest::SHA256, bytes)
        .as_ref()
        .iter()
        .fold(String::new(), |hex, b| hex + &format!("{b:02x}"))
}

pub async fn serve() -> Result<(), Fault> {
    let voice = Voice {
        until: Arc::default(),
        state: Mutex::new("idle"),
        names: Mutex::default(),
        fetching: Mutex::new(None),
    };
    service::serve_as(NAME, PATH, voice).await
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn a_tapped_question_ends_when_the_speaker_does() {
        let mut ear = Ear::default();
        for _ in 0..10 {
            ear.hear(0.002);
        }
        assert!(!ear.spoke && !ear.over());
        for _ in 0..20 {
            ear.hear(0.1);
        }
        // A breath between words.
        for _ in 0..PAUSE - 1 {
            ear.hear(0.002);
        }
        assert!(ear.spoke && !ear.over());
        ear.hear(0.002);
        assert!(ear.over());
        // Nobody spoke, in a room with a fan.
        let mut ear = Ear::default();
        for n in 0..NOBODY {
            assert!(!ear.over(), "{n}");
            ear.hear(if n % 2 == 0 { 0.01 } else { 0.012 });
        }
        assert!(ear.over() && !ear.spoke);
    }

    /// A quiet moment, then speech for as long as it is read, one piece at
    /// a time.
    struct Loud(Duration, u8);

    impl Read for Loud {
        fn read(&mut self, into: &mut [u8]) -> std::io::Result<usize> {
            std::thread::sleep(self.0);
            into.fill(self.1);
            self.1 = 0x20;
            Ok(into.len())
        }
    }

    #[test]
    fn a_key_let_go_ends_it() {
        let (level, _levels) = async_channel::bounded(8);
        let until = Arc::new(AtomicU8::new(GO_ON));
        let key = Arc::clone(&until);
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(100));
            key.store(FINISH, Ordering::Relaxed);
        });
        let heard = listen(Loud(Duration::from_millis(10), 1), true, &until, &level).unwrap();
        let pieces = heard.unwrap().len() / PIECE;
        assert!((TAIL..60).contains(&pieces), "{pieces}");
    }

    #[test]
    fn a_silent_microphone_does_not_hold_the_key() {
        let (level, _levels) = async_channel::bounded(8);
        let until = AtomicU8::new(FINISH);
        let began = Instant::now();
        let heard = listen(Loud(Duration::from_secs(2), 1), true, &until, &level).unwrap();
        assert!(heard.is_none());
        assert!(began.elapsed() < Duration::from_secs(1));
    }

    #[test]
    fn sound_as_a_file() {
        let file = wav(&[1, -1]);
        assert_eq!(file.len(), 48);
        assert_eq!(&file[..4], b"RIFF");
        assert_eq!(file[4], 40);
        assert_eq!(&file[36..40], b"data");
        assert_eq!(&file[44..], [1, 0, 255, 255]);
        assert!((loudness(&[i16::MAX, -i16::MAX]) - 1.0).abs() < 0.001);
    }

    #[test]
    fn only_words() {
        assert_eq!(
            words(" Text Anna,\n I'm running late.\n"),
            "Text Anna, I'm running late."
        );
        assert_eq!(words("[BLANK_AUDIO]"), "");
        assert_eq!(
            words(" (wind blowing) What time is it?"),
            "What time is it?"
        );
    }

    #[test]
    fn the_model_looks_at_what_was_said() {
        assert_eq!(window(RATE), 1024);
        assert_eq!(window(RATE * 20), 1256);
        assert_eq!(window(RATE * 60), 1500);
        assert_eq!(model_for("en").name, ENGLISH.name);
        assert_eq!(model_for("hi").name, MANY.name);
        assert!(sum(b"").starts_with("e3b0c44298fc1c14"));
        assert!((2..=4).contains(&fast_cores()));
    }

    /// Reads a recording of words when there is a model for it:
    /// `SABLE_WHISPER_MODEL` and `SABLE_WHISPER_WAV` (16 kHz, one channel).
    #[test]
    fn a_real_recording() {
        let (Some(model), Some(sound)) = (
            std::env::var_os("SABLE_WHISPER_MODEL"),
            std::env::var_os("SABLE_WHISPER_WAV"),
        ) else {
            return;
        };
        let file = fs::read(sound).unwrap();
        let at = file.windows(4).position(|w| w == b"data").unwrap() + 8;
        let sound: Vec<i16> = file[at..]
            .as_chunks()
            .0
            .iter()
            .map(|b| i16::from_le_bytes(*b))
            .collect();
        let said = read(&sound, Path::new(&model), "en", "Anna, Raj.").unwrap();
        assert!(said.to_lowercase().contains("country"), "{said}");
    }
}
