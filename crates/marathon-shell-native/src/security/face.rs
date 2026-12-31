//! Face unlock: starts `sabled face` (`sable/crates/sabled/src/face.rs`) and
//! acts on the words it prints. The shell starts it itself, so nothing else
//! can say that the owner was seen. An ordinary front camera can be fooled by
//! a good picture, so a face opens the lock screen only: Vault, payments and
//! the settings here ask for the PIN.

use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::process::{Command, Stdio};
use std::sync::{Mutex, PoisonError};

use async_channel::Receiver;
use cxx_qt::{CxxQtThread, CxxQtType, Threading};
use cxx_qt_lib::QString;
use futures_lite::io::AsyncBufReadExt;
use futures_lite::{future, StreamExt};

use super::{confirm_owner, let_go, Secret, Security};
use crate::audit::{self, Severity};
use crate::i18n::fl;
use crate::{io, ipc, log, privacy};

const SABLED: &str = "/usr/bin/sabled";
const FRAMES: &str = "/usr/libexec/sable-face-frames";
/// Strangers seen before a face can't unlock until the PIN is used.
const MAX_MISSES: i32 = 5;

/// Whether this image can look at a face.
pub(super) fn has_camera() -> bool {
    Path::new(SABLED).exists() && Path::new(FRAMES).exists()
}

/// The owner's face as sabled learnt it.
fn learnt() -> PathBuf {
    marathon_rt::dirs::data().join("sable/face/owner.json")
}

pub(super) fn enrolled() -> bool {
    has_camera() && learnt().exists()
}

/// Forgets the owner's face.
pub(super) fn forget() -> std::io::Result<()> {
    match std::fs::remove_file(learnt()) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e),
        _ => Ok(()),
    }
}

/// What the camera sees while a face is learnt, for Settings to ask for: a
/// signal would show it to others too.
static PICTURE: Mutex<String> = Mutex::new(String::new());

fn show(picture: &str) {
    let mut now = PICTURE.lock().unwrap_or_else(PoisonError::into_inner);
    picture.clone_into(&mut now);
}

/// The newest picture in base64, "" while no face is learnt.
pub(super) fn picture() -> String {
    PICTURE
        .lock()
        .unwrap_or_else(PoisonError::into_inner)
        .clone()
}

#[derive(Debug, PartialEq, Eq)]
enum End {
    /// Its last word.
    Said(String),
    Stopped,
    Failed,
}

/// Runs `program face what` until it ends or `stop`; each word goes to `told`.
async fn run(program: &str, what: &str, stop: &Receiver<()>, mut told: impl FnMut(&str)) -> End {
    let child = Command::new(program)
        .args(["face", what])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .spawn();
    let mut child = match child {
        Ok(child) => child,
        Err(e) => {
            log::warn("security", format_args!("face {what}: {e}"));
            return End::Failed;
        }
    };
    let Some(stdout) = child.stdout.take() else {
        return End::Failed;
    };
    let mut lines = futures_lite::io::BufReader::new(blocking::Unblock::new(stdout)).lines();
    let mut last = String::new();
    let stopped = loop {
        let line = future::or(async { Some(lines.next().await) }, async {
            stop.recv().await.ok();
            None
        })
        .await;
        let Some(Some(Ok(word))) = line else {
            break line.is_none();
        };
        told(&word);
        last = word;
    };
    if stopped {
        // The camera's own program stops once nobody reads its pictures.
        child.kill().ok();
    }
    let done = blocking::unblock(move || child.wait()).await;
    if stopped {
        End::Stopped
    } else if done.is_ok_and(|status| status.success()) && !last.is_empty() {
        End::Said(last)
    } else {
        End::Failed
    }
}

/// "step 2 7" as its word and numbers; "40", a download's percent, as "fetch".
fn read(line: &str) -> (&str, i32, i32) {
    let mut words = line.split_whitespace();
    let word = words.next().unwrap_or_default();
    if let Ok(percent) = word.parse() {
        return ("fetch", percent, 100);
    }
    let mut number = || words.next().and_then(|n| n.parse().ok()).unwrap_or(0);
    let done = number();
    (word, done, number())
}

/// Learns the owner's face once `pin` is their quick PIN. Err says why it
/// didn't, or is empty when it was stopped.
async fn learn(qt: &CxxQtThread<Security>, pin: String, stop: Receiver<()>) -> Result<(), String> {
    let has_pin = ipc::on_gui(qt, |obj| obj.has_quick_pin)
        .await
        .map_err(|e| e.to_string())?;
    if !has_pin {
        return Err(fl!("face-needs-pin"));
    }
    confirm_owner(qt, pin).await?;
    if privacy::camera_blocked() {
        return Err(fl!("face-camera-off"));
    }
    let tell = |line: &str| {
        if let Some(picture) = line.strip_prefix("picture ") {
            return show(picture);
        }
        let (word, done, of) = read(line);
        if word != "done" {
            ipc::signal("Security", "FaceStatus", (word.to_owned(), done, of));
        }
    };
    match run(SABLED, "fetch", &stop, tell).await {
        End::Said(_) => {}
        End::Stopped => return Err(String::new()),
        End::Failed => return Err(fl!("face-download-failed")),
    }
    ipc::signal("Security", "FaceStatus", ("look".to_owned(), 0, 0));
    match run(SABLED, "learn", &stop, tell).await {
        End::Said(word) if word == "done" => Ok(()),
        End::Said(_) => Err(fl!("face-late")),
        End::Stopped => Err(String::new()),
        End::Failed => Err(fl!("face-camera-failed")),
    }
}

impl Security {
    pub(super) fn face_blocked(&self) -> &'static str {
        if !self.pin_entered {
            "restart"
        } else if self.face_misses >= MAX_MISSES {
            "attempts"
        } else {
            ""
        }
    }

    pub(super) fn face_ready(&self) -> bool {
        self.face_enrolled
            && self.has_quick_pin
            && self.face_blocked().is_empty()
            && !self.is_locked_out()
    }

    pub(super) fn refresh_face(mut self: Pin<&mut Self>) {
        self.as_mut().rust_mut().face_enrolled = enrolled();
        self.face_changed();
    }

    /// Looks for the owner for a few seconds.
    pub(super) fn look_for_face(mut self: Pin<&mut Self>) {
        if !self.face_ready()
            || self.stop_face.is_some()
            || self.stop_learning.is_some()
            || privacy::camera_blocked()
        {
            return;
        }
        let (stop, stopped) = async_channel::bounded(1);
        self.as_mut().rust_mut().stop_face = Some(stop.clone());
        self.as_mut().face_changed();
        let qt = self.qt_thread();
        io::spawn(async move {
            let end = run(SABLED, "look", &stopped, |_| {}).await;
            qt.queue(move |mut obj| {
                // Not once it was let go, as by a PIN that unlocked meanwhile.
                let mine = obj
                    .stop_face
                    .as_ref()
                    .is_some_and(|s| s.same_channel(&stop));
                let_go(&mut obj.as_mut().rust_mut().stop_face, &stop);
                obj.as_mut().face_changed();
                if let (true, End::Said(word)) = (mine, end) {
                    obj.face_seen(&word);
                }
            })
            .ok();
        });
    }

    fn face_seen(mut self: Pin<&mut Self>, word: &str) {
        match word {
            "yes" if self.face_ready() => self.finish(true, Secret::Face),
            "other" => {
                let misses = self.face_misses + 1;
                self.as_mut().rust_mut().face_misses = misses;
                audit::log(
                    Severity::Warning,
                    &format!(
                        "Authentication failure: user={} reason=Invalid face source=camera",
                        self.user
                    ),
                );
                if misses < MAX_MISSES {
                    self.biometric_prompt(&QString::from(fl!("face-not-recognised")));
                } else {
                    self.as_mut().face_changed();
                    self.biometric_prompt(&QString::from(fl!("face-too-many")));
                }
            }
            "dark" => self.biometric_prompt(&QString::from(fl!("face-dark"))),
            // Nobody there, as when it is lifted off a table.
            _ => {}
        }
    }

    pub(super) fn stop_looking(mut self: Pin<&mut Self>) {
        if let Some(stop) = self.as_mut().rust_mut().stop_face.take() {
            stop.try_send(()).ok();
            self.face_changed();
        }
    }

    /// Learns the owner's face; false while that runs already.
    pub(super) fn start_learning(mut self: Pin<&mut Self>, pin: String) -> bool {
        if self.stop_learning.is_some() {
            return false;
        }
        self.as_mut().stop_looking();
        let (stop, stopped) = async_channel::bounded(1);
        self.as_mut().rust_mut().stop_learning = Some(stop.clone());
        let qt = self.qt_thread();
        io::spawn(async move {
            let outcome = learn(&qt, pin, stopped).await;
            show("");
            ipc::on_gui(&qt, move |mut obj| {
                let_go(&mut obj.as_mut().rust_mut().stop_learning, &stop);
                obj.refresh_face();
            })
            .await
            .ok();
            match outcome {
                Ok(()) => ipc::signal("Security", "FaceEnrolled", ()),
                Err(reason) if reason.is_empty() => {}
                Err(reason) => ipc::signal("Security", "FaceFailed", (reason,)),
            }
        });
        true
    }

    pub(super) fn cancel_learning(mut self: Pin<&mut Self>) {
        if let Some(stop) = self.as_mut().rust_mut().stop_learning.take() {
            stop.try_send(()).ok();
        }
    }
}

/// Forgets the owner's face once `pin` is their quick PIN.
pub(super) async fn delete(qt: CxxQtThread<Security>, pin: String) {
    let outcome = match confirm_owner(&qt, pin).await {
        Ok(()) => forget().map_err(|e| e.to_string()),
        Err(reason) => Err(reason),
    };
    ipc::on_gui(&qt, Security::refresh_face).await.ok();
    match outcome {
        Ok(()) => ipc::signal("Security", "FaceDeleted", ()),
        Err(reason) => ipc::signal("Security", "FaceFailed", (reason,)),
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn reads_what_it_is_told() {
        assert_eq!(read("step 2 7"), ("step", 2, 7));
        assert_eq!(read("40"), ("fetch", 40, 100));
        assert_eq!(read("closer"), ("closer", 0, 0));
    }

    fn program(dir: &Path, script: &str) -> String {
        let path = dir.join("sabled");
        std::fs::write(&path, format!("#!/bin/sh\n{script}\n")).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
        path.to_string_lossy().into_owned()
    }

    #[test]
    fn only_a_run_that_ends_well_has_an_answer() {
        let dir = tempfile::tempdir().unwrap();
        let (stop, stopped) = async_channel::bounded(1);
        future::block_on(async {
            let good = program(dir.path(), "echo closer; echo $1 $2");
            let mut said = Vec::new();
            let end = run(&good, "look", &stopped, |l| said.push(l.to_owned())).await;
            assert_eq!(end, End::Said("face look".into()));
            assert_eq!(said, ["closer", "face look"]);
            let bad = program(dir.path(), "echo yes; exit 1");
            assert_eq!(run(&bad, "look", &stopped, |_| {}).await, End::Failed);
            let slow = program(dir.path(), "exec sleep 60");
            stop.try_send(()).unwrap();
            assert_eq!(run(&slow, "look", &stopped, |_| {}).await, End::Stopped);
            assert_eq!(run("/none", "look", &stopped, |_| {}).await, End::Failed);
        });
    }
}
