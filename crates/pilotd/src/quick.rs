// SPDX-FileCopyrightText: 2026 SableOS contributors
// SPDX-License-Identifier: Apache-2.0

//! Requests the phone understands whole, with no model: a timer, a switch,
//! a sum, someone's number, the news. Only when nothing in the request is
//! left over: "set a timer for ten minutes and text Anna" is not one of
//! these, and goes on to the models.

use std::sync::OnceLock;

use regex::Regex;
use serde_json::{json, Value};

use crate::intents::{self, Slots};
use crate::localtime::LocalNow;

#[derive(Debug, Clone, PartialEq)]
pub enum Quick {
    /// An intent with a handler of its own.
    Handler(&'static str, Slots),
    /// An alarm or reminder at a time that could be morning or evening.
    DayPart(&'static str, u32, u32),
    /// A tool of the phone's, with its arguments.
    Tool(&'static str, Value),
    /// The time, the date, or both.
    Time,
    Date,
    Contact {
        name: String,
        email: bool,
    },
    Call(String),
    /// The headlines, about something when it is named.
    News(Option<String>),
    /// The headline with this number in the last ones shown.
    Headline(usize),
}

#[allow(clippy::expect_used, reason = "compiled-in patterns, each tested")]
fn re(cell: &'static OnceLock<Regex>, pattern: &str) -> &'static Regex {
    cell.get_or_init(|| Regex::new(pattern).expect("static regex"))
}

/// The request without what is only polite.
pub fn plain(text: &str) -> String {
    static POLITE: OnceLock<Regex> = OnceLock::new();
    let text = text.trim().replace('\u{2019}', "'");
    let polite = re(
        &POLITE,
        r"(?i)^(?:(?:hey|hi|ok|okay)\s+)?(?:cosgrove\b[\s,]*)?(?:please\s+)?(?:(?:can|could|would|will)\s+you\s+(?:please\s+)?)?",
    );
    let rest = polite.replace(&text, "");
    rest.trim_end_matches([' ', '.', '!', '?'])
        .trim_end_matches(" please")
        .trim_end_matches([',', ' '])
        .to_owned()
}

/// What `text` asks for, when all of it is understood.
pub fn read(text: &str, now: &LocalNow) -> Option<Quick> {
    let text = plain(text);
    if text.is_empty() || text.chars().count() > 160 {
        return None;
    }
    let lower = text.to_lowercase();
    clock(&text, &lower, now)
        .or_else(|| media(&text, &lower))
        .or_else(|| switch(&lower))
        .or_else(|| time(&lower))
        .or_else(|| sum(&lower))
        .or_else(|| news(&text))
        .or_else(|| contact(&text))
}

const NUMBERS: &[&str] = &[
    "a",
    "an",
    "half",
    "quarter",
    "one",
    "two",
    "three",
    "four",
    "five",
    "six",
    "seven",
    "eight",
    "nine",
    "ten",
    "eleven",
    "twelve",
    "thirteen",
    "fourteen",
    "fifteen",
    "sixteen",
    "seventeen",
    "eighteen",
    "nineteen",
    "twenty",
    "thirty",
    "forty",
    "fifty",
    "sixty",
    "seventy",
    "eighty",
    "ninety",
    "oh",
];
const LENGTHS: &[&str] = &[
    "hour", "hours", "hr", "hrs", "h", "minute", "minutes", "min", "mins", "m", "second",
    "seconds", "sec", "secs", "s",
];

/// Whether every word is a number or in one of `lists`.
fn only(lower: &str, lists: &[&[&str]]) -> bool {
    lower
        .split(|c: char| !c.is_alphanumeric() && c != '\'')
        .filter(|w| !w.is_empty())
        .all(|w| {
            // "10min", "7am", "1h30m"
            let letters = w.trim_start_matches(|c: char| c.is_ascii_digit());
            letters.is_empty()
                || lists.iter().any(|l| l.contains(&w))
                || (letters.len() < w.len()
                    && letters
                        .split(|c: char| c.is_ascii_digit())
                        .all(|l| l.is_empty() || lists.iter().any(|list| list.contains(&l))))
        })
}

/// "... called tea": the words before it, when the name ends the request.
fn before_name(lower: &str) -> &str {
    [" called ", " named ", " labelled ", " labeled "]
        .iter()
        .find_map(|k| lower.split_once(k))
        .filter(|(_, name)| !name.contains(" and ") && !name.contains(','))
        .map_or(lower, |(head, _)| head)
}

fn clock(text: &str, lower: &str, now: &LocalNow) -> Option<Quick> {
    const TIMER: &[&str] = &[
        "set",
        "start",
        "make",
        "create",
        "me",
        "the",
        "timer",
        "for",
        "of",
        "and",
        "countdown",
        "put",
        "on",
        "new",
    ];
    const ALARM: &[&str] = &[
        "set",
        "make",
        "create",
        "add",
        "me",
        "the",
        "my",
        "an",
        "alarm",
        "for",
        "at",
        "wake",
        "up",
        "am",
        "pm",
        "p",
        "o'clock",
        "oclock",
        "clock",
        "o",
        "past",
        "to",
        "after",
        "in",
        "tomorrow",
        "today",
        "tonight",
        "morning",
        "afternoon",
        "evening",
        "noon",
        "midday",
        "midnight",
        "night",
        "new",
    ];
    let said = before_name(lower);
    if lower.contains("timer") && lower.matches("timer").count() == 1 {
        return (only(said, &[TIMER, NUMBERS, LENGTHS]))
            .then(|| intents::parse_timer(text).ok())
            .flatten()
            .map(|s| Quick::Handler("timer", s));
    }
    if lower.contains("alarm") || lower.starts_with("wake me") {
        if !only(said, &[ALARM, NUMBERS]) || intents::clock_cancel(text).is_some() {
            return None;
        }
        let slots = intents::parse_alarm(text).ok()?;
        if let Some((hour, minute)) = intents::open_day_part(text) {
            return Some(Quick::DayPart("alarm", hour, minute));
        }
        let Slots::Alarm { hour, minute, .. } = slots else {
            return None;
        };
        // An alarm rings the next time it is that late, which is not
        // tomorrow while that is still to come today.
        let passed = (hour, minute) <= (now.hour, now.minute);
        let meant = |word: &str, when: bool| !lower.contains(word) || when;
        return (meant("tomorrow", passed) && meant("today", !passed) && meant("tonight", !passed))
            .then_some(Quick::Handler("alarm", slots));
    }
    reminder(text, lower)
}

fn reminder(text: &str, lower: &str) -> Option<Quick> {
    // Another day, or more than one thing: not in the words here.
    const OTHER: &[&str] = &[
        "and", "then", "every", "each", "daily", "weekly", "next", "on", "week", "month", "year",
        "days", "weekend", "when", "if", "before", "after",
    ];
    if !lower.starts_with("remind me ") {
        return None;
    }
    if lower
        .split(|c: char| !c.is_alphanumeric())
        .any(|w| OTHER.contains(&w) || intents::WEEKDAYS.contains(&w))
    {
        return None;
    }
    let slots = intents::parse_reminder(text).ok()?;
    if let Slots::Reminder {
        when: intents::When::At { .. },
        ..
    } = slots
    {
        if let Some((hour, minute)) = intents::open_day_part(text) {
            return Some(Quick::DayPart("reminder", hour, minute));
        }
    }
    Some(Quick::Handler("reminder", slots))
}

fn media(text: &str, lower: &str) -> Option<Quick> {
    const WORDS: &[&str] = &[
        "play", "pause", "stop", "resume", "unpause", "continue", "skip", "next", "previous",
        "back", "last", "go", "to", "the", "this", "that", "it", "again", "my", "music", "song",
        "track", "media", "playing", "playback", "podcast", "one",
    ];
    // Of something alone ("next", "continue"), the conversation may be meant.
    let alone = !lower.contains(' ') && !["play", "pause", "resume"].contains(&lower);
    (!alone && only(lower, &[WORDS]))
        .then(|| intents::parse_media(text).ok())
        .flatten()
        .map(|s| Quick::Handler("media", s))
}

fn target(name: &str) -> Option<&'static str> {
    Some(match name.replace('-', " ").as_str() {
        "wifi" | "wi fi" => "wifi",
        "bluetooth" | "blue tooth" => "bluetooth",
        "mobile data" | "cellular data" | "cell data" | "cellular" | "data" => "mobile_data",
        "flight mode" | "airplane mode" | "aeroplane mode" => "flight_mode",
        _ => return None,
    })
}

const TARGETS: &str = r"(wi-?\s?fi|blue\s?tooth|mobile data|cellular data|cell data|cellular|data|flight mode|airplane mode|aeroplane mode)";

fn switch(lower: &str) -> Option<Quick> {
    static BEFORE: OnceLock<Regex> = OnceLock::new();
    static AFTER: OnceLock<Regex> = OnceLock::new();
    static ABLE: OnceLock<Regex> = OnceLock::new();
    static ASKED: OnceLock<Regex> = OnceLock::new();
    static PAGE: OnceLock<Regex> = OnceLock::new();
    let toggle = |name: &str, on: bool| {
        Some(Quick::Tool(
            "device.toggle",
            json!({"target": target(name)?, "state": if on { "on" } else { "off" }}),
        ))
    };
    let whole = |pattern: &str| format!("^{pattern}$").replace("TARGET", TARGETS);
    if let Some(c) = re(
        &BEFORE,
        &whole(r"(?:turn|switch|put) (on|off) (?:the |my )?TARGET"),
    )
    .captures(lower)
    {
        return toggle(&c[2], &c[1] == "on");
    }
    if let Some(c) = re(
        &AFTER,
        &whole(r"(?:turn|switch|put) (?:the |my )?TARGET (on|off)"),
    )
    .captures(lower)
    {
        return toggle(&c[1], &c[2] == "on");
    }
    if let Some(c) = re(&ABLE, &whole(r"(enable|disable) (?:the |my )?TARGET")).captures(lower) {
        return toggle(&c[2], &c[1] == "enable");
    }
    if let Some(c) = re(
        &ASKED,
        &whole(r"is (?:the |my )?TARGET (?:switched |turned )?(?:on|off)(?: right now| now)?"),
    )
    .captures(lower)
    {
        return Some(Quick::Tool(
            "device.status",
            json!({"target": target(&c[1])?}),
        ));
    }
    let page = re(
        &PAGE,
        r"^(?:open|show|go to)(?: me)? (?:the |my )?(.+?) settings$",
    )
    .captures(lower)?;
    let page = match page[1].replace('-', "").as_str() {
        "wifi" => "wifi",
        "bluetooth" => "bluetooth",
        "battery" => "battery",
        "display" | "screen" | "brightness" => "display",
        "sound" | "sounds" | "volume" | "ringtone" => "sounds",
        "storage" => "storage",
        "network" | "mobile network" | "mobile data" => "mobile_network",
        "keyboard" => "text_input",
        "location" | "gps" => "location",
        "language" => "language",
        "date" | "time" | "date and time" => "date_time",
        "vpn" => "vpn",
        "hotspot" => "tethering",
        _ => return None,
    };
    Some(Quick::Tool("settings.open", json!({ "page": page })))
}

fn time(lower: &str) -> Option<Quick> {
    match lower {
        "time"
        | "what time is it"
        | "what time is it now"
        | "what's the time"
        | "what is the time"
        | "what's the time now"
        | "what is the time now"
        | "tell me the time" => Some(Quick::Time),
        "what day is it"
        | "what day is it today"
        | "what's the date"
        | "what is the date"
        | "what's the date today"
        | "what is the date today"
        | "what's today's date"
        | "what is today's date"
        | "today's date"
        | "what date is it" => Some(Quick::Date),
        _ => None,
    }
}

/// "What's 15% of 80", "12 times 7", "calculate (3 + 4) / 2".
fn sum(lower: &str) -> Option<Quick> {
    static SUM: OnceLock<Regex> = OnceLock::new();
    static PERCENT: OnceLock<Regex> = OnceLock::new();
    let said = re(
        &SUM,
        r"^(?:what's |what is |whats |how much is |calculate |work out )?((?:[\d.,()\s+*/x×÷%-]|plus|minus|times|multiplied by|divided by|over|percent|per cent|of)+)$",
    )
    .captures(lower)?;
    let words = said[1]
        .replace(',', "")
        .replace("plus", "+")
        .replace("minus", "-")
        .replace("multiplied by", "*")
        .replace("times", "*")
        .replace(['x', '×'], "*")
        .replace("divided by", "/")
        .replace("over", "/")
        .replace('÷', "/")
        .replace("percent", "%")
        .replace("per cent", "%");
    let expression = re(&PERCENT, r"(\d+(?:\.\d+)?)\s*%\s*of\s*")
        .replace_all(&words, "$1 / 100 * ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    // A date or a telephone number is not a sum.
    let spaced =
        expression.contains(['+', '*']) || expression.contains(" - ") || expression.contains(" / ");
    let numbers = expression
        .split(|c: char| !c.is_ascii_digit() && c != '.')
        .filter(|n| !n.is_empty())
        .count();
    (spaced && numbers >= 2 && !expression.contains(['%', 'o', 'f']))
        .then(|| Quick::Tool("math.evaluate", json!({ "expression": expression })))
}

fn news(text: &str) -> Option<Quick> {
    static NEWS: OnceLock<Regex> = OnceLock::new();
    static ONE: OnceLock<Regex> = OnceLock::new();
    if let Some(c) = re(
        &ONE,
        r"(?i)^(?:open|show|read)(?: me)? (?:the )?(?:(?:headline|story|number|article) )?(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|[1-9]|one|two|three|four|five|six|seven|eight|nine)(?: one| headline| story| article)?$",
    )
    .captures(text)
    {
        let word = c[1].to_lowercase();
        let n = [
            ["first", "1", "one"],
            ["second", "2", "two"],
            ["third", "3", "three"],
            ["fourth", "4", "four"],
            ["fifth", "5", "five"],
            ["sixth", "6", "six"],
            ["seventh", "7", "seven"],
            ["eighth", "8", "eight"],
            ["ninth", "9", "nine"],
        ]
        .iter()
        .position(|w| w.contains(&word.as_str()))?;
        return Some(Quick::Headline(n));
    }
    let c = re(
        &NEWS,
        r"(?ix)^
        (?:(?:what's|what\ is|whats|what\ are|show\ me|tell\ me|give\ me|read\ me|read|any|get)\s+)?
        (?:(?:in|on)\s+)? (?:the\s+)? (?:(?:latest|today's|top|current|recent)\s+)*
        (?:news|headlines|news\ headlines)
        (?:\s+(?:today|now|right\ now|this\ morning|tonight))?
        (?:\s+(?:about|on|from|for)\s+(?P<about>.{2,60}?))?
        (?:\s+(?:today|now))?
        $",
    )
    .captures(text)?;
    let about = c.name("about").map(|m| m.as_str().trim().to_owned());
    let general = about.as_deref().is_some_and(|a| {
        ["today", "me", "the day", "this morning"].contains(&a.to_lowercase().as_str())
    });
    Some(Quick::News(about.filter(|_| !general)))
}

fn contact(text: &str) -> Option<Quick> {
    static HAS: OnceLock<Regex> = OnceLock::new();
    static OF: OnceLock<Regex> = OnceLock::new();
    static CALL: OnceLock<Regex> = OnceLock::new();
    const WHAT: &str = r"((?:phone |mobile |cell |telephone )?number|e-?mail(?: address)?)";
    const NOT_NAMES: [&str; 14] = [
        "me", "him", "her", "them", "it", "us", "this", "that", "back", "the", "a", "an", "my",
        "someone",
    ];
    let named = |name: &str| {
        let name = name.trim();
        let first = name.split_whitespace().next()?.to_lowercase();
        (!NOT_NAMES.contains(&first.as_str()) && !name.to_lowercase().contains(" and "))
            .then(|| name.to_owned())
    };
    let asked = |name: &str, what: &str| {
        Some(Quick::Contact {
            name: named(name)?,
            email: what.to_lowercase().contains("mail"),
        })
    };
    if let Some(c) = re(
        &HAS,
        &format!(r"(?i)^(?:what's|what is|whats|show me|show|find|get|give me)?\s*([^,.?!]{{1,40}}?)(?:'s|s')\s+{WHAT}$"),
    )
    .captures(text)
    {
        return asked(&c[1], &c[2]);
    }
    if let Some(c) = re(
        &OF,
        &format!(r"(?i)^(?:(?:what's|what is|show me|find|get|give me)\s+)?(?:the\s+)?{WHAT}\s+(?:of|for)\s+([^,.?!]{{1,40}})$"),
    )
    .captures(text)
    {
        return asked(&c[2], &c[1]);
    }
    let c = re(&CALL, r"(?i)^(?:call|phone|ring|dial)\s+([^,.?!]{1,40})$").captures(text)?;
    named(&c[1]).map(Quick::Call)
}

/// A question for facts, which the phone's own model would make up: who,
/// what, when, where, how many. Not one about the person, Cosgrove, or how
/// to do something, and not one for an opinion or for words to be written.
pub fn asks_fact(text: &str) -> bool {
    static FACT: OnceLock<Regex> = OnceLock::new();
    static NOT: OnceLock<Regex> = OnceLock::new();
    let text = plain(text).to_lowercase();
    re(
        &FACT,
        r"^(?:who|when|where|which|what(?:'s| is| are| was| were| does| did| year| country| language| city)|whats|how (?:many|much|tall|old|far|long|big|high|deep|heavy|large|fast|hot)|is |are |was |were |did |does |tell me about |define )",
    )
    .is_match(&text)
        && text.split_whitespace().count() >= 3
        && !re(
            &NOT,
            r"\b(?:i|i'm|i've|me|my|mine|we|our|us|you|your|you're|should|best way|better|recipe|idea|ideas|poem|joke|this|that)\b",
        )
        .is_match(&text)
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use crate::intents::{MediaAction, When};

    // Saturday 18:42.
    fn quick(text: &str) -> Option<Quick> {
        read(text, &LocalNow::fixed_utc(1_790_966_550))
    }

    #[test]
    fn timers_and_alarms_whole() {
        let timer = |s, l: Option<&str>| {
            Some(Quick::Handler(
                "timer",
                Slots::Timer {
                    seconds: s,
                    label: l.map(str::to_owned),
                },
            ))
        };
        assert_eq!(quick("Set a timer for ten minutes."), timer(600, None));
        assert_eq!(
            quick("Hey Cosgrove, 5 minute timer please"),
            timer(300, None)
        );
        assert_eq!(quick("timer 1h30m"), timer(5400, None));
        assert_eq!(
            quick("can you set a timer for an hour and a half called bread?"),
            timer(5400, Some("bread"))
        );
        let alarm = |hour, minute| {
            Some(Quick::Handler(
                "alarm",
                Slots::Alarm {
                    hour,
                    minute,
                    label: None,
                },
            ))
        };
        assert_eq!(quick("wake me up at 7 am tomorrow"), alarm(7, 0));
        assert_eq!(
            quick("set an alarm for quarter past six in the morning"),
            alarm(6, 15)
        );
        assert_eq!(
            quick("set an alarm for 7:15"),
            Some(Quick::DayPart("alarm", 7, 15))
        );
        for other in [
            "set an alarm for 9 pm tomorrow",
            "set an alarm for 7 am on Monday",
            "set a timer for 10 minutes and text Anna",
            "set a 5 minute timer and a 10 minute timer",
            "timer for the pasta, 10 minutes",
            "how long is left on the timer",
            "is my alarm set",
        ] {
            assert_eq!(quick(other), None, "{other}");
        }
    }

    #[test]
    fn reminders_whole() {
        assert_eq!(
            quick("remind me to call the dentist in 20 minutes"),
            Some(Quick::Handler(
                "reminder",
                Slots::Reminder {
                    what: "call the dentist".into(),
                    when: When::In(1200)
                }
            ))
        );
        assert_eq!(
            quick("remind me to eat at 8"),
            Some(Quick::DayPart("reminder", 8, 0))
        );
        for other in [
            "remind me to call Anna on Friday at 9 am",
            "remind me to eat at 8 pm and text Anna",
            "remind me to stretch every hour",
        ] {
            assert_eq!(quick(other), None, "{other}");
        }
    }

    #[test]
    fn music_and_switches() {
        assert_eq!(
            quick("skip this song"),
            Some(Quick::Handler("media", Slots::Media(MediaAction::Next)))
        );
        assert_eq!(
            quick("Pause."),
            Some(Quick::Handler("media", Slots::Media(MediaAction::Pause)))
        );
        assert_eq!(quick("continue"), None);
        assert_eq!(quick("play some jazz"), None);
        let toggle = |t: &str, s: &str| {
            Some(Quick::Tool(
                "device.toggle",
                json!({"target": t, "state": s}),
            ))
        };
        assert_eq!(quick("turn off the Wi-Fi"), toggle("wifi", "off"));
        assert_eq!(quick("Turn Bluetooth on please"), toggle("bluetooth", "on"));
        assert_eq!(quick("enable airplane mode"), toggle("flight_mode", "on"));
        assert_eq!(
            quick("is mobile data on?"),
            Some(Quick::Tool(
                "device.status",
                json!({"target": "mobile_data"})
            ))
        );
        assert_eq!(
            quick("open Wi-Fi settings"),
            Some(Quick::Tool("settings.open", json!({"page": "wifi"})))
        );
        assert_eq!(quick("turn off wifi and bluetooth"), None);
        assert_eq!(quick("turn off the lights"), None);
    }

    #[test]
    fn times_and_sums() {
        assert_eq!(quick("What time is it?"), Some(Quick::Time));
        assert_eq!(quick("what's today's date"), Some(Quick::Date));
        assert_eq!(quick("what time is it in Tokyo"), None);
        let sum = |e: &str| Some(Quick::Tool("math.evaluate", json!({ "expression": e })));
        assert_eq!(quick("What's 15% of 80?"), sum("15 / 100 * 80"));
        assert_eq!(quick("12 times 7"), sum("12 * 7"));
        assert_eq!(quick("calculate (3 + 4) / 2"), sum("(3 + 4) / 2"));
        assert_eq!(quick("1,200 divided by 4"), sum("1200 / 4"));
        for other in [
            "what is 911",
            "555-0123",
            "12/25/2026",
            "what's 5% off",
            "over",
        ] {
            assert_eq!(quick(other), None, "{other}");
        }
    }

    #[test]
    fn news_and_people() {
        assert_eq!(quick("What's in the news?"), Some(Quick::News(None)));
        assert_eq!(quick("latest news"), Some(Quick::News(None)));
        assert_eq!(quick("Today's headlines"), Some(Quick::News(None)));
        assert_eq!(
            quick("news about Ukraine"),
            Some(Quick::News(Some("Ukraine".into())))
        );
        assert_eq!(quick("open the second one"), Some(Quick::Headline(1)));
        assert_eq!(quick("open number nine"), Some(Quick::Headline(8)));
        let contact = |n: &str, email| {
            Some(Quick::Contact {
                name: n.into(),
                email,
            })
        };
        assert_eq!(quick("What's Anna's phone number?"), contact("Anna", false));
        assert_eq!(
            quick("Anna Virtanen\u{2019}s email"),
            contact("Anna Virtanen", true)
        );
        assert_eq!(quick("number for James"), contact("James", false));
        assert_eq!(quick("call Anna"), Some(Quick::Call("Anna".into())));
        for other in [
            "call me a taxi",
            "what's my number",
            "call Anna and tell her I'm late",
            "how do I read the news on this phone",
        ] {
            assert_eq!(quick(other), None, "{other}");
        }
    }

    #[test]
    fn facts_are_told_from_talk() {
        for fact in [
            "How tall is the Eiffel Tower?",
            "Who wrote Dracula",
            "what is the capital of Japan",
            "When did the Titanic sink?",
        ] {
            assert!(asks_fact(fact), "{fact}");
        }
        for talk in [
            "What should I cook tonight?",
            "who are you",
            "Write a poem about the sea",
            "Where is my phone",
            "how are you",
            "what is a good idea for a present",
        ] {
            assert!(!asks_fact(talk), "{talk}");
        }
    }
}
