// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

//! Text messages asked for in words, read by the phone with no model:
//! "text Anna: running late", "when did I last text Anna", "what did Anna
//! say about Friday". A text is sent only from its confirmation card, and
//! what the messages say goes to no model.

use std::sync::OnceLock;

use regex::Regex;

use crate::adapters::{Contact, TextMessage};
use crate::localtime::LocalNow;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Command {
    /// `rest` is the person and the words, not told apart yet: only the
    /// contacts can say where "Anna Maria I'm late" divides.
    Send { rest: String },
    /// `app` was named: these are not ordinary texts.
    OtherApp { app: String },
    /// The newest text, sent to them (`from_me`), from them, or either.
    Last { name: String, from_me: Option<bool> },
    /// What they said, about something when it is named.
    Said { name: String, about: Option<String> },
}

fn re(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    #[allow(clippy::expect_used, reason = "fixed patterns, each tested")]
    cell.get_or_init(|| Regex::new(pattern).expect("a valid pattern"))
}

/// The request in `text`, when it is about texts.
pub fn command(text: &str) -> Option<Command> {
    static APP: OnceLock<Regex> = OnceLock::new();
    static SEND: OnceLock<Regex> = OnceLock::new();
    static LAST: OnceLock<Regex> = OnceLock::new();
    static NEWEST: OnceLock<Regex> = OnceLock::new();
    static SAID: OnceLock<Regex> = OnceLock::new();
    let text = text.trim().replace('\u{2019}', "'");
    if let Some(c) = re(
        &SEND,
        r"(?is)^(?:please\s+)?(?:(?:can|could)\s+you\s+)?(?:text|sms|message|send\s+(?:an?\s+)?(?:text|sms|message)\s+to)\s+(.+)$",
    )
    .captures(&text)
    {
        let rest = c[1].trim().to_owned();
        let app = re(&APP, r"(?i)^[^:]{1,60}?\s(?:on|in|with|via)\s+(whatsapp|signal|telegram)\b")
            .captures(&rest)
            .map(|a| a[1].to_owned());
        return Some(app.map_or(Command::Send { rest }, |app| Command::OtherApp { app }));
    }
    let text = text.trim_end_matches(['?', '.', '!', ' ']);
    if let Some(c) = re(
        &LAST,
        r"(?i)^when\s+(?:did|was)\s+(?:the\s+last\s+time\s+)?(?:i\s+(?:last\s+)?(?:text|message|texted|messaged)|(?:the\s+)?last\s+(?:text|message)\s+(?:to|with))\s+(.{1,60})$",
    )
    .captures(text)
    {
        return Some(Command::Last {
            name: c[1].to_owned(),
            from_me: Some(true),
        });
    }
    if let Some(c) = re(
        &NEWEST,
        r"(?i)^(?:(?:what\s+(?:was|is)|what's|show(?:\s+me)?|read(?:\s+me)?)\s+)?(?:the\s+|my\s+)?(?:last|latest|newest)\s+(?:text|message)\s+(from|to|with)\s+(.{1,60})$",
    )
    .captures(text)
    {
        return Some(Command::Last {
            from_me: match c[1].to_ascii_lowercase().as_str() {
                "from" => Some(false),
                "to" => Some(true),
                _ => None,
            },
            name: c[2].to_owned(),
        });
    }
    let c = re(
        &SAID,
        r"(?i)^what\s+did\s+(.{1,40}?)\s+(?:say|text|write|message)(?:\s+(?:to\s+)?me)?(?:\s+about\s+(.{1,60}))?$",
    )
    .captures(text)?;
    // "What did you say", "what did I say": the conversation, not texts.
    if [
        "you", "i", "we", "they", "he", "she", "it", "cosgrove", "pilot",
    ]
    .contains(&c[1].to_ascii_lowercase().as_str())
    {
        return None;
    }
    Some(Command::Said {
        name: c[1].to_owned(),
        about: c.get(2).map(|a| a.as_str().to_owned()),
    })
}

fn words(s: &str) -> Vec<String> {
    s.split_whitespace()
        .map(|w| {
            w.trim_matches(|c: char| !c.is_alphanumeric())
                .to_lowercase()
        })
        .filter(|w| !w.is_empty())
        .collect()
}

/// The contacts called `name`: those named exactly that, else those with
/// each of its words as a word of theirs ("Anna" is not "Joanna").
pub fn called(name: &str, hits: Vec<Contact>) -> Vec<Contact> {
    let asked = words(name);
    if asked.is_empty() {
        return Vec::new();
    }
    let some: Vec<Contact> = hits
        .into_iter()
        .filter(|c| {
            let theirs = words(&c.name);
            asked.iter().all(|w| theirs.contains(w))
        })
        .collect();
    let exact: Vec<Contact> = some
        .iter()
        .filter(|c| words(&c.name) == asked)
        .cloned()
        .collect();
    if exact.is_empty() {
        some
    } else {
        exact
    }
}

/// Whether no word of a name the model looks up is in what it was given.
pub fn named_by_nobody(name: &str, given: &str) -> bool {
    let given = words(given);
    let name = words(name);
    // "Annas number" is Anna's.
    let alike = |a: &str, b: &str| a.starts_with(b) || b.starts_with(a);
    !name.is_empty()
        && !name
            .iter()
            .any(|n| given.iter().any(|g| g.chars().count() > 2 && alike(g, n)))
}

/// With its first letter a capital.
fn capital(s: &str) -> String {
    let mut chars = s.chars();
    chars
        .next()
        .map_or_default(|f| f.to_uppercase().chain(chars).collect())
}

/// The ways `rest` may divide into who and what, the likeliest first: at a
/// colon, else the longest name first.
pub fn divisions(rest: &str) -> Vec<(String, String)> {
    static COLON: OnceLock<Regex> = OnceLock::new();
    static LEAD: OnceLock<Regex> = OnceLock::new();
    let lead = re(
        &LEAD,
        r"(?i)^(?:[,;:\-]\s*)?(?:(?:that|saying|to\s+say)\b(?:\s+that\b)?[,:]?\s*)?",
    );
    let tidy = |body: &str| {
        let body = body.trim();
        let body = lead.replace(body, "");
        let body = body
            .trim()
            .trim_matches(['"', '\u{201c}', '\u{201d}'])
            .trim();
        capital(body)
    };
    if let Some(c) = re(&COLON, r"(?s)^([^:]{1,60}?)\s*:\s+(.+)$").captures(rest) {
        // "Anna I'll be there at 5: sorry" divides by the name instead.
        if c[1].split_whitespace().count() <= 4 {
            return vec![(c[1].to_owned(), tidy(&c[2]))];
        }
    }
    let mut all: Vec<(String, String)> = rest
        .match_indices(char::is_whitespace)
        .filter(|(i, _)| *i > 0)
        .take(4)
        .map(|(i, _)| {
            let name = rest[..i].trim_end_matches([',', ';', '-']).trim();
            (name.to_owned(), tidy(&rest[i..]))
        })
        .filter(|(name, body)| !name.is_empty() && !body.is_empty())
        .collect();
    all.reverse();
    all
}

/// "today at 14:05", "on Tuesday at 09:12", "on 3 December at 18:30".
pub fn when(at: &LocalNow, now: &LocalNow) -> String {
    let long = at.long_date();
    let mut parts = long.split(' ');
    let (day, date, month, year) = (
        parts.next().unwrap_or(""),
        parts.next().unwrap_or(""),
        parts.next().unwrap_or(""),
        parts.next().unwrap_or(""),
    );
    let time = at.hhmm();
    if at.epoch >= now.midnight() {
        format!("today at {time}")
    } else if at.epoch >= now.local_time(-1, 0, 0) {
        format!("yesterday at {time}")
    } else if at.epoch >= now.local_time(-6, 0, 0) {
        format!("on {day} at {time}")
    } else if at.year == now.year {
        format!("on {date} {month} at {time}")
    } else {
        format!("on {date} {month} {year}")
    }
}

const QUOTED: usize = 300;

fn quote(text: &str) -> String {
    let text = text.trim();
    if text.is_empty() {
        return "a picture or a file, without words".into();
    }
    let short: String = text.chars().take(QUOTED).collect();
    let more = if short.len() < text.len() {
        "\u{2026}"
    } else {
        ""
    };
    format!("\u{201c}{short}{more}\u{201d}")
}

/// The answer to [`Command::Last`].
pub fn last_answer(
    name: &str,
    from_me: Option<bool>,
    texts: &[TextMessage],
    now: &LocalNow,
    local_at: fn(i64) -> LocalNow,
) -> String {
    let newest = texts
        .iter()
        .filter(|t| from_me.is_none_or(|me| t.from_me == me))
        .max_by_key(|t| t.at);
    let Some(t) = newest else {
        return match from_me {
            Some(false) => format!("There are no texts from {name} on this phone."),
            Some(true) => format!("There are no texts to {name} on this phone."),
            None => format!("There are no texts with {name} on this phone."),
        };
    };
    let at = when(&local_at(t.at), now);
    if t.from_me {
        format!("You last texted {name} {at}: {}", quote(&t.text))
    } else {
        format!("{name} last texted you {at}: {}", quote(&t.text))
    }
}

/// The answer to [`Command::Said`]: the latest, or the ones with a word
/// of `about` in them, those with the most of them first.
pub fn said_answer(
    name: &str,
    about: Option<&str>,
    texts: &[TextMessage],
    now: &LocalNow,
    local_at: fn(i64) -> LocalNow,
) -> String {
    const SMALL: [&str; 12] = [
        "the", "a", "an", "my", "our", "his", "her", "their", "this", "that", "of", "to",
    ];
    let mut theirs: Vec<&TextMessage> = texts.iter().filter(|t| !t.from_me).collect();
    theirs.sort_by_key(|t| std::cmp::Reverse(t.at));
    let Some(latest) = theirs.first() else {
        return format!("There are no texts from {name} on this phone.");
    };
    let line = |t: &TextMessage| {
        let at = when(&local_at(t.at), now);
        format!("{}: {}", capital(&at), quote(&t.text))
    };
    let topic: Vec<String> = about
        .map_or_default(words)
        .into_iter()
        .filter(|w| !SMALL.contains(&w.as_str()))
        .collect();
    let Some(about) = about.filter(|_| !topic.is_empty()) else {
        return format!("{name}'s latest text. {}", line(latest));
    };
    // "invoices" finds "invoice": its beginning is enough for a long word.
    let stem = |w: &str| -> String {
        let n = w.chars().count();
        w.chars().take(if n > 5 { n - 1 } else { n }).collect()
    };
    let score = |t: &TextMessage| {
        let theirs = words(&t.text);
        topic
            .iter()
            .filter(|w| {
                let s = stem(w);
                theirs
                    .iter()
                    .any(|x| x == *w || (s.len() > 3 && x.starts_with(&s)))
            })
            .count()
    };
    let best = theirs.iter().map(|t| score(t)).max().unwrap_or(0);
    if best == 0 {
        return format!(
            "{name} hasn't texted you about {about}. The latest text. {}",
            line(latest)
        );
    }
    theirs
        .iter()
        .filter(|t| score(t) == best)
        .take(3)
        .map(|t| line(t))
        .collect::<Vec<_>>()
        .join("\n")
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    /// Friday 2 October 2026, 18:42 UTC.
    fn now() -> LocalNow {
        LocalNow::fixed_utc(1_790_966_550)
    }

    fn text(from_me: bool, hours_ago: i64, text: &str) -> TextMessage {
        TextMessage {
            from_me,
            text: text.into(),
            at: now().epoch - hours_ago * 3600,
        }
    }

    #[test]
    fn requests() {
        let send = |rest: &str| Some(Command::Send { rest: rest.into() });
        assert_eq!(
            command("text Anna: running late"),
            send("Anna: running late")
        );
        assert_eq!(
            command("Can you send a message to Anna saying hi"),
            send("Anna saying hi")
        );
        assert_eq!(
            command("text Anna on WhatsApp: hi"),
            Some(Command::OtherApp {
                app: "WhatsApp".into()
            })
        );
        let last = |name: &str, from_me| {
            Some(Command::Last {
                name: name.into(),
                from_me,
            })
        };
        assert_eq!(
            command("When did I last text Anna?"),
            last("Anna", Some(true))
        );
        assert_eq!(command("last message from Anna"), last("Anna", Some(false)));
        assert_eq!(
            command("What did Anna say about Friday?"),
            Some(Command::Said {
                name: "Anna".into(),
                about: Some("Friday".into())
            })
        );
        for other in [
            "what did you say about Friday",
            "what's a text message",
            "summarise this text",
            "when did Rome fall",
        ] {
            assert_eq!(command(other), None, "{other}");
        }
    }

    #[test]
    fn who_and_what() {
        assert_eq!(
            divisions("Anna: running late"),
            [("Anna".to_owned(), "Running late".to_owned())]
        );
        let d = divisions("Anna Maria that I'm late, sorry");
        assert!(d.contains(&("Anna Maria".into(), "I'm late, sorry".into())));
        assert_eq!(divisions("Anna").len(), 0);
        let c = |name: &str| Contact {
            name: name.into(),
            phones: vec![],
            emails: vec![],
        };
        let all = || vec![c("Anna Virtanen"), c("Joanna Smith"), c("Anna")];
        assert_eq!(called("anna", all()), [c("Anna")]);
        assert_eq!(called("Smith", all()), [c("Joanna Smith")]);
        assert_eq!(called("Bob", all()).len(), 0);
    }

    #[test]
    fn answers() {
        let at = LocalNow::fixed_utc;
        let texts = [
            text(false, 700, "Happy to do the invoice on Monday"),
            text(true, 30, "On my way"),
            text(false, 2, "Friday works, see you at the cafe"),
        ];
        let last = |me| last_answer("Anna", me, &texts, &now(), at);
        assert_eq!(
            last(Some(true)),
            "You last texted Anna yesterday at 12:42: \u{201c}On my way\u{201d}"
        );
        assert!(last(None).starts_with("Anna last texted you today at 16:42:"));
        let said = |about| said_answer("Anna", about, &texts, &now(), at);
        assert_eq!(
            said(Some("the invoices")),
            "On 3 September at 14:42: \u{201c}Happy to do the invoice on Monday\u{201d}"
        );
        assert!(said(Some("football")).starts_with("Anna hasn't texted you about football."));
        assert!(said(None).contains("Friday works"));
        assert!(last_answer("Bo", None, &[], &now(), at).contains("no texts with Bo"));
    }
}
