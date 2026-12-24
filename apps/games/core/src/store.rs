//! What the games keep between runs: one small text file each.

use std::path::PathBuf;
use std::sync::Mutex;

static FOLDER: Mutex<Option<PathBuf>> = Mutex::new(None);

/// Until this names a folder nothing is kept, as in the tests.
pub fn open(folder: &str) {
    if let Ok(mut kept) = FOLDER.lock() {
        *kept = (!folder.is_empty()).then(|| PathBuf::from(folder));
    }
}

fn file(name: &str) -> Option<PathBuf> {
    let folder = FOLDER.lock().ok()?.clone()?;
    Some(folder.join(format!("{name}.txt")))
}

pub fn read(name: &str) -> Option<String> {
    std::fs::read_to_string(file(name)?).ok()
}

/// Written beside the file and moved over it, so a power cut leaves the old one.
pub fn write(name: &str, text: &str) {
    let Some(path) = file(name) else { return };
    if let Some(folder) = path.parent() {
        let _ = std::fs::create_dir_all(folder);
    }
    let fresh = path.with_extension("new");
    if std::fs::write(&fresh, text).is_ok() {
        let _ = std::fs::rename(&fresh, &path);
    }
}

pub fn forget(name: &str) {
    if let Some(path) = file(name) {
        let _ = std::fs::remove_file(path);
    }
}

pub fn number(name: &str) -> i64 {
    read(name).and_then(|t| t.trim().parse().ok()).unwrap_or(0)
}

/// Keeps `value` if it beats the one kept, and gives the best.
pub fn best(name: &str, value: i64) -> i64 {
    let old = number(name);
    if value > old {
        write(name, &value.to_string());
        value
    } else {
        old
    }
}
