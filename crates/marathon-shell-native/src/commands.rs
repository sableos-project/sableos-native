//! SableOS: Command, what the search sheet makes of its own prefixes and
//! words: `-buy milk` is a task, `call ana` a call. Nothing is sent or saved
//! from here: the app opens with the text filled in.

use crate::i18n::fl;

/// Someone of the address book a command can name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Person {
    pub name: String,
    pub phones: Vec<String>,
    pub emails: Vec<String>,
}

/// What a command does when it is chosen.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) enum Act {
    /// The app, its route and the route's parameters.
    Route(&'static str, &'static str, Vec<(&'static str, String)>),
    /// A switch or a step of the shell's own, by its Quick Settings id.
    System(&'static str),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Command {
    pub title: String,
    pub subtitle: String,
    pub act: Act,
}

/// The one kind of result a prefix asks for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Only {
    Apps,
    /// One app and its pages.
    App(&'static str),
    /// The commands alone.
    Commands,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub(crate) struct Typed {
    pub commands: Vec<Command>,
    pub only: Option<Only>,
    /// What to search for besides; all of it when empty with `only`.
    pub rest: String,
}

/// Id, the words that find it and its name.
fn actions() -> Vec<(&'static str, &'static str, String)> {
    vec![
        ("wifi", "wifi wi-fi wlan", fl!("command-wifi")),
        ("bluetooth", "bluetooth", fl!("command-bluetooth")),
        ("cellular", "mobile data cellular", fl!("command-data")),
        ("airplane", "airplane flight mode", fl!("command-airplane")),
        ("torch", "flashlight torch", fl!("command-torch")),
        ("silent", "silent mute sound", fl!("command-silent")),
        ("vibration", "vibration", fl!("command-vibration")),
        ("location", "location gps", fl!("command-location")),
        ("hotspot", "hotspot tethering", fl!("command-hotspot")),
        (
            "lowpower",
            "battery saver low power",
            fl!("command-battery"),
        ),
        ("nightlight", "night light", fl!("command-night")),
        ("screenshot", "screenshot", fl!("command-screenshot")),
        ("privacyscreen", "privacy screen", fl!("command-privacy")),
        ("incognito", "incognito typing", fl!("command-incognito")),
        ("lock", "lock screen", fl!("command-lock")),
        ("power", "power off restart shut down", fl!("command-power")),
    ]
}

fn system(rest: &str) -> Vec<Command> {
    let rest = rest.to_lowercase();
    actions()
        .into_iter()
        .filter(|(_, words, name)| {
            words.starts_with(&rest)
                || words.contains(&format!(" {rest}"))
                || name.to_lowercase().contains(&rest)
        })
        .map(|(id, _, title)| Command {
            title,
            subtitle: String::new(),
            act: Act::System(id),
        })
        .collect()
}

/// `text` as a number to call: at least five digits, a leading + or three
/// digits (911), so a year or "2048" is not one.
fn number(text: &str) -> Option<String> {
    let kept: String = text
        .chars()
        .filter(|c| !matches!(c, ' ' | '-' | '(' | ')' | '.' | '/'))
        .collect();
    let digits = kept.strip_prefix('+').unwrap_or(&kept);
    let all = digits
        .chars()
        .all(|c| c.is_ascii_digit() || c == '*' || c == '#');
    let count = digits.chars().filter(char::is_ascii_digit).count();
    // "3.14" is no emergency.
    let short = count == 3 && kept == text;
    let enough = count >= 5 || short || (kept.starts_with('+') && count > 0);
    (all && enough).then_some(kept)
}

/// `text` as the address of a page.
fn address(text: &str) -> Option<String> {
    if text.contains(char::is_whitespace) || text.contains('@') {
        return None;
    }
    let bare = text
        .strip_prefix("https://")
        .or_else(|| text.strip_prefix("http://"));
    let host = bare.unwrap_or(text).split(['/', '?', '#', ':']).next()?;
    let labels: Vec<&str> = host.split('.').collect();
    let good = labels.len() > 1
        && labels
            .iter()
            .all(|l| !l.is_empty() && l.chars().all(|c| c.is_alphanumeric() || c == '-'))
        && labels
            .last()
            .is_some_and(|l| l.chars().count() > 1 && l.chars().all(char::is_alphabetic));
    good.then(|| match bare {
        Some(_) => text.to_owned(),
        None => format!("https://{text}"),
    })
}

fn is_email(text: &str) -> bool {
    text.split_once('@').is_some_and(|(who, host)| {
        !who.is_empty() && address(host).is_some() && !text.contains(char::is_whitespace)
    })
}

/// The people whose name has a word starting with each word of `text`.
fn named<'a>(people: &'a [Person], text: &str) -> Vec<&'a Person> {
    let asked: Vec<String> = text.split_whitespace().map(str::to_lowercase).collect();
    if asked.is_empty() {
        return Vec::new();
    }
    let mut found: Vec<&Person> = people
        .iter()
        .filter(|p| {
            let name = p.name.to_lowercase();
            asked
                .iter()
                .all(|a| name.split_whitespace().any(|w| w.starts_with(a.as_str())))
        })
        .collect();
    found.sort_by_key(|p| p.name.to_lowercase());
    found.truncate(5);
    found
}

fn call(title: &str, number: &str) -> Command {
    Command {
        title: fl!("command-call", who = title),
        subtitle: if title == number {
            String::new()
        } else {
            number.to_owned()
        },
        act: Act::Route("phone", "/call", vec![("number", number.to_owned())]),
    }
}

fn message(title: &str, number: &str, body: &str) -> Command {
    Command {
        title: fl!("command-text", who = title),
        subtitle: if body.is_empty() {
            number.to_owned()
        } else {
            body.to_owned()
        },
        act: Act::Route(
            "messages",
            "conversation",
            vec![("number", number.to_owned()), ("body", body.to_owned())],
        ),
    }
}

fn mail(title: &str, to: &str, subject: &str) -> Command {
    Command {
        title: fl!("command-email", who = title),
        subtitle: subject.to_owned(),
        act: Act::Route(
            "email",
            "compose",
            vec![("to", to.to_owned()), ("subject", subject.to_owned())],
        ),
    }
}

/// One app's page with `text` in it.
fn filled(
    title: String,
    text: &str,
    app: &'static str,
    route: &'static str,
    key: &'static str,
) -> Command {
    Command {
        title,
        subtitle: text.to_owned(),
        act: Act::Route(app, route, vec![(key, text.to_owned())]),
    }
}

fn task(text: &str) -> Command {
    filled(fl!("command-task"), text, "tasks", "/new", "text")
}
fn note(text: &str) -> Command {
    filled(fl!("command-note"), text, "notes", "/new", "text")
}
fn event(text: &str) -> Command {
    filled(fl!("command-event"), text, "calendar", "/new", "title")
}
fn place(text: &str) -> Command {
    filled(fl!("command-map"), text, "maps", "search", "query")
}
fn web(text: &str) -> Command {
    filled(
        fl!("command-web"),
        text,
        "shipwright-pacific",
        "search",
        "query",
    )
}

/// `text` split after its first `words` words.
fn split_words(text: &str, words: usize) -> (&str, &str) {
    let mut seen = 0;
    let mut inside = false;
    for (i, c) in text.char_indices() {
        if c.is_whitespace() {
            if inside && seen == words {
                return (&text[..i], text[i..].trim_start());
            }
            inside = false;
        } else if !inside {
            inside = true;
            seen += 1;
        }
    }
    (text, "")
}

/// Who the first words of `text` name, the longest name first, and the words
/// after them.
fn who<'a>(people: &'a [Person], text: &'a str) -> (Vec<&'a Person>, &'a str) {
    let words = text.split_whitespace().count().min(4);
    for n in (1..=words).rev() {
        let (name, after) = split_words(text, n);
        let found = named(people, name);
        if !found.is_empty() {
            return (found, after);
        }
    }
    (Vec::new(), text)
}

fn calls(text: &str, people: &[Person]) -> Vec<Command> {
    if let Some(n) = number(text) {
        return vec![call(&n, &n)];
    }
    named(people, text)
        .iter()
        .flat_map(|p| p.phones.iter().map(|n| call(&p.name, n)))
        .collect()
}

fn texts(text: &str, people: &[Person]) -> Vec<Command> {
    let words = text.split_whitespace().count();
    for n in (1..=words).rev() {
        let (first, after) = split_words(text, n);
        if let Some(number) = number(first) {
            return vec![message(&number, &number, after)];
        }
    }
    let (found, after) = who(people, text);
    let mut out: Vec<Command> = found
        .iter()
        .flat_map(|p| p.phones.iter().map(|n| message(&p.name, n, after)))
        .collect();
    if out.is_empty() {
        out.push(filled(
            fl!("command-text-new"),
            text,
            "messages",
            "compose",
            "body",
        ));
    }
    out
}

fn emails(text: &str, people: &[Person]) -> Vec<Command> {
    let (first, after) = split_words(text, 1);
    if is_email(first) {
        return vec![mail(first, first, after)];
    }
    let (found, after) = who(people, text);
    let mut out: Vec<Command> = found
        .iter()
        .flat_map(|p| p.emails.iter().map(|e| mail(&p.name, e, after)))
        .collect();
    if out.is_empty() {
        out.push(filled(
            fl!("command-email-new"),
            text,
            "email",
            "compose",
            "subject",
        ));
    }
    out
}

/// Calls, then texts, then mail to each of `found`.
fn reach(found: &[&Person]) -> Vec<Command> {
    let mut out = Vec::new();
    for p in found {
        out.extend(p.phones.iter().map(|n| call(&p.name, n)));
        out.extend(p.phones.iter().map(|n| message(&p.name, n, "")));
        out.extend(p.emails.iter().map(|e| mail(&p.name, e, "")));
    }
    out
}

/// The text after `word` and a space, in any case.
fn after<'a>(query: &'a str, word: &str) -> Option<&'a str> {
    let head = query.get(..word.len())?;
    let rest = query.get(word.len()..)?;
    if !head.eq_ignore_ascii_case(word) || !rest.starts_with(char::is_whitespace) {
        return None;
    }
    let rest = rest.trim();
    (!rest.is_empty()).then_some(rest)
}

/// `/settings` and the like; any other `/words` are a note.
fn group(rest: &str) -> Typed {
    let (name, more) = split_words(rest, 1);
    let only = match name.to_lowercase().as_str() {
        "" => return Typed::default(),
        "apps" => Only::Apps,
        "settings" => Only::App("settings"),
        "private" => Only::App("vault"),
        "dual" | "work" => Only::App("spaces"),
        "hub" => {
            return Typed {
                commands: vec![Command {
                    title: fl!("command-hub"),
                    subtitle: String::new(),
                    act: Act::System("hub"),
                }],
                only: Some(Only::Commands),
                rest: String::new(),
            }
        }
        _ => {
            return Typed {
                commands: vec![note(rest)],
                only: Some(Only::Commands),
                rest: String::new(),
            }
        }
    };
    Typed {
        commands: Vec::new(),
        only: Some(only),
        rest: more.to_owned(),
    }
}

/// What `query`, as typed, asks for.
pub(crate) fn typed(query: &str, people: &[Person]) -> Typed {
    let query = query.trim();
    let alone = |commands| Typed {
        commands,
        only: Some(Only::Commands),
        rest: String::new(),
    };
    let beside = |commands| Typed {
        commands,
        only: None,
        rest: query.to_owned(),
    };
    if let Some(n) = number(query) {
        return beside(vec![call(&n, &n), message(&n, &n, "")]);
    }
    let mut chars = query.chars();
    let prefix = chars.next();
    let rest = chars.as_str().trim();
    match prefix {
        Some('?') => {
            return Typed {
                commands: Vec::new(),
                only: Some(Only::Apps),
                rest: rest.to_owned(),
            }
        }
        Some('!') => return alone(system(rest)),
        Some('@' | '#') => return alone(reach(&named(people, rest))),
        Some('/') => return group(rest),
        Some('-') if !rest.is_empty() => return alone(vec![task(rest)]),
        Some('+') if !rest.is_empty() => return alone(vec![event(rest)]),
        _ => {}
    }
    if let Some(url) = address(query) {
        return beside(vec![
            Command {
                title: fl!("command-open", address = query),
                subtitle: String::new(),
                act: Act::Route("shipwright-pacific", "open", vec![("url", url)]),
            },
            web(query),
        ]);
    }
    if is_email(query) {
        return beside(vec![mail(query, query, "")]);
    }
    if let Some(text) = after(query, "remind me") {
        return alone(vec![task(after(text, "to").unwrap_or(text))]);
    }
    if let Some(text) = after(query, "note") {
        return alone(vec![note(text)]);
    }
    if let Some(text) = after(query, "map") {
        return alone(vec![place(text)]);
    }
    if let Some(text) = after(query, "web").or_else(|| after(query, "g")) {
        return alone(vec![web(text)]);
    }
    if let Some(text) = after(query, "text") {
        return alone(texts(text, people));
    }
    if let Some(text) = after(query, "email") {
        return alone(emails(text, people));
    }
    if let Some(text) = after(query, "call") {
        let found = calls(text, people);
        if !found.is_empty() {
            return alone(found);
        }
    }
    // Two letters name too many people to be of use.
    if query.chars().count() > 2 {
        return beside(reach(&named(people, query)));
    }
    beside(Vec::new())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn people() -> Vec<Person> {
        vec![
            Person {
                name: "Ana Lima".into(),
                phones: vec!["+441632960001".into()],
                emails: vec!["ana@example.com".into()],
            },
            Person {
                name: "The Bank".into(),
                phones: vec!["5550100".into()],
                emails: Vec::new(),
            },
        ]
    }

    /// The app, route and parameters of the first command `query` gives.
    fn first(query: &str) -> (String, String, Vec<(&'static str, String)>) {
        match typed(query, &people()).commands.first().map(|c| &c.act) {
            Some(Act::Route(app, route, p)) => ((*app).into(), (*route).into(), p.clone()),
            Some(Act::System(id)) => ("system".into(), (*id).into(), Vec::new()),
            None => (String::new(), String::new(), Vec::new()),
        }
    }

    fn has(query: &str, app: &str, route: &str, key: &str, value: &str) {
        let (a, r, p) = first(query);
        assert_eq!((a.as_str(), r.as_str()), (app, route), "{query}");
        assert!(
            p.iter().any(|(k, v)| *k == key && v == value),
            "{query}: {p:?}"
        );
    }

    #[test]
    fn prefixes_fill_in_one_app() {
        has("-buy milk", "tasks", "/new", "text", "buy milk");
        has("/call the bank", "notes", "/new", "text", "call the bank");
        has(
            "+dentist friday",
            "calendar",
            "/new",
            "title",
            "dentist friday",
        );
        assert_eq!(typed("-buy milk", &[]).only, Some(Only::Commands));
        assert!(typed("-", &[]).commands.is_empty());
    }

    #[test]
    fn words_run_one_action() {
        has("remind me to pay rent", "tasks", "/new", "text", "pay rent");
        has("Note blue paint", "notes", "/new", "text", "blue paint");
        has("map coffee", "maps", "search", "query", "coffee");
        has("g rust", "shipwright-pacific", "search", "query", "rust");
        has("call ana", "phone", "/call", "number", "+441632960001");
        has(
            "text ana on my way",
            "messages",
            "conversation",
            "body",
            "on my way",
        );
        has(
            "text 5550100 hello",
            "messages",
            "conversation",
            "number",
            "5550100",
        );
        has(
            "text running late",
            "messages",
            "compose",
            "body",
            "running late",
        );
        has(
            "email ana lunch",
            "email",
            "compose",
            "to",
            "ana@example.com",
        );
        has("email lunch", "email", "compose", "subject", "lunch");
        // A word alone, or one an app's name starts with, stays a search.
        for query in ["call", "note", "notes", "maps", "calling", "games"] {
            assert_eq!(typed(query, &people()).only, None, "{query}");
            assert!(typed(query, &people()).commands.is_empty(), "{query}");
        }
    }

    #[test]
    fn numbers_call_first_then_text() {
        let got = typed("+44 20 7946 0000", &[]);
        assert_eq!(got.commands.len(), 2);
        has(
            "+44 20 7946 0000",
            "phone",
            "/call",
            "number",
            "+442079460000",
        );
        has("911", "phone", "/call", "number", "911");
        assert!(typed("2048", &[]).commands.is_empty());
    }

    #[test]
    fn addresses_open_and_can_be_searched_for() {
        has(
            "example.com",
            "shipwright-pacific",
            "open",
            "url",
            "https://example.com",
        );
        has(
            "www.example.com/page",
            "shipwright-pacific",
            "open",
            "url",
            "https://www.example.com/page",
        );
        assert_eq!(typed("example.com", &[]).commands.len(), 2);
        for query in ["3.14", "a..b", "hello.", "v1.2"] {
            assert!(typed(query, &[]).commands.is_empty(), "{query}");
        }
        has(
            "bob@example.com",
            "email",
            "compose",
            "to",
            "bob@example.com",
        );
    }

    #[test]
    fn prefixes_narrow_the_search() {
        let got = typed("?cam", &people());
        assert_eq!((got.only, got.rest.as_str()), (Some(Only::Apps), "cam"));
        let got = typed("/settings blue", &people());
        assert_eq!(
            (got.only, got.rest.as_str()),
            (Some(Only::App("settings")), "blue")
        );
        assert_eq!(typed("/work", &[]).only, Some(Only::App("spaces")));
        assert_eq!(typed("@ana", &people()).commands.len(), 3);
        assert_eq!(first("!wifi").1, "wifi");
        assert_eq!(first("!data").1, "cellular");
        assert_eq!(typed("!", &[]).commands.len(), actions().len());
        assert_eq!(first("/hub").1, "hub");
    }

    #[test]
    fn a_name_alone_offers_the_person_beside_the_apps() {
        let got = typed("lima", &people());
        assert_eq!((got.only, got.commands.len()), (None, 3));
        assert!(typed("li", &people()).commands.is_empty());
    }

    #[test]
    fn other_scripts_do_not_break_it() {
        for query in ["é", "नमस्ते", "text नमस्ते", "g é", "ca ll"] {
            typed(query, &people());
        }
    }
}
