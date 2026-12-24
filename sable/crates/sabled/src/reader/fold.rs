//! Words as they are compared: in lower case, and with the letters of
//! India's scripts, which can be written in two ways, in one of them.

/// The letters that Unicode also writes as two, and those two.
const PAIRS: [(char, char, char); 40] = [
    ('\u{929}', '\u{928}', '\u{93c}'),
    ('\u{931}', '\u{930}', '\u{93c}'),
    ('\u{934}', '\u{933}', '\u{93c}'),
    ('\u{958}', '\u{915}', '\u{93c}'),
    ('\u{959}', '\u{916}', '\u{93c}'),
    ('\u{95a}', '\u{917}', '\u{93c}'),
    ('\u{95b}', '\u{91c}', '\u{93c}'),
    ('\u{95c}', '\u{921}', '\u{93c}'),
    ('\u{95d}', '\u{922}', '\u{93c}'),
    ('\u{95e}', '\u{92b}', '\u{93c}'),
    ('\u{95f}', '\u{92f}', '\u{93c}'),
    ('\u{9cb}', '\u{9c7}', '\u{9be}'),
    ('\u{9cc}', '\u{9c7}', '\u{9d7}'),
    ('\u{9dc}', '\u{9a1}', '\u{9bc}'),
    ('\u{9dd}', '\u{9a2}', '\u{9bc}'),
    ('\u{9df}', '\u{9af}', '\u{9bc}'),
    ('\u{a33}', '\u{a32}', '\u{a3c}'),
    ('\u{a36}', '\u{a38}', '\u{a3c}'),
    ('\u{a59}', '\u{a16}', '\u{a3c}'),
    ('\u{a5a}', '\u{a17}', '\u{a3c}'),
    ('\u{a5b}', '\u{a1c}', '\u{a3c}'),
    ('\u{a5e}', '\u{a2b}', '\u{a3c}'),
    ('\u{b48}', '\u{b47}', '\u{b56}'),
    ('\u{b4b}', '\u{b47}', '\u{b3e}'),
    ('\u{b4c}', '\u{b47}', '\u{b57}'),
    ('\u{b5c}', '\u{b21}', '\u{b3c}'),
    ('\u{b5d}', '\u{b22}', '\u{b3c}'),
    ('\u{b94}', '\u{b92}', '\u{bd7}'),
    ('\u{bca}', '\u{bc6}', '\u{bbe}'),
    ('\u{bcb}', '\u{bc7}', '\u{bbe}'),
    ('\u{bcc}', '\u{bc6}', '\u{bd7}'),
    ('\u{c48}', '\u{c46}', '\u{c56}'),
    ('\u{cc0}', '\u{cbf}', '\u{cd5}'),
    ('\u{cc7}', '\u{cc6}', '\u{cd5}'),
    ('\u{cc8}', '\u{cc6}', '\u{cd6}'),
    ('\u{cca}', '\u{cc6}', '\u{cc2}'),
    ('\u{ccb}', '\u{cca}', '\u{cd5}'),
    ('\u{d4a}', '\u{d46}', '\u{d3e}'),
    ('\u{d4b}', '\u{d47}', '\u{d3e}'),
    ('\u{d4c}', '\u{d46}', '\u{d57}'),
];

fn letter(c: char, out: &mut impl FnMut(char)) {
    match c {
        // What shapes a letter or parts a word is no letter.
        '\u{ad}' | '\u{200b}'..='\u{200d}' | '\u{feff}' => {}
        '\u{2019}' => out('\''),
        '\0'..='\u{7f}' => out(c.to_ascii_lowercase()),
        '\u{900}'..='\u{d7f}' => match PAIRS.binary_search_by_key(&c, |p| p.0) {
            Ok(at) => {
                letter(PAIRS[at].1, out);
                out(PAIRS[at].2);
            }
            Err(_) => out(c),
        },
        c => c.to_lowercase().for_each(out),
    }
}

pub fn fold(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    text.chars().for_each(|c| letter(c, &mut |c| out.push(c)));
    out
}

/// The same, and which letter of `text` each is of.
pub fn letters(text: &str) -> Vec<(char, usize)> {
    let mut out = Vec::with_capacity(text.len());
    for (at, c) in text.chars().enumerate() {
        letter(c, &mut |c| out.push((c, at)));
    }
    out
}

/// `text` without what stands around a word. The signs of India's scripts
/// are of it, though not all of them are letters.
pub fn word(text: &str) -> &str {
    text.trim_matches(|c: char| {
        !c.is_alphanumeric() && !matches!(c, '\u{900}'..='\u{963}' | '\u{971}'..='\u{d7f}')
    })
}

#[cfg(test)]
mod tests {
    use super::{fold, letters, word, PAIRS};

    #[test]
    fn one_word_in_two_spellings() {
        assert!(PAIRS.windows(2).all(|w| w[0].0 < w[1].0));
        assert_eq!(fold("पढ\u{93c}ना"), fold("प\u{95d}ना"));
        assert_eq!(fold("ৰো"), fold("ৰ\u{9c7}\u{9be}"));
        assert_eq!(fold("Don’t Ünder\u{ad}line"), "don't ünderline");
        let of: Vec<_> = letters("aक़b").iter().map(|l| l.1).collect();
        assert!(of == [0, 1, 1, 2] || of == [0, 1, 2, 3]);
        assert_eq!(word("“संस्कृतम्।”"), "संस्कृतम्");
        assert_eq!(word("(word),"), "word");
    }
}
