//! The owner's own dictionaries: `StarDict`'s, a folder of files that share
//! a name. `.ifo` says what they are, `.idx` has the words and where each
//! stands in `.dict`, or `.dict.dz`, which is packed in pieces that can be
//! read on their own, and `.syn` has more words for some.

use std::fs::{self, File};
use std::io::{Read as _, Seek as _, SeekFrom};
use std::path::{Path, PathBuf};

use flate2::read::{GzDecoder, MultiGzDecoder};
use flate2::{Decompress, FlushDecompress};

use super::dictionary::Sense;
use super::{fold, markup};
use crate::{service, Fault};

/// Folders into folders that are looked through.
const DEPTH: usize = 3;
/// The longest article read, and list of words, in bytes.
const ARTICLE: usize = 256 << 10;
const WORDS: u64 = 256 << 20;
/// Articles of one dictionary for one word.
const MOST: usize = 8;

struct Dictionary {
    name: String,
    /// Its files, without the ending.
    base: PathBuf,
    /// The letters of its articles' kinds, when all have the same.
    kinds: String,
    /// Places are told in eight bytes rather than four.
    wide: bool,
}

fn ending(base: &Path, ending: &str) -> PathBuf {
    let mut name = base.as_os_str().to_owned();
    name.push(ending);
    name.into()
}

impl Dictionary {
    fn open(ifo: &Path) -> Option<Self> {
        let text = fs::read_to_string(ifo).ok()?;
        let text = text.trim_start_matches('\u{feff}');
        if !text.starts_with("StarDict's dict ifo file") {
            return None;
        }
        let of = |key: &str| {
            text.lines()
                .filter_map(|line| line.split_once('='))
                .find(|(k, _)| k.trim() == key)
                .map_or_else(String::new, |(_, value)| value.trim().to_owned())
        };
        let name = of("bookname");
        Some(Self {
            name: if name.is_empty() {
                ifo.file_stem()?.to_string_lossy().into_owned()
            } else {
                name
            },
            base: ifo.with_extension(""),
            kinds: of("sametypesequence"),
            wide: of("idxoffsetbits") == "64",
        })
    }

    fn words(&self) -> Result<Vec<u8>, Fault> {
        let mut words = Vec::new();
        match File::open(ending(&self.base, ".idx")) {
            Ok(file) => file.take(WORDS).read_to_end(&mut words)?,
            Err(_) => GzDecoder::new(File::open(ending(&self.base, ".idx.gz"))?)
                .take(WORDS)
                .read_to_end(&mut words)?,
        };
        Ok(words)
    }

    /// Where the articles on `asked`, which is folded, are, and how long.
    fn places(&self, asked: &str) -> Result<Vec<(u64, usize)>, Fault> {
        let words = self.words()?;
        let after = if self.wide { 12 } else { 8 };
        // Words that mean another say which, by its number.
        let mut numbers = Vec::new();
        if let Ok(more) = fs::read(ending(&self.base, ".syn")) {
            entries(&more, 4, |_, word, place| {
                if same(word, asked) {
                    numbers.push(number(place));
                }
            });
        }
        let mut found = Vec::new();
        entries(&words, after, |n, word, place| {
            if same(word, asked) || numbers.contains(&n) {
                let (at, long) = place.split_at(after - 4);
                let long = usize::try_from(number(long)).unwrap_or(0);
                found.push((number(at), long.min(ARTICLE)));
            }
        });
        found.truncate(MOST);
        Ok(found)
    }

    fn article(&self, at: u64, long: usize) -> Result<Vec<u8>, Fault> {
        if let Ok(mut file) = File::open(ending(&self.base, ".dict")) {
            let mut article = vec![0; long];
            file.seek(SeekFrom::Start(at))?;
            file.read_exact(&mut article)?;
            return Ok(article);
        }
        packed(&ending(&self.base, ".dict.dz"), at, long)
    }

    /// The article as text, a line to a paragraph.
    fn told(&self, article: &[u8]) -> String {
        let mut rest = article;
        let mut kinds = self.kinds.bytes().peekable();
        let same = kinds.peek().is_some();
        let mut told: Vec<String> = Vec::new();
        while !rest.is_empty() {
            let kind = if same {
                let Some(kind) = kinds.next() else { break };
                kind
            } else {
                let kind = rest[0];
                rest = &rest[1..];
                kind
            };
            // The last of a known row of kinds is not told its length.
            let last = same && kinds.peek().is_none();
            let part;
            if last {
                (part, rest) = (rest, &[]);
            } else if kind.is_ascii_uppercase() {
                let Some((long, after)) = rest.split_first_chunk::<4>() else {
                    break;
                };
                let long = usize::try_from(u32::from_be_bytes(*long)).unwrap_or(usize::MAX);
                (part, rest) = after.split_at(long.min(after.len()));
            } else {
                let end = rest.iter().position(|b| *b == 0).unwrap_or(rest.len());
                part = &rest[..end];
                rest = rest.get(end + 1..).unwrap_or_default();
            }
            let text = String::from_utf8_lossy(part);
            match kind {
                b'm' | b'l' => told.push(text.trim().to_owned()),
                b't' | b'y' => told.push(format!("[{}]", text.trim())),
                b'h' | b'x' | b'g' => {
                    let text = text.replace("</k>", "</k><br/>");
                    for block in markup::blocks(&text) {
                        let lines = block.text.replace("<br>", "\n");
                        told.push(markup::plain(&lines).trim().to_owned());
                    }
                }
                _ => {}
            }
        }
        told.retain(|line| !line.is_empty());
        told.join("\n")
    }
}

/// Calls `each` with the number, the word and what follows it of each entry.
fn entries(list: &[u8], after: usize, mut each: impl FnMut(u64, &[u8], &[u8])) {
    let mut rest = list;
    let mut n = 0;
    while let Some(end) = rest.iter().position(|b| *b == 0) {
        let Some(place) = rest.get(end + 1..end + 1 + after) else {
            break;
        };
        each(n, &rest[..end], place);
        rest = &rest[end + 1 + after..];
        n += 1;
    }
}

fn number(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0, |n, b| n << 8 | u64::from(*b))
}

fn same(word: &[u8], asked: &str) -> bool {
    // Folding costs more than most words are worth.
    word.first()
        .is_some_and(|b| !b.is_ascii() || Some(b.to_ascii_lowercase()) == asked.bytes().next())
        && std::str::from_utf8(word).is_ok_and(|w| fold::fold(w) == asked)
}

/// `long` bytes at `at` of what is packed in `path`.
fn packed(path: &Path, at: u64, long: usize) -> Result<Vec<u8>, Fault> {
    let mut file = File::open(path)?;
    let mut head = [0; 12];
    file.read_exact(&mut head)?;
    let mut extra = Vec::new();
    if head[3] & 4 != 0 {
        extra.resize(usize::from(u16::from_le_bytes([head[10], head[11]])), 0);
        file.read_exact(&mut extra)?;
    }
    let pair = |from: usize| {
        extra
            .get(from..from + 2)
            .map(|b| usize::from(u16::from_le_bytes([b[0], b[1]])))
    };
    let pieces = (extra.starts_with(b"RA"))
        .then(|| Some((pair(6)?, pair(8)?)))
        .flatten()
        .filter(|(size, _)| *size > 0);
    let Some((size, count)) = pieces else {
        // An ordinary .gz: read up to there.
        let mut all = MultiGzDecoder::new(File::open(path)?);
        std::io::copy(&mut all.by_ref().take(at), &mut std::io::sink())?;
        let mut out = Vec::new();
        all.take(long as u64).read_to_end(&mut out)?;
        return Ok(out);
    };
    // A name, a remark and a sum may follow, before the pieces.
    let mut byte = [0];
    for flag in [8, 16] {
        if head[3] & flag != 0 {
            loop {
                file.read_exact(&mut byte)?;
                if byte[0] == 0 {
                    break;
                }
            }
        }
    }
    if head[3] & 2 != 0 {
        file.read_exact(&mut [0; 2])?;
    }
    let first = usize::try_from(at)? / size;
    let skip = usize::try_from(at)? % size;
    let mut start = 0;
    for piece in 0..first.min(count) {
        start += pair(10 + 2 * piece).ok_or("this dictionary is damaged")?;
    }
    file.seek(SeekFrom::Current(i64::try_from(start)?))?;
    let mut out = Vec::new();
    for piece in first..count {
        if out.len() >= skip + long {
            break;
        }
        let mut raw = vec![0; pair(10 + 2 * piece).ok_or("this dictionary is damaged")?];
        file.read_exact(&mut raw)?;
        let mut whole = Vec::with_capacity(size + 64);
        Decompress::new(false).decompress_vec(&raw, &mut whole, FlushDecompress::Sync)?;
        out.append(&mut whole);
    }
    Ok(out.into_iter().skip(skip).take(long).collect())
}

fn all(folders: &[PathBuf]) -> Vec<Dictionary> {
    let mut found = Vec::new();
    for folder in folders {
        let is = |p: &Path| p.extension().is_some_and(|e| e == "ifo");
        service::find(folder, DEPTH, is, &mut found);
    }
    found.sort();
    found.iter().filter_map(|p| Dictionary::open(p)).collect()
}

/// What the dictionaries in `folders` say of `asked`. One that is damaged
/// says nothing.
pub fn define(folders: &[PathBuf], asked: &str) -> Vec<Sense> {
    let asked = fold::fold(fold::word(asked));
    let mut senses = Vec::new();
    if asked.is_empty() {
        return senses;
    }
    for dictionary in all(folders) {
        for (at, long) in dictionary.places(&asked).unwrap_or_default() {
            let told = dictionary.article(at, long).map(|a| dictionary.told(&a));
            if let Some(meaning) = told.ok().filter(|t| !t.is_empty()) {
                senses.push(Sense {
                    meaning,
                    from: dictionary.name.clone(),
                    ..Sense::default()
                });
            }
        }
    }
    senses
}

/// Up to `most` of their words that begin with `start`.
pub fn like(folders: &[PathBuf], start: &str, most: usize) -> Vec<String> {
    let start = fold::fold(start.trim());
    let mut found = Vec::new();
    if start.is_empty() {
        return found;
    }
    for dictionary in all(folders) {
        let Ok(words) = dictionary.words() else {
            continue;
        };
        let after = if dictionary.wide { 12 } else { 8 };
        let mut few = Vec::new();
        entries(&words, after, |_, word, _| {
            if few.len() < most
                && word.first().is_some_and(|b| {
                    !b.is_ascii() || Some(b.to_ascii_lowercase()) == start.bytes().next()
                })
            {
                if let Ok(word) = std::str::from_utf8(word) {
                    if fold::fold(word).starts_with(&start) {
                        few.push(word.to_owned());
                    }
                }
            }
        });
        found.append(&mut few);
    }
    found
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use flate2::{Compress, Compression, FlushCompress};

    /// Writes a dictionary of `words`, packed when `size` says how small.
    fn write(folder: &Path, words: &[(&str, &str)], kinds: &str, size: Option<usize>) {
        let (mut idx, mut dict) = (Vec::new(), Vec::new());
        for (word, article) in words {
            idx.extend(word.bytes());
            idx.push(0);
            idx.extend(u32::try_from(dict.len()).unwrap().to_be_bytes());
            idx.extend(u32::try_from(article.len()).unwrap().to_be_bytes());
            dict.extend(article.bytes());
        }
        let ifo = format!("StarDict's dict ifo file\nversion=2.4.2\nbookname=शब्दकोश\n{kinds}\n");
        fs::write(folder.join("d.ifo"), ifo).unwrap();
        fs::write(folder.join("d.idx"), idx).unwrap();
        // "जल" is the same as the second word.
        fs::write(
            folder.join("d.syn"),
            ["जल\0".as_bytes(), &[0, 0, 0, 1]].concat(),
        )
        .unwrap();
        let Some(size) = size else {
            fs::write(folder.join("d.dict"), dict).unwrap();
            return;
        };
        let mut packer = Compress::new(Compression::default(), false);
        let (mut sizes, mut body) = (Vec::new(), Vec::new());
        for piece in dict.chunks(size) {
            let mut out = Vec::with_capacity(size * 2 + 100);
            packer
                .compress_vec(piece, &mut out, FlushCompress::Full)
                .unwrap();
            sizes.extend(u16::try_from(out.len()).unwrap().to_le_bytes());
            body.append(&mut out);
        }
        let two = |n: usize| u16::try_from(n).unwrap().to_le_bytes();
        let mut file = vec![0x1f, 0x8b, 8, 4 | 8, 0, 0, 0, 0, 0, 3];
        file.extend(two(10 + sizes.len()));
        file.extend(b"RA");
        for n in [6 + sizes.len(), 1, size, sizes.len() / 2] {
            file.extend(two(n));
        }
        file.extend(sizes);
        file.extend(b"d.dict\0");
        file.extend(body);
        fs::write(folder.join("d.dict.dz"), file).unwrap();
    }

    #[test]
    fn a_word_is_found_in_a_plain_and_in_a_packed_dictionary() {
        for size in [None, Some(7), Some(5000)] {
            let dir = tempfile::tempdir().unwrap();
            let words = [
                ("Agua", "water"),
                ("पानी", "<b>पानी</b> n.<br>water; rain"),
                ("पढ़ना", "to read, to study"),
            ];
            write(dir.path(), &words, "sametypesequence=h", size);
            let folders = [dir.path().to_owned()];
            let of = |word: &str| -> Vec<String> {
                define(&folders, word)
                    .into_iter()
                    .map(|s| s.meaning)
                    .collect()
            };
            assert_eq!(of("“पानी”,"), ["पानी n.\nwater; rain"]);
            assert_eq!(of("जल"), ["पानी n.\nwater; rain"]);
            assert_eq!(of("प\u{95d}ना"), ["to read, to study"]);
            assert_eq!(of("agua"), ["water"]);
            assert_eq!(of("x").len(), 0);
            assert_eq!(define(&folders, "agua")[0].from, "शब्दकोश");
            assert_eq!(like(&folders, "प", 9), ["पानी", "पढ़ना"]);
        }
    }

    #[test]
    fn articles_that_name_their_kinds() {
        let dir = tempfile::tempdir().unwrap();
        write(
            dir.path(),
            &[("a", "tei\0mfirst letter\0W\0\0\0\x02xxmend")],
            "",
            None,
        );
        let folders = [dir.path().to_owned()];
        assert_eq!(define(&folders, "A")[0].meaning, "[ei]\nfirst letter\nend");
        fs::write(dir.path().join("d.idx"), b"a\0\0\0").unwrap();
        assert_eq!(define(&folders, "a"), []);
        fs::write(dir.path().join("d.idx"), b"a\0\0\0\0\0\xff\xff\xff\xff").unwrap();
        assert_eq!(define(&folders, "a"), []);
    }
}
