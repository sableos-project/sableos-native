// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

//! The person's mail asked for in words, read by the phone with no model:
//! "any new emails?", "summary of my unread mail", "last email from Anna".
//! What the mail says goes to no model, and is not in the conversation the
//! next question is asked in.

use std::fmt::Write as _;
use std::path::Path;
use std::sync::OnceLock;

use regex::Regex;
use rusqlite::{Connection, OpenFlags};

use crate::localtime::LocalNow;

/// Which mail is asked for.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Asked {
    /// The newest one only, read or not.
    pub last: bool,
    pub today: bool,
    pub from: Option<String>,
}

/// What stands in the conversation for an answer about mail.
pub const TOLD: &str = "I read out some of their mail.";
const LISTED: usize = 5;
const QUOTED: usize = 120;

#[allow(clippy::expect_used, reason = "compiled-in patterns, each tested")]
fn re(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(pattern).expect("static regex"))
}

/// The mail `text` asks for, when that is all it asks. `text` is without
/// what is only polite.
pub fn command(text: &str) -> Option<Asked> {
    static LIST: OnceLock<Regex> = OnceLock::new();
    static WROTE: OnceLock<Regex> = OnceLock::new();
    let text = text.replace('\u{2019}', "'");
    let text = text.trim().trim_end_matches(['.', '!', '?', ' ']);
    if let Some(c) = re(
        &WROTE,
        r"(?i)^(?:who(?:'s| has)? (?:e-?)?mailed me|(?:did|has) (?P<from>[^,.?!]{1,40}?) (?:e-?)?mail(?:ed)? me)(?P<today> today)?$",
    )
    .captures(text)
    {
        return Some(Asked {
            last: false,
            today: c.name("today").is_some(),
            from: c
                .name("from")
                .map(|m| m.as_str().to_owned())
                .filter(|f| !["anyone", "anybody", "someone", "somebody"].contains(&f.to_lowercase().as_str())),
        });
    }
    // Any word before "of": "summary" is easily heard as something else.
    let c = re(
        &LIST,
        r"(?ix)^
        (?:(?P<lead>do\ i\ have|have\ i\ got|have\ i|did\ i\ get|are\ there|is\ there|what's|what\ is|whats|what\ are
            |what|which|show\ me|show|tell\ me\ about|tell\ me|give\ me|read\ me|read\ out|read|check|list|get
            |go\ through|summari[sz]e|sum\ up|how\ many)\s+)?
        (?:(?:the|a|an|any|my)\s+)?
        (?:(?:quick|short|brief)\s+)?
        (?:(?:\w+\s+of|overview|update\s+on|anything|something)\s+)?
        (?:(?:in|on)\s+)?
        (?P<which>(?:(?:the|all|my|any|some|new|unread|latest|last|newest|recent|most\ recent|today's)\s+
            (?:(?:in|on|of)\s+)?)*)
        (?P<what>e-?mails?|mails?|e-?mail\ messages?|inbox|mailbox)
        (?:\s+(?:do\ i\ have|have\ i\ got|have\ i|did\ i\ get|came\ in|are\ there|is\ there))?
        (?:\s+in\ my\ inbox)?
        (?P<today>\s+(?:today|this\ morning|this\ afternoon|this\ evening))?
        (?:\s+(?:now|yet|right\ now))?
        (?:\s+from\s+(?P<from>[^,.?!]{1,40}?))?
        (?P<later>\s+today)?
        $",
    )
    .captures(text)?;
    let lead = c.name("lead").map_or_default(|m| m.as_str().to_lowercase());
    let which = c["which"].to_lowercase();
    let what = c["what"].to_lowercase();
    let has = |words: &[&str]| which.split_whitespace().any(|w| words.contains(&w));
    let one = !what.ends_with('s') && !what.ends_with("box");
    let mut from = c.name("from").map(|m| m.as_str().to_owned());
    let mut today =
        c.name("today").is_some() || c.name("later").is_some() || which.contains("today's");
    if from
        .as_deref()
        .is_some_and(|f| f.eq_ignore_ascii_case("today"))
    {
        (from, today) = (None, true);
    }
    // "What's my email" is about the address, "new email" one to write.
    let fresh =
        has(&["unread", "latest", "last", "newest", "recent"]) || !lead.is_empty() && has(&["new"]);
    let asks = [
        "do i have",
        "have i got",
        "did i get",
        "is there",
        "check",
        "read",
        "summarise",
        "summarize",
    ]
    .contains(&lead.as_str());
    let any = text.to_lowercase().starts_with("any");
    if one && !(fresh || asks || any || from.is_some() || today) {
        return None;
    }
    Some(Asked {
        last: one && has(&["latest", "last", "newest", "recent"]),
        today,
        from,
    })
}

struct Mail {
    sender: String,
    subject: String,
    snippet: String,
    at: i64,
}

/// The answer, from the mail service's database `db`, the person's own
/// file; None when there is no such database.
pub fn answer(
    db: &Path,
    asked: &Asked,
    now: &LocalNow,
    local_at: fn(i64) -> LocalNow,
) -> Option<String> {
    let db = Connection::open_with_flags(db, OpenFlags::SQLITE_OPEN_READ_ONLY).ok()?;
    read(&db, asked, now, local_at)
        .inspect_err(|e| log::warn!("the mail: {e}"))
        .ok()
}

fn read(
    db: &Connection,
    asked: &Asked,
    now: &LocalNow,
    local_at: fn(i64) -> LocalNow,
) -> rusqlite::Result<String> {
    let accounts: i64 = db.query_row("SELECT COUNT(*) FROM accounts", [], |r| r.get(0))?;
    if accounts == 0 {
        return Ok("There is no mail account on the phone yet. You can add one in Mail.".into());
    }
    let since = if asked.today { now.midnight() } else { 0 };
    let from = asked.from.as_deref().map(str::to_lowercase);
    let list = |unread: bool| -> rusqlite::Result<Vec<Mail>> {
        let mut q = db.prepare(
            "SELECT m.sender, m.address, m.subject, m.snippet, m.date FROM messages m
             JOIN folders f ON f.account = m.account AND f.path = m.folder
             WHERE f.kind = 'inbox' AND m.date >= ?1 AND (m.seen = 0 OR NOT ?2)
             ORDER BY m.date DESC, m.id DESC",
        )?;
        let text = |r: &rusqlite::Row<'_>, i: usize| {
            r.get::<_, Option<String>>(i)
                .map(|s| tidy(&s.unwrap_or_default()))
        };
        let rows = q.query_map(rusqlite::params![since * 1000, unread], |r| {
            let (sender, address) = (text(r, 0)?, text(r, 1)?);
            let theirs = from.as_deref().is_none_or(|f| {
                format!(" {sender} {address}")
                    .to_lowercase()
                    .contains(&format!(" {f}"))
            });
            Ok(theirs.then_some(Mail {
                sender: if sender.is_empty() { address } else { sender },
                subject: text(r, 2)?,
                snippet: text(r, 3)?,
                at: r.get::<_, Option<i64>>(4)?.unwrap_or_default() / 1000,
            }))
        })?;
        rows.filter_map(Result::transpose).collect()
    };
    let whose = asked
        .from
        .as_deref()
        .map_or_default(|f| format!(" from {f}"));
    let day = if asked.today { " today" } else { "" };
    let line = |m: &Mail, quoted: usize| {
        let subject = if m.subject.is_empty() {
            "no subject"
        } else {
            &m.subject
        };
        let at = crate::texts::when(&local_at(m.at), now);
        let mut line = format!("{}, {at}: {subject}", m.sender);
        if !m.snippet.is_empty() {
            let short: String = m.snippet.chars().take(quoted).collect();
            let more = if short.len() < m.snippet.len() {
                "\u{2026}"
            } else {
                ""
            };
            write!(line, "\n\u{201c}{}{more}\u{201d}", short.trim_end()).ok();
        }
        line
    };
    let lines = |mails: &[Mail], most: usize| {
        mails
            .iter()
            .take(most)
            .map(|m| line(m, QUOTED))
            .collect::<Vec<_>>()
            .join("\n\n")
    };
    if !asked.last {
        let unread = list(true)?;
        if !unread.is_empty() {
            let n = unread.len();
            let s = if n == 1 { "" } else { "s" };
            let newest = if n > LISTED { " The newest:" } else { "" };
            return Ok(format!(
                "You have {n} unread email{s}{whose}{day}.{newest}\n\n{}",
                lines(&unread, LISTED)
            ));
        }
    }
    let all = list(false)?;
    Ok(match all.first() {
        None => format!("There is no mail{whose}{day} on this phone."),
        Some(newest) if asked.last => line(newest, 200),
        Some(_) => format!(
            "You have no unread mail{whose}{day}. The latest:\n\n{}",
            lines(&all, 3)
        ),
    })
}

/// On one line.
fn tidy(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;

    #[test]
    fn requests() {
        let new = Some(Asked::default());
        for all in [
            "Give me the summary of new emails.",
            "Give me the somebody of new emails.",
            "any new emails?",
            "Do I have any new mail",
            "do I have mail",
            "what's in my inbox",
            "what's new in my inbox",
            "anything new in my inbox",
            "check my email",
            "read my emails",
            "summarize my unread emails",
            "how many unread emails do I have",
            "show me the latest emails",
            "who emailed me",
            "did anyone email me",
            "unread mail",
        ] {
            assert_eq!(command(all), new, "{all}");
        }
        let from = |last, name: &str| {
            Some(Asked {
                last,
                today: false,
                from: Some(name.into()),
            })
        };
        assert_eq!(command("emails from Anna"), from(false, "Anna"));
        assert_eq!(command("the last email from Anna"), from(true, "Anna"));
        assert_eq!(command("Did Anna email me?"), from(false, "Anna"));
        let today = Some(Asked {
            today: true,
            ..Asked::default()
        });
        assert_eq!(command("what emails did I get today"), today);
        assert_eq!(command("today's emails"), today);
        for other in [
            "what's my email",
            "my email address",
            "new email",
            "send an email to Anna",
            "email Anna about lunch",
            "delete my emails",
            "what is Anna's email",
            "write a summary of the news",
            "check my emails and text Anna",
        ] {
            assert_eq!(command(other), None, "{other}");
        }
    }

    #[test]
    fn answers() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("mail.db");
        let now = LocalNow::fixed_utc(1_790_966_550);
        let at = LocalNow::fixed_utc;
        let ask = |a: &Asked| answer(&path, a, &now, at);
        assert_eq!(ask(&Asked::default()), None, "no mail service here");
        let db = Connection::open(&path).unwrap();
        db.execute_batch(
            "CREATE TABLE accounts (id INTEGER PRIMARY KEY);
             CREATE TABLE folders (account INTEGER, path TEXT, kind TEXT);
             CREATE TABLE messages (id INTEGER PRIMARY KEY, account INTEGER, folder TEXT, seen INTEGER,
                 subject TEXT, sender TEXT, address TEXT, date INTEGER, snippet TEXT);
             INSERT INTO folders VALUES (1, 'INBOX', 'inbox'), (1, 'Junk', 'junk');",
        )
        .unwrap();
        assert!(ask(&Asked::default()).unwrap().contains("no mail account"));
        db.execute("INSERT INTO accounts VALUES (1)", []).unwrap();
        let add = |folder: &str, seen: bool, subject: &str, sender: &str, hours: i64| {
            db.execute(
                "INSERT INTO messages (account, folder, seen, subject, sender, address, date, snippet)
                 VALUES (1, ?1, ?2, ?3, ?4, 'x@example.com', ?5, 'See  you')",
                rusqlite::params![folder, seen, subject, sender, (now.epoch - hours * 3600) * 1000],
            )
            .unwrap();
        };
        add("INBOX", true, "Lunch", "Anna Virtanen", 30);
        add("Junk", false, "Win", "Prize", 1);
        assert_eq!(
            ask(&Asked::default()).unwrap(),
            "You have no unread mail. The latest:\n\nAnna Virtanen, yesterday at 12:42: Lunch\n\u{201c}See you\u{201d}"
        );
        add("INBOX", false, "", "Bo", 2);
        assert_eq!(
            ask(&Asked::default()).unwrap(),
            "You have 1 unread email.\n\nBo, today at 16:42: no subject\n\u{201c}See you\u{201d}"
        );
        let anna = Asked {
            last: true,
            today: false,
            from: Some("anna".into()),
        };
        assert!(ask(&anna).unwrap().starts_with("Anna Virtanen, yesterday"));
        let today = Asked {
            last: false,
            today: true,
            from: Some("Anna".into()),
        };
        assert_eq!(
            ask(&today).unwrap(),
            "There is no mail from Anna today on this phone."
        );
    }
}
