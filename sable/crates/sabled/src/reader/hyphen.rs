//! Where words may be parted at the end of a line: Liang's algorithm, with
//! the patterns that TeX uses.

use std::collections::HashMap;
use std::sync::OnceLock;

/// Where a line may end within a word; not shown unless it does.
pub const SOFT: char = '\u{ad}';
/// The shortest word parted, in letters.
const SHORTEST: usize = 6;

/// Letters, and how good a break is before each and after the last.
type Patterns = HashMap<Vec<char>, Vec<u8>>;

fn read(list: &str) -> Patterns {
    list.lines()
        .filter(|line| !line.starts_with('%'))
        .flat_map(str::split_whitespace)
        .map(|pattern| {
            let mut letters = Vec::new();
            let mut values = vec![0];
            for c in pattern.chars() {
                let Some(value) = c.to_digit(10) else {
                    letters.push(c);
                    values.push(0);
                    continue;
                };
                if let Some(last) = values.last_mut() {
                    *last = u8::try_from(value).unwrap_or(0);
                }
            }
            (letters, values)
        })
        .collect()
}

macro_rules! patterns {
    ($file:literal) => {{
        static READ: OnceLock<Patterns> = OnceLock::new();
        READ.get_or_init(|| read(include_str!(concat!("hyphens/", $file, ".txt"))))
    }};
}

/// Bengali, Gurmukhi, Gujarati and the others follow Devanagari.
fn indian(c: char) -> bool {
    ('\u{900}'..='\u{d7f}').contains(&c)
}

/// The patterns for a word that begins with `first` in a book in `language`.
/// Those of India go by the script, whatever the book says it is in.
fn of(first: char, language: &str) -> Option<&'static Patterns> {
    if indian(first) {
        return Some(patterns!("indic"));
    }
    if !first.is_alphabetic() || first > '\u{24f}' {
        return None;
    }
    match language.split(['-', '_']).next().unwrap_or_default() {
        "en" | "eng" => Some(patterns!("en")),
        "fr" | "fre" | "fra" => Some(patterns!("fr")),
        "de" | "ger" | "deu" => Some(patterns!("de")),
        "es" | "spa" => Some(patterns!("es")),
        _ => None,
    }
}

/// Puts `word` in `out`, with a soft hyphen wherever it may be parted.
fn part(word: &[char], language: &str, out: &mut String) {
    let patterns = word
        .first()
        .filter(|_| word.len() >= SHORTEST && !word.contains(&SOFT))
        .and_then(|first| of(*first, language));
    let Some(patterns) = patterns else {
        out.extend(word);
        return;
    };
    let mut dotted = vec!['.'];
    dotted.extend(word.iter().map(|c| c.to_lowercase().next().unwrap_or(*c)));
    dotted.push('.');
    let mut values = vec![0; dotted.len() + 1];
    for from in 0..dotted.len() {
        for to in from + 1..=dotted.len().min(from + 12) {
            if let Some(found) = patterns.get(&dotted[from..to]) {
                for (value, new) in values[from..].iter_mut().zip(found) {
                    *value = (*value).max(*new);
                }
            }
        }
    }
    for (i, c) in word.iter().enumerate() {
        if i >= 2 && i + 3 <= word.len() && values[i + 1] % 2 == 1 {
            out.push(SOFT);
        }
        out.push(*c);
    }
}

/// `styled`, a block's text, with soft hyphens in its words.
pub fn soften(styled: &str, language: &str) -> String {
    let language = language.to_ascii_lowercase();
    let mut out = String::with_capacity(styled.len() * 5 / 4);
    let mut word = Vec::new();
    let mut until = None;
    for c in styled.chars() {
        if let Some(end) = until {
            // In a tag or an entity.
            out.push(c);
            if c == end {
                until = None;
            }
            continue;
        }
        // The joiners shape letters, and are of their word.
        let letter = c.is_alphabetic()
            || indian(c) && !matches!(c, '\u{964}'..='\u{970}') && !c.is_numeric()
            || matches!(c, '\u{200c}' | '\u{200d}' | SOFT);
        if letter {
            word.push(c);
            continue;
        }
        part(&word, &language, &mut out);
        word.clear();
        out.push(c);
        until = match c {
            '<' => Some('>'),
            '&' => Some(';'),
            _ => None,
        };
    }
    part(&word, &language, &mut out);
    out
}

#[cfg(test)]
mod tests {
    use super::{soften, SOFT};

    fn shown(text: &str, language: &str) -> String {
        soften(text, language).replace(SOFT, "-")
    }

    #[test]
    fn words_part_where_their_language_does() {
        assert_eq!(shown("hyphenation", "en-GB"), "hy-phen-ation");
        assert_eq!(
            shown(
                "<i class='hyphenation'>table</i> &hyphenation; associated",
                "en"
            ),
            "<i class='hyphenation'>table</i> &hyphenation; as-so-ci-ated"
        );
        assert_eq!(shown("Silbentrennung", "de"), "Sil-ben-tren-nung");
        assert_eq!(shown("hyphenation", ""), "hyphenation");
        assert_eq!(shown("библиотека", "ru"), "библиотека");
    }

    #[test]
    fn words_of_india_part_between_syllables() {
        // Whatever the book says it is in; never before a vowel's sign, nor
        // within letters that are joined.
        assert_eq!(shown("विश्वविद्यालय।", "en"), "वि-श्व-वि-द्यालय।");
        for word in ["স্বাধীনতার", "తెలుగుదేశం", "தமிழ்நாடு", "മലയാളത്തിൽ", "ગુજરાતીમાં"]
        {
            let parted = shown(word, "");
            assert!(parted.contains('-'), "{parted}");
            assert_eq!(parted.replace('-', ""), word);
        }
    }
}
