//! Records FM: the tuner's `PipeWire` source, encoded by ffmpeg to an Opus
//! file under Music/Recordings, where the music library finds it. While it
//! runs the file is a `.part`, so a half-made one is never listed, and one a
//! crash left is kept as the recording it is.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::route::NODE;

const PART: &str = "part";

pub struct Recording {
    capture: Child,
    encoder: Child,
    part: PathBuf,
    /// When it began, in milliseconds since 1970.
    pub since: i64,
}

fn dir() -> PathBuf {
    marathon_rt::dirs::home().join("Music/Recordings")
}

/// `station` as part of a file name.
fn file_part(station: &str) -> String {
    let clean: String = station
        .chars()
        .map(|c| {
            if c.is_control() || "/\\:*?\"<>|".contains(c) {
                ' '
            } else {
                c
            }
        })
        .take(60)
        .collect();
    clean.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// "2026-12-23 15.52.08", the phone's time.
fn stamp() -> io::Result<String> {
    let out = Command::new("date").arg("+%Y-%m-%d %H.%M.%S").output()?;
    let text = String::from_utf8_lossy(&out.stdout).trim().to_owned();
    if text.is_empty() {
        return Err(io::Error::other("no date for the recording"));
    }
    Ok(text)
}

/// The recording's file name, which the Media app reads the date, the
/// frequency and the station from.
fn file_name(stamp: &str, freq: u16, station: &str) -> String {
    let mhz = format!("{}.{}", freq / 100, freq % 100 / 10);
    let station = file_part(station);
    if station.is_empty() || station.starts_with(&mhz) {
        format!("{stamp} FM {mhz}.opus")
    } else {
        format!("{stamp} FM {mhz} {station}.opus")
    }
}

impl Recording {
    pub fn start(freq: u16, station: &str) -> io::Result<Self> {
        let dir = dir();
        fs::create_dir_all(&dir)?;
        let name = file_name(&stamp()?, freq, station);
        let part = dir.join(format!("{name}.{PART}"));
        let mut capture = Command::new("pw-cat")
            .args([
                "--record",
                "--raw",
                "--format",
                "s16",
                "--rate",
                "48000",
                "--channels",
                "2",
                "--target",
                NODE,
                "-P",
                r#"{ "node.name": "radio_fm_recording", "node.dont-fallback": true, "node.dont-reconnect": true }"#,
                "-",
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()?;
        let Some(audio) = capture.stdout.take() else {
            stop(&mut capture);
            return Err(io::Error::other("pw-cat gave no audio"));
        };
        let encoder = Command::new("ffmpeg")
            .args(["-nostdin", "-hide_banner", "-loglevel", "error", "-y"])
            .args(["-f", "s16le", "-ar", "48000", "-ac", "2", "-i", "pipe:0"])
            .args(["-c:a", "libopus", "-b:a", "160k"])
            .arg("-metadata")
            .arg(format!("title={}", name.trim_end_matches(".opus")))
            .arg("-metadata")
            .arg(format!("artist={station}"))
            .args(["-metadata", "album=FM recordings", "-f", "ogg"])
            .arg(&part)
            .stdin(audio)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn();
        let encoder = match encoder {
            Ok(e) => e,
            Err(e) => {
                stop(&mut capture);
                return Err(e);
            }
        };
        let since = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .ok()
            .and_then(|d| i64::try_from(d.as_millis()).ok())
            .unwrap_or(0);
        Ok(Self {
            capture,
            encoder,
            part,
            since,
        })
    }

    /// Whether either end stopped by itself: a full disk, the tuner gone.
    pub fn ended(&mut self) -> bool {
        [&mut self.capture, &mut self.encoder]
            .into_iter()
            .any(|c| !matches!(c.try_wait(), Ok(None)))
    }

    /// Ends the audio, lets ffmpeg close the file, and lists it.
    pub fn finish(mut self) -> io::Result<()> {
        stop(&mut self.capture);
        let encoded = self.encoder.wait()?;
        keep(&self.part)?;
        if encoded.success() {
            Ok(())
        } else {
            Err(io::Error::other("the recording stopped early"))
        }
    }
}

fn stop(child: &mut Child) {
    child.kill().ok();
    child.wait().ok();
}

/// A `.part` as a recording, or gone when it holds nothing.
fn keep(part: &Path) -> io::Result<()> {
    if fs::metadata(part)?.len() == 0 {
        return fs::remove_file(part);
    }
    fs::rename(part, part.with_extension(""))
}

/// Keeps what a crash or a flat battery cut short.
pub fn recover() {
    recover_in(&dir());
}

fn recover_in(dir: &Path) {
    for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
        let path = entry.path();
        if path.extension().is_some_and(|e| e == PART) {
            keep(&path).ok();
        }
    }
}

/// Deletes the recording called `name`, a file name and nothing more.
pub fn delete(name: &str) -> io::Result<()> {
    delete_in(&dir(), name)
}

fn delete_in(dir: &Path, name: &str) -> io::Result<()> {
    if name.contains('/')
        || Path::new(name).extension().is_none_or(|e| e != "opus")
        || name.starts_with('.')
    {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "not a recording",
        ));
    }
    fs::remove_file(dir.join(name))
}

#[cfg(test)]
mod tests {
    use super::{delete_in, file_name, recover_in};
    use std::fs;

    #[test]
    fn a_recording_is_named_by_date_frequency_and_station() {
        let at = "2026-12-23 15.52.08";
        assert_eq!(
            file_name(at, 10690, "Classic"),
            "2026-12-23 15.52.08 FM 106.9 Classic.opus"
        );
        assert_eq!(
            file_name(at, 8810, "88.1 FM"),
            "2026-12-23 15.52.08 FM 88.1.opus"
        );
        assert_eq!(
            file_name(at, 9330, "../Rock/Pop: \"93\""),
            "2026-12-23 15.52.08 FM 93.3 .. Rock Pop 93.opus"
        );
    }

    #[test]
    fn a_cut_short_recording_is_kept_and_an_empty_one_is_not() -> std::io::Result<()> {
        let dir = std::env::temp_dir().join(format!("radiod-rec-{}", std::process::id()));
        fs::create_dir_all(&dir)?;
        fs::write(dir.join("a.opus.part"), b"sound")?;
        fs::write(dir.join("b.opus.part"), b"")?;
        recover_in(&dir);
        let mut names: Vec<_> = fs::read_dir(&dir)?
            .flatten()
            .map(|e| e.file_name())
            .collect();
        names.sort();
        assert_eq!(names, ["a.opus"]);

        assert!(delete_in(&dir, "../a.opus").is_err());
        assert!(delete_in(&dir, "song.mp3").is_err());
        assert!(delete_in(&dir, "a.opus").is_ok());
        assert_eq!(fs::read_dir(&dir)?.count(), 0);
        fs::remove_dir_all(&dir)
    }
}
