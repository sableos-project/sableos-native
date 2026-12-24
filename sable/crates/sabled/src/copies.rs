//! Whether two of the owner's files are the same one twice, so that a book
//! is listed once however it came.

use std::fs::File;
use std::io::{Read as _, Seek as _, SeekFrom};
use std::path::Path;

/// How much is compared at a file's start, middle and end. Files as long as
/// each other that agree there are copies: a book's text or sound is packed,
/// and differs all through.
const PART: u64 = 64 << 10;

/// A file's length and a sum of its parts.
fn sample(path: &Path) -> std::io::Result<(u64, u32)> {
    let mut file = File::open(path)?;
    let length = file.metadata()?.len();
    let mut sum = flate2::Crc::new();
    let mut part = Vec::new();
    for from in [0, length / 2, length.saturating_sub(PART)] {
        part.clear();
        file.seek(SeekFrom::Start(from))?;
        file.by_ref().take(PART).read_to_end(&mut part)?;
        sum.update(&part);
    }
    Ok((length, sum.sum()))
}

pub fn same(a: &Path, b: &Path) -> bool {
    let length = |p: &Path| p.metadata().map(|m| m.len()).ok();
    let both = length(a).is_some() && length(a) == length(b);
    both && sample(a).is_ok_and(|a| sample(b).is_ok_and(|b| a == b))
}

/// A name's letters and digits, to tell names that differ in how they are
/// written only.
pub fn plain(name: &str) -> String {
    name.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(char::to_lowercase)
        .collect()
}

/// A person's names in one order, without years: "Melville, Herman,
/// 1819-1891" is "Herman Melville".
pub fn person(name: &str) -> String {
    let mut words: Vec<String> = name
        .split(|c: char| !c.is_alphabetic())
        .filter(|w| !w.is_empty())
        .map(str::to_lowercase)
        .collect();
    words.sort();
    words.join(" ")
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn copies_are_told_from_others_as_long() {
        let dir = tempfile::tempdir().unwrap();
        let long = usize::try_from(PART).unwrap() * 5;
        let write = |name: &str, change: Option<usize>| {
            let mut bytes = vec![7_u8; long];
            if let Some(at) = change {
                bytes[at] = 8;
            }
            let path = dir.path().join(name);
            std::fs::write(&path, bytes).unwrap();
            path
        };
        let first = write("a", None);
        assert!(same(&first, &write("b", None)));
        for at in [0, long / 2, long - 1] {
            assert!(!same(&first, &write("c", Some(at))), "{at}");
        }
        assert!(!same(&first, &dir.path().join("none")));
        assert_eq!(plain("The Whale; or, Moby-Dick"), "thewhaleormobydick");
        assert_eq!(
            person("Melville, Herman, 1819-1891"),
            person("Herman Melville")
        );
    }
}
