//! Plain text files as books: paragraphs out of lines, and chapters where
//! the text names them.

use super::markup::{escape, Block, Kind};

/// Paragraphs to a part, in a text with no chapters of its own.
const PART: usize = 400;

/// The text of `bytes`: UTF-8, UTF-16 with its mark, or Windows-1252.
pub fn decode(bytes: &[u8]) -> String {
    let wide = |of: fn([u8; 2]) -> u16| {
        let (pairs, _) = bytes[2..].as_chunks::<2>();
        String::from_utf16_lossy(&pairs.iter().map(|p| of(*p)).collect::<Vec<_>>())
    };
    match bytes {
        [0xff, 0xfe, ..] => return wide(u16::from_le_bytes),
        [0xfe, 0xff, ..] => return wide(u16::from_be_bytes),
        _ => {}
    }
    let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes);
    match std::str::from_utf8(bytes) {
        Ok(text) => text.to_owned(),
        Err(_) => bytes
            .iter()
            .map(|b| match b {
                0x80 => '€',
                0x85 => '…',
                0x91 => '‘',
                0x92 => '’',
                0x93 => '“',
                0x94 => '”',
                0x95 => '•',
                0x96 => '–',
                0x97 => '—',
                0x81..=0x9f => ' ',
                b => char::from(*b),
            })
            .collect(),
    }
}

/// "Chapter" in the languages of India.
const INDIAN: [&str; 24] = [
    "अध्याय",
    "भाग",
    "खंड",
    "खण्ड",
    "प्रकरण",
    "परिच्छेद",
    "सर्ग",
    "अध्यायः",
    "सर्गः",
    "অধ্যায়",
    "পরিচ্ছেদ",
    "খণ্ড",
    "অধ্যায়",
    "અધ્યાય",
    "પ્રકરણ",
    "ਅਧਿਆਇ",
    "ਕਾਂਡ",
    "அத்தியாயம்",
    "பாகம்",
    "అధ్యాయం",
    "అధ్యాయము",
    "ಅಧ್ಯಾಯ",
    "അദ്ധ്യായം",
    "ଅଧ୍ୟାୟ",
];

/// A line that names a chapter.
fn names_chapter(text: &str) -> bool {
    // "अध्याय 1", "पहला अध्याय".
    let bare: Vec<&str> = text
        .split_whitespace()
        .map(|w| w.trim_end_matches(['.', ':', '-', '–', '।']))
        .collect();
    match bare.as_slice() {
        [first, number, ..] if INDIAN.contains(first) => {
            return text.chars().count() < 70
                && (bare.len() == 2 || number.chars().all(char::is_numeric));
        }
        [_, last] if INDIAN.contains(last) => return true,
        _ => {}
    }
    let mut words = text.split_whitespace();
    let first = words
        .next()
        .unwrap_or_default()
        .trim_end_matches(['.', ':'])
        .to_lowercase();
    let short = text.chars().count() < 70 && !text.ends_with(',');
    match first.as_str() {
        "chapter" | "part" | "book" | "letter" | "act" | "canto" => {
            let number = words
                .next()
                .unwrap_or_default()
                .trim_end_matches(['.', ':', ',']);
            let spelt = [
                "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                "the", "eleven", "twelve",
            ];
            short
                && !number.is_empty()
                && (number.chars().all(|c| c.is_ascii_digit())
                    || number
                        .chars()
                        .all(|c| "IVXLCDM".contains(c.to_ascii_uppercase()))
                    || spelt.iter().any(|s| number.to_lowercase().starts_with(s)))
        }
        "prologue" | "epilogue" | "preface" | "introduction" | "foreword" | "afterword" => {
            short && text.split_whitespace().count() < 5
        }
        _ => false,
    }
}

/// The chapters of `text`: a name, "" for what comes before the first and
/// for the parts of a text without any, and the blocks.
pub fn chapters(text: &str) -> Vec<(String, Vec<Block>)> {
    let text = text.replace("\r\n", "\n").replace('\r', "\n");
    let lines: Vec<&str> = text.lines().map(str::trim_end).collect();
    let full = lines.iter().filter(|l| !l.is_empty()).count();
    let blank = lines.len() - full;
    let long = lines.iter().filter(|l| l.chars().count() > 100).count();
    // A line is a paragraph where lines are long or none stand apart;
    // elsewhere lines were broken to a width, and an empty one ends it.
    let whole = long * 5 > full || blank * 12 < full;

    let mut paragraphs: Vec<String> = Vec::new();
    let mut now = String::new();
    for line in &lines {
        if line.trim().is_empty() {
            if !now.is_empty() {
                paragraphs.push(std::mem::take(&mut now));
            }
            continue;
        }
        if whole {
            paragraphs.push(line.trim().to_owned());
            continue;
        }
        if !now.is_empty() {
            // Verse and lists are set in from the edge: their lines stay.
            now.push(if line.starts_with("  ") || line.starts_with('\t') {
                '\n'
            } else {
                ' '
            });
        }
        now.push_str(line.trim());
    }
    if !now.is_empty() {
        paragraphs.push(now);
    }

    let mut found: Vec<(String, Vec<Block>)> = vec![(String::new(), Vec::new())];
    let named = paragraphs.iter().filter(|p| names_chapter(p)).count() > 1;
    for paragraph in paragraphs {
        let title = named && names_chapter(&paragraph);
        if title || (!named && found.last().is_some_and(|c| c.1.len() >= PART)) {
            found.push((
                if title {
                    paragraph.clone()
                } else {
                    String::new()
                },
                Vec::new(),
            ));
        }
        if let Some((_, blocks)) = found.last_mut() {
            blocks.push(Block {
                kind: if title { Kind::Title } else { Kind::Text },
                text: escape(&paragraph).replace('\n', "<br>"),
                ..Block::default()
            });
        }
    }
    // Contents pages name every chapter in a row, with nothing in them.
    let mut kept: Vec<(String, Vec<Block>)> = Vec::new();
    for (name, blocks) in found {
        match kept.last_mut() {
            Some((_, before)) if named && before.len() == 1 && before[0].kind == Kind::Title => {
                before.extend(blocks);
            }
            _ if blocks.is_empty() => {}
            _ => kept.push((name, blocks)),
        }
    }
    kept
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::{chapters, decode};

    #[test]
    fn broken_lines_are_joined_and_chapters_found() {
        let text = "My Book\r\n\r\nChapter 1\r\n\r\nIt was a dark\r\nand stormy night.\r\n\r\nNext one.\r\n\r\nCHAPTER II. The end\r\n\r\nDone\r\n  and\r\n  gone.\r\n";
        let found = chapters(text);
        let names: Vec<_> = found.iter().map(|c| c.0.as_str()).collect();
        assert_eq!(names, ["", "Chapter 1", "CHAPTER II. The end"]);
        assert_eq!(found[1].1[1].text, "It was a dark and stormy night.");
        assert_eq!(found[2].1[1].text, "Done<br>and<br>gone.");
    }

    #[test]
    fn a_text_without_chapters_is_cut_into_parts() {
        let found = chapters(&"A line of its own that is a paragraph.\n".repeat(900));
        assert_eq!(found.len(), 3);
        assert_eq!(chapters("").len(), 0);
        let hindi = "अध्याय १\n\nएक दिन।\n\nदूसरा अध्याय\n\nभाग लेने वाले लोग आए।";
        let names: Vec<_> = chapters(hindi).into_iter().map(|c| c.0).collect();
        assert_eq!(names, ["अध्याय १", "दूसरा अध्याय"]);
        // "Part of" names nothing.
        assert_eq!(chapters("Part of it\n\nBook lovers\n\nx").len(), 1);
    }

    #[test]
    fn old_encodings_read() {
        assert_eq!(decode(b"caf\xe9 \x93x\x94"), "café “x”");
        assert_eq!(decode(b"\xff\xfeh\x00i\x00"), "hi");
        assert_eq!(decode("\u{feff}é".as_bytes()), "é");
    }
}
