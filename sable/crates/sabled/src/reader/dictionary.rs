//! The dictionary: Princeton's `WordNet` 3.1, in the image as its own files.
//! An index is one line a word in the order of its bytes, with where each
//! meaning is in the data file.

use std::fs::File;
use std::io::{BufRead as _, BufReader, Seek as _, SeekFrom};
use std::path::Path;

use serde::Serialize;

use crate::Fault;

pub const FOLDER: &str = "/usr/share/sable/dictionary";
/// Words told that begin alike.
pub const LIKE: usize = 40;

const KINDS: [(&str, &str); 4] = [
    ("noun", "noun"),
    ("verb", "verb"),
    ("adj", "adjective"),
    ("adv", "adverb"),
];

/// Endings to take off a word that is not in the index as it stands, and
/// what goes in their place.
const ENDINGS: [(&str, &str, &str); 21] = [
    ("noun", "s", ""),
    ("noun", "ses", "s"),
    ("noun", "ves", "f"),
    ("noun", "ves", "fe"),
    ("noun", "xes", "x"),
    ("noun", "zes", "z"),
    ("noun", "ches", "ch"),
    ("noun", "shes", "sh"),
    ("noun", "men", "man"),
    ("noun", "ies", "y"),
    ("verb", "s", ""),
    ("verb", "ies", "y"),
    ("verb", "es", ""),
    ("verb", "ed", "e"),
    ("verb", "ed", ""),
    ("verb", "ied", "y"),
    ("verb", "ing", "e"),
    ("verb", "ing", ""),
    ("adj", "er", ""),
    ("adj", "est", ""),
    ("adj", "ier", "y"),
];

/// The commonest words that follow no rule.
const IRREGULAR: &str = "ate eat|became become|began begin|begun begin|bent bend|bitten bite|\
blew blow|blown blow|bore bear|borne bear|bought buy|bound bind|broke break|broken break|\
brought bring|built build|came come|caught catch|children child|chose choose|chosen choose|\
clung cling|crept creep|dealt deal|did do|done do|drank drink|drawn draw|dreamt dream|drew draw|\
driven drive|drove drive|drunk drink|dug dig|eaten eat|fallen fall|fed feed|feet foot|fell fall|\
felt feel|fled flee|flew fly|flown fly|flung fling|forgot forget|forgotten forget|fought fight|\
found find|froze freeze|frozen freeze|gave give|geese goose|given give|gone go|got get|grew grow|\
grown grow|had have|heard hear|held hold|hid hide|hidden hide|hung hang|kept keep|knelt kneel|\
knew know|known know|laid lay|lain lie|leapt leap|led lead|left leave|lent lend|lice louse|lit light|\
lost lose|made make|meant mean|met meet|mice mouse|paid pay|ran run|rang ring|ridden ride|\
risen rise|rode ride|rose rise|rung ring|said say|sang sing|sank sink|sat sit|saw see|seen see|\
sent send|shaken shake|shone shine|shook shake|shot shoot|shown show|shrank shrink|slain slay|\
slept sleep|slew slay|slid slide|slung sling|sold sell|sought seek|spent spend|spoke speak|\
spoken speak|sprang spring|spun spin|stole steal|stolen steal|stood stand|strode stride|\
struck strike|strung string|stuck stick|stung sting|sung sing|sunk sink|swam swim|swept sweep|\
swollen swell|swore swear|sworn swear|swum swim|swung swing|taken take|taught teach|teeth tooth|\
thought think|threw throw|thrown throw|told tell|took take|tore tear|torn tear|trod tread|\
understood understand|was be|went go|were be|wept weep|woke wake|woken wake|won win|wore wear|\
worn wear|wove weave|woven weave|written write|wrote write|better good|best good|worse bad|worst bad|\
men man|women woman|oxen ox|wives wife|knives knife|lives life|leaves leaf|wolves wolf";

#[derive(Debug, Default, PartialEq, Serialize)]
pub struct Sense {
    pub kind: &'static str,
    pub meaning: String,
    pub examples: Vec<String>,
    /// Others for the same.
    pub same: Vec<String>,
    /// The dictionary it is from; "" for `WordNet`.
    #[serde(skip_serializing_if = "String::is_empty")]
    pub from: String,
}

#[derive(Debug, Default, PartialEq, Serialize)]
pub struct Entry {
    /// The word as the dictionary has it, or "".
    pub word: String,
    pub senses: Vec<Sense>,
}

/// The first line of the sorted `text` not before `word`.
fn first(text: &[u8], word: &[u8]) -> usize {
    let start = |at: usize| {
        text[..at]
            .iter()
            .rposition(|b| *b == b'\n')
            .map_or(0, |n| n + 1)
    };
    let after = |at: usize| {
        text[at..]
            .iter()
            .position(|b| *b == b'\n')
            .map_or(text.len(), |n| at + n + 1)
    };
    let (mut low, mut high) = (0, text.len());
    while low < high {
        let line = start(low.midpoint(high));
        let end = after(line);
        let entry = text[line..end].split(|b| *b == b' ').next();
        if entry.unwrap_or_default() < word {
            low = end;
        } else {
            high = line;
        }
    }
    low
}

fn index(folder: &Path, kind: &str) -> Result<Vec<u8>, Fault> {
    let mut text = std::fs::read(folder.join(format!("index.{kind}")))
        .map_err(|e| format!("the dictionary is not on this phone: {e}"))?;
    // The licence is over the words, in lines that begin with spaces.
    let words = text
        .windows(2)
        .position(|w| w[0] == b'\n' && w[1] != b' ')
        .map_or(0, |n| n + 1);
    Ok(text.split_off(words))
}

fn line(text: &[u8], at: usize) -> &str {
    let end = text[at..]
        .iter()
        .position(|b| *b == b'\n')
        .map_or(text.len(), |n| at + n);
    std::str::from_utf8(&text[at..end]).unwrap_or_default()
}

/// Where `word`'s meanings are, the commonest first.
fn offsets(text: &[u8], word: &str) -> Vec<u64> {
    let entry = line(text, first(text, word.as_bytes()));
    let mut fields = entry.split_whitespace();
    if fields.next() != Some(word) {
        return Vec::new();
    }
    let count = fields.nth(1).and_then(|n| n.parse().ok()).unwrap_or(0);
    let all: Vec<&str> = fields.collect();
    all[all.len().saturating_sub(count)..]
        .iter()
        .filter_map(|n| n.parse().ok())
        .collect()
}

/// A line of a data file: the words for one meaning, and the meaning.
fn sense(entry: &str, word: &str, kind: &'static str) -> Option<Sense> {
    let (facts, gloss) = entry.split_once(" | ")?;
    let mut fields = facts.split(' ').skip(3);
    let count = usize::from_str_radix(fields.next()?, 16).ok()?;
    let same = fields
        .step_by(2)
        .take(count)
        // "galore(ip)" says where an adjective stands.
        .map(|w| w.split('(').next().unwrap_or(w).replace('_', " "))
        .filter(|w| !w.eq_ignore_ascii_case(word))
        .collect();
    let (meaning, rest) = gloss
        .find("; \"")
        .map_or((gloss, ""), |at| gloss.split_at(at));
    Some(Sense {
        kind,
        meaning: meaning.trim().to_owned(),
        examples: rest
            .split('"')
            .skip(1)
            .step_by(2)
            .map(str::to_owned)
            .collect(),
        same,
        from: String::new(),
    })
}

/// `word` and the words it may come from.
fn forms(kind: &str, word: &str) -> Vec<String> {
    let mut forms = vec![word.to_owned()];
    forms.extend(
        IRREGULAR
            .split('|')
            .filter_map(|pair| pair.split_once(' '))
            .filter(|(from, _)| *from == word)
            .map(|(_, to)| to.to_owned()),
    );
    for (of, ending, instead) in ENDINGS {
        if let Some(stem) = word
            .strip_suffix(ending)
            .filter(|s| of == kind && s.len() > 1)
        {
            forms.push(format!("{stem}{instead}"));
            // "running", "stopped": the letter doubled for the ending.
            let mut letters = stem.chars().rev();
            let last = letters.next();
            if instead.is_empty() && ending != "s" && last == letters.next() {
                forms.push(stem[..stem.len() - last.map_or(0, char::len_utf8)].to_owned());
            }
        }
    }
    forms
}

pub fn define(folder: &Path, asked: &str) -> Result<Entry, Fault> {
    let asked = asked
        .trim_matches(|c: char| !c.is_alphanumeric())
        .replace('\u{2019}', "'")
        .to_lowercase();
    let asked = asked.strip_suffix("'s").unwrap_or(&asked);
    let asked = asked.split_whitespace().collect::<Vec<_>>().join("_");
    let mut entry = Entry::default();
    if asked.is_empty() {
        return Ok(entry);
    }
    let mut kinds = Vec::new();
    for (file, kind) in KINDS {
        let text = index(folder, file)?;
        let found = forms(file, &asked)
            .into_iter()
            .map(|form| (offsets(&text, &form), form))
            .find(|(offsets, _)| !offsets.is_empty());
        if let Some((offsets, form)) = found {
            kinds.push((file, kind, form, offsets));
        }
    }
    // "saw" is a tool before it is the past of "see": as it stands first.
    kinds.sort_by_key(|(_, _, form, _)| *form != asked);
    for (file, kind, form, offsets) in kinds {
        let word = form.replace('_', " ");
        let mut data = BufReader::new(File::open(folder.join(format!("data.{file}")))?);
        for offset in offsets {
            data.seek(SeekFrom::Start(offset))?;
            let mut text = String::new();
            data.read_line(&mut text)?;
            entry.senses.extend(sense(&text, &word, kind));
        }
        if entry.word.is_empty() {
            entry.word = word;
        }
    }
    Ok(entry)
}

/// Words that begin with `start`.
pub fn like(folder: &Path, start: &str) -> Result<Vec<String>, Fault> {
    let start = start.trim_start().to_lowercase().replace(' ', "_");
    let mut words = Vec::new();
    if start.is_empty() {
        return Ok(words);
    }
    for (file, _) in KINDS {
        let text = index(folder, file)?;
        let mut at = first(&text, start.as_bytes());
        for _ in 0..LIKE {
            let entry = line(&text, at);
            let Some(word) = entry.split(' ').next().filter(|w| w.starts_with(&start)) else {
                break;
            };
            if !word.is_empty() {
                words.push(word.replace('_', " "));
            }
            at += entry.len() + 1;
            if at >= text.len() {
                break;
            }
        }
    }
    words.sort_unstable();
    words.dedup();
    words.truncate(LIKE);
    Ok(words)
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// A dictionary of a few words, in `WordNet`'s form.
    pub fn folder(dir: &Path) -> std::io::Result<()> {
        let head = "  1 This software and database is being provided\n";
        for (file, _) in KINDS {
            std::fs::write(dir.join(format!("index.{file}")), head)?;
            std::fs::write(dir.join(format!("data.{file}")), head)?;
        }
        let run =
            "00000010 38 v 02 run 0 hasten 1 000 | move fast; \"Don't run!\"; \"She ran home\"  \n";
        let sail = "00000099 03 n 02 sailing_boat 0 sailboat 0 001 @ 00000001 n 0000 | a boat with a sail  \n";
        std::fs::write(dir.join("data.verb"), run)?;
        std::fs::write(dir.join("data.noun"), sail)?;
        std::fs::write(
            dir.join("index.verb"),
            format!("{head}rub v 1 0 1 0 00000000  \nrun v 1 1 ~ 1 1 00000000  \n"),
        )?;
        std::fs::write(
            dir.join("index.noun"),
            format!("{head}sail n 1 0 1 0 00000000  \nsailboat n 1 1 @ 1 0 00000000  \nsailing_boat n 1 1 @ 1 0 00000000  \n"),
        )
    }

    fn in_folder(test: impl FnOnce(&Path) -> Result<(), Fault>) {
        let done = tempfile::tempdir().map_err(Fault::from).and_then(|dir| {
            folder(dir.path())?;
            test(dir.path())
        });
        assert!(done.is_ok(), "{done:?}");
    }

    #[test]
    fn a_word_is_found_in_the_form_it_stands_in() {
        in_folder(|dir| {
            for asked in ["run", "Running", "ran", "“runs,”"] {
                let entry = define(dir, asked)?;
                assert_eq!(entry.word, "run");
                assert_eq!(entry.senses.len(), 1, "{asked}");
            }
            let entry = define(dir, "run")?;
            assert_eq!(entry.senses[0].meaning, "move fast");
            assert_eq!(entry.senses[0].examples, ["Don't run!", "She ran home"]);
            assert_eq!(entry.senses[0].same, ["hasten"]);
            assert_eq!(define(dir, "sailing boats")?.word, "sailing boat");
            assert_eq!(define(dir, "xylem")?, Entry::default());
            assert_eq!(define(dir, "...")?, Entry::default());
            Ok(())
        });
    }

    #[test]
    fn words_are_told_by_how_they_begin() {
        in_folder(|dir| {
            assert_eq!(like(dir, "sai")?, ["sail", "sailboat", "sailing boat"]);
            assert_eq!(like(dir, "Ru")?, ["rub", "run"]);
            assert_eq!(like(dir, "zz")?, [""; 0]);
            Ok(())
        });
    }

    /// With the whole of `WordNet` at hand (`SABLE_DICTIONARY`).
    #[test]
    fn the_real_one_reads() {
        let Some(dir) = std::env::var_os("SABLE_DICTIONARY") else {
            return;
        };
        let dir = Path::new(&dir);
        for word in [
            "lighthouse",
            "children",
            "stopped",
            "saw",
            "best",
            "zealously",
        ] {
            let entry = define(dir, word);
            assert!(entry.is_ok_and(|e| !e.senses.is_empty()), "{word}");
        }
        assert!(like(dir, "light").is_ok_and(|w| w.len() == LIKE));
    }
}
