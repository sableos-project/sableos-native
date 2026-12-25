// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

//! Facts from Wikipedia, for the phone's model to answer from: from memory
//! it makes up names and dates. And what it adds to a source is found here.

use reqwest::Url;
use serde_json::Value;

use crate::remote::{Remote, RemoteError};

/// The part of an article's opening that is read, in characters.
const OPENING: usize = 1400;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Page {
    pub title: String,
    pub url: String,
    pub opening: String,
}

pub struct Wikipedia {
    remote: Remote,
    /// The API's address; empty: not asked.
    api: String,
}

/// The words of a question to search for: what it is about.
fn subject(question: &str) -> String {
    const LEFT_OUT: &[&str] = &[
        "who", "what", "what's", "whats", "when", "where", "which", "how", "is", "are", "was",
        "were", "did", "does", "do", "the", "a", "an", "of", "in", "on", "to", "tell", "me",
        "about", "define", "many", "much", "there", "it", "for", "by", "from", "please",
    ];
    question
        .split(|c: char| {
            c.is_whitespace() || matches!(c, '?' | '!' | ',' | '"' | '\u{201c}' | '\u{201d}')
        })
        .map(|w| w.trim_matches('.').replace('\u{2019}', "'"))
        .filter(|w| !w.is_empty() && !LEFT_OUT.contains(&w.to_lowercase().as_str()))
        .collect::<Vec<_>>()
        .join(" ")
}

/// The best page of a reply: the one whose title says most of `subject`,
/// then the search's own order.
fn best(reply: &Value, subject: &str) -> Option<Page> {
    let subject = subject.to_lowercase();
    let about: Vec<&str> = subject.split_whitespace().collect();
    let mut pages: Vec<(usize, i64, Page)> = reply
        .pointer("/query/pages")?
        .as_array()?
        .iter()
        .filter_map(|p| {
            let text = |k: &str| p.get(k).and_then(Value::as_str).unwrap_or("").trim();
            // "Mercury may refer to:" answers nothing.
            let (title, opening) = (text("title"), text("extract"));
            if opening.is_empty() || p.pointer("/pageprops/disambiguation").is_some() {
                return None;
            }
            let lower = title.to_lowercase();
            let shared = lower
                .split(|c: char| !c.is_alphanumeric())
                .filter(|w| about.contains(w))
                .count();
            Some((
                shared,
                -p.get("index").and_then(Value::as_i64).unwrap_or(99),
                Page {
                    title: title.to_owned(),
                    url: text("fullurl").to_owned(),
                    opening: opening.to_owned(),
                },
            ))
        })
        .collect();
    pages.sort_by_key(|(shared, order, _)| std::cmp::Reverse((*shared, *order)));
    pages.into_iter().next().map(|(_, _, page)| page)
}

impl Wikipedia {
    pub fn new(remote: Remote, api: &str) -> Wikipedia {
        Wikipedia {
            remote,
            api: api.to_owned(),
        }
    }

    pub fn offered(&self) -> bool {
        !self.api.is_empty()
    }

    /// The article a question is about. Only the words searched for leave
    /// the phone.
    pub async fn page(&self, question: &str) -> Result<Option<Page>, RemoteError> {
        let subject = subject(&crate::web::clean_query(question));
        if subject.is_empty() || !self.offered() {
            return Ok(None);
        }
        let Ok(mut url) = Url::parse(&self.api) else {
            return Ok(None);
        };
        url.query_pairs_mut().extend_pairs([
            ("action", "query"),
            ("format", "json"),
            ("formatversion", "2"),
            ("redirects", "1"),
            ("generator", "search"),
            ("gsrsearch", &subject),
            ("gsrlimit", "3"),
            ("prop", "extracts|info|pageprops"),
            ("ppprop", "disambiguation"),
            ("exintro", "1"),
            ("explaintext", "1"),
            ("exlimit", "3"),
            ("exchars", &OPENING.to_string()),
            ("inprop", "url"),
        ]);
        let reply = self
            .remote
            .get_json("Wikipedia", "look up", url.as_str())
            .await?;
        Ok(best(&reply.body, &subject))
    }
}

/// The names and numbers of `sentence` that `read` does not have.
fn added(sentence: &str, read: &str) -> bool {
    let words = |text: &str| -> Vec<String> {
        text.replace(',', "")
            .split(|c: char| !c.is_alphanumeric())
            .filter(|w| !w.is_empty())
            .map(str::to_owned)
            .collect()
    };
    let known: Vec<String> = words(read).iter().map(|w| w.to_lowercase()).collect();
    words(sentence).iter().enumerate().any(|(i, w)| {
        let number = w.starts_with(|c: char| c.is_ascii_digit());
        // The first word has its capital from the sentence.
        let name =
            i > 0 && w.chars().count() > 2 && w.chars().next().is_some_and(char::is_uppercase);
        let lower = w.to_lowercase();
        // "Parisian" where the source has "Paris", "1990s" for "1990".
        let stem: String = lower.chars().take(4).collect();
        let digits: String = lower.chars().take_while(char::is_ascii_digit).collect();
        if number {
            !known.iter().any(|k| k.starts_with(&digits))
        } else {
            name && !known.iter().any(|k| k.starts_with(&stem))
        }
    })
}

fn sentences(text: &str) -> Vec<&str> {
    let mut out = Vec::new();
    let mut from = 0;
    let mut chars = text.char_indices().peekable();
    while let Some((i, c)) = chars.next() {
        let ends = matches!(c, '.' | '!' | '?' | '\n');
        // Not "J. R. R." or "St. Louis": a word of three letters before it.
        let word = text[from..i]
            .rsplit(|c: char| c.is_whitespace() || c == '.')
            .next()
            .map_or(0, |w| w.chars().count());
        let after = chars.peek().is_none_or(|(_, n)| n.is_whitespace());
        if c == '\n' || (ends && after && word > 2) || chars.peek().is_none() {
            let end = i + c.len_utf8();
            if !text[from..end].trim().is_empty() {
                out.push(text[from..end].trim());
            }
            from = end;
        }
    }
    out
}

/// `answer` without the sentences whose names or numbers are in nothing
/// that was read for it; None when nothing is left.
pub fn kept(answer: &str, read: &str) -> Option<String> {
    let kept: Vec<&str> = sentences(answer)
        .into_iter()
        .filter(|s| !added(s, read))
        .collect();
    (!kept.is_empty()).then(|| kept.join(" "))
}

/// The first sentence or two of an article.
pub fn lead(opening: &str) -> String {
    let mut lead = String::new();
    for s in sentences(opening).into_iter().take(2) {
        if !lead.is_empty() {
            if lead.chars().count() + s.chars().count() > 320 {
                break;
            }
            lead.push(' ');
        }
        lead += s;
    }
    lead
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use serde_json::json;

    const TOWER: &str = "The Eiffel Tower is a wrought-iron lattice tower in Paris, France. It \
                         is named after the engineer Gustave Eiffel, whose company built it from \
                         1887 to 1889. The tower is 330 metres (1,083 ft) tall.";

    #[test]
    fn the_page_is_the_one_asked_about() {
        assert_eq!(
            subject("How tall is the Eiffel Tower?"),
            "tall Eiffel Tower"
        );
        let reply = json!({"query": {"pages": [
            {"title": "Gustave Eiffel", "index": 1, "extract": "An engineer.", "fullurl": "g"},
            {"title": "Eiffel Tower", "index": 2, "extract": TOWER, "fullurl": "t"},
            {"title": "Tower", "index": 3, "extract": "May refer to:", "pageprops": {"disambiguation": ""}},
        ]}});
        assert_eq!(best(&reply, "tall Eiffel Tower").unwrap().url, "t");
        assert_eq!(best(&json!({"batchcomplete": true}), "x"), None);
    }

    #[test]
    fn what_the_model_adds_is_dropped() {
        assert_eq!(
            kept("It is 330 metres tall.", TOWER).unwrap(),
            "It is 330 metres tall."
        );
        assert_eq!(
            kept(
                "The Eiffel Tower is 1083 feet tall. It was painted by Renoir in 1912.",
                TOWER
            )
            .unwrap(),
            "The Eiffel Tower is 1083 feet tall."
        );
        assert_eq!(kept("The tower is 312 metres tall.", TOWER), None);
        assert!(kept("Built by a Parisian company.", TOWER).is_some());
    }

    #[test]
    fn sentences_end_where_they_do() {
        assert_eq!(
            sentences("J. R. R. Tolkien wrote it in 1937. It sold well!"),
            ["J. R. R. Tolkien wrote it in 1937.", "It sold well!"]
        );
        assert_eq!(
            lead(TOWER),
            "The Eiffel Tower is a wrought-iron lattice tower in Paris, France. It is named \
             after the engineer Gustave Eiffel, whose company built it from 1887 to 1889."
        );
    }
}
