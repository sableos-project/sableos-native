//! Synced `CalDAV` events in `dav-events.db`, kept per account, collection
//! and resource, and served read-only as the Calendar app's event rows.

use std::collections::{HashMap, HashSet};
use std::path::Path;

use rusqlite::{params, Connection};
use zbus::Variant as Value;

use crate::accounts::{Account, OFF};

#[derive(Default, Debug, PartialEq, Eq)]
pub struct Event {
    pub uid: String,
    pub recurrence_id: String,
    pub summary: String,
    pub description: String,
    pub location: String,
    pub start_ms: i64,
    pub end_ms: i64,
    pub all_day: bool,
    /// The `DTSTART`, `RRULE`, `RDATE` and `EXDATE` lines of one that repeats.
    pub rule: String,
    /// The start of the occurrence this one stands in for, if it does.
    pub replaces_ms: Option<i64>,
}

/// A calendar resource, the unit a server adds, changes and deletes.
#[derive(Debug, PartialEq, Eq)]
pub struct Resource {
    pub href: String,
    pub events: Vec<Event>,
}

/// What one sync of a collection found.
#[derive(Default)]
pub struct Change {
    pub resources: Vec<Resource>,
    /// Resources the server says are gone.
    pub deleted: Vec<String>,
    /// Resources that could not be read: their last copy stays.
    pub kept: Vec<String>,
    /// A sync from no token: the server listed every resource, so any other
    /// stored resource is gone.
    pub full: bool,
}

fn zone(tzid: Option<&str>) -> Option<tz::TimeZone> {
    tzid.and_then(|id| tz::TimeZone::from_posix_tz(id).ok())
        .or_else(|| tz::TimeZone::local().ok())
}

/// `YYYYMMDD` (`VALUE=DATE`, midnight UTC) or `YYYYMMDDTHHMMSS`, UTC with
/// `Z`, else in `tzid` or local time.
fn ical_ms(value: &str, date_only: bool, tzid: Option<&str>) -> Option<i64> {
    let n = |range: std::ops::Range<usize>| value.get(range)?.parse::<u8>().ok();
    let year: i32 = value.get(0..4)?.parse().ok()?;
    let (month, day) = (n(4..6)?, n(6..8)?);
    let (hour, minute, second) = if date_only {
        (0, 0, 0)
    } else {
        if value.get(8..9) != Some("T") {
            return None;
        }
        (n(9..11)?, n(11..13)?, n(13..15)?)
    };
    let unix = tz::UtcDateTime::new(year, month, day, hour, minute, second, 0)
        .ok()?
        .unix_time();
    let offset = if date_only || value.ends_with('Z') {
        0
    } else {
        i64::from(zone(tzid)?.find_local_time_type(unix).ok()?.ut_offset())
    };
    Some((unix - offset) * 1000)
}

/// The days before today and after it that a repeating event is written out
/// for, and that Google is asked for.
pub const PAST: i64 = 60;
pub const AHEAD: i64 = 400;
const DAY_MS: i64 = 86_400_000;

/// One of `rule`'s lines. A zone by a name of the server's own is taken for
/// the phone's, as `ical_ms` does.
fn rule_line(name: &str, value: &str, date_only: bool, tzid: Option<&str>) -> String {
    if name == "RRULE" {
        // An `UNTIL` that is a day is all of that day.
        let parts: Vec<String> = value
            .split(';')
            .map(|part| match part.strip_prefix("UNTIL=") {
                Some(day) if day.len() == 8 => format!("UNTIL={day}T235959Z"),
                _ => part.to_owned(),
            })
            .collect();
        return format!("RRULE:{}\n", parts.join(";"));
    }
    let zone = tzid
        .filter(|id| id.parse::<chrono_tz::Tz>().is_ok())
        .map_or_default(|id| format!(";TZID={id}"));
    match (date_only, zone.is_empty()) {
        // Midnight UTC, as an all-day event is kept.
        (true, _) => {
            let days: Vec<String> = value.split(',').map(|d| format!("{d}T000000Z")).collect();
            format!("{name}:{}\n", days.join(","))
        }
        (false, true) => format!("{name}:{value}\n"),
        (false, false) if value.ends_with('Z') => format!("{name}:{value}\n"),
        (false, false) => format!("{name}{zone}:{value}\n"),
    }
}

/// When a repeating event starts, from `from` to `to`.
fn starts(rule: &str, from: i64, to: i64) -> Option<Vec<i64>> {
    let at =
        |ms| chrono::DateTime::from_timestamp_millis(ms).map(|t| t.with_timezone(&rrule::Tz::UTC));
    let set: rrule::RRuleSet = rule.trim_end().parse().ok()?;
    let found = set.after(at(from)?).before(at(to)?).all(2000);
    Some(
        found
            .dates
            .iter()
            .map(chrono::DateTime::timestamp_millis)
            .collect(),
    )
}

impl Event {
    /// `None` without a `UID` or a readable `DTSTART`.
    pub fn from_ical(event: &ical::parser::ical::component::IcalEvent) -> Option<Self> {
        let mut e = Self::default();
        let (mut start, mut end) = (None, None);
        let (mut first, mut rule) = (String::new(), String::new());
        for p in &event.properties {
            let value = p.value.as_deref().unwrap_or_default().trim();
            let param = |name: &str| {
                p.params
                    .iter()
                    .flatten()
                    .find(|(k, _)| k.eq_ignore_ascii_case(name))
                    .and_then(|(_, v)| v.first())
                    .map(String::as_str)
            };
            let date_only = param("VALUE").is_some_and(|v| v.eq_ignore_ascii_case("DATE"));
            let name = p.name.to_ascii_uppercase();
            match name.as_str() {
                "UID" => value.clone_into(&mut e.uid),
                "RECURRENCE-ID" => {
                    value.clone_into(&mut e.recurrence_id);
                    e.replaces_ms = ical_ms(value, date_only, param("TZID"));
                }
                "SUMMARY" => value.clone_into(&mut e.summary),
                "DESCRIPTION" => value.clone_into(&mut e.description),
                "LOCATION" => value.clone_into(&mut e.location),
                "DTSTART" => {
                    start = Some(ical_ms(value, date_only, param("TZID"))?);
                    e.all_day = date_only;
                    first = rule_line("DTSTART", value, date_only, param("TZID"));
                }
                "DTEND" => end = ical_ms(value, date_only, param("TZID")),
                "RRULE" | "EXDATE" | "RDATE" => {
                    rule += &rule_line(&name, value, date_only, param("TZID"));
                }
                _ => {}
            }
        }
        e.start_ms = start?;
        e.end_ms = end
            .filter(|end| *end >= e.start_ms)
            .unwrap_or(e.start_ms + if e.all_day { 86_400_000 } else { 0 });
        if e.recurrence_id.is_empty() && rule.contains("RRULE:") {
            e.rule = first + &rule;
        }
        (!e.uid.is_empty()).then_some(e)
    }

    /// The row the Calendar app shows for the event as it starts at `start`,
    /// its date and times in `zone`.
    fn row(
        &self,
        account: &Account,
        collection: &str,
        zone: &tz::TimeZone,
        start: i64,
    ) -> Value<'static> {
        let at = |ms: i64| {
            let zone = if self.all_day {
                tz::TimeZone::utc()
            } else {
                zone.clone()
            };
            tz::DateTime::from_timespec(ms.div_euclid(1000), 0, zone.as_ref()).map_or_default(|t| {
                (
                    format!("{:04}-{:02}-{:02}", t.year(), t.month(), t.month_day()),
                    format!("{:02}:{:02}", t.hour(), t.minute()),
                )
            })
        };
        let (date, time) = at(start);
        let (end_date, end_time) = at(start + self.end_ms - self.start_ms);
        let id = format!(
            "dav:{}",
            if self.rule.is_empty() {
                serde_json::json!([account.id, collection, self.uid, self.recurrence_id])
            } else {
                serde_json::json!([account.id, collection, self.uid, start])
            }
        );
        Value::from(HashMap::from([
            ("id", Value::from(id)),
            ("source", Value::from("caldav")),
            ("accountId", Value::from(account.id.clone())),
            ("accountLabel", Value::from(account.display_name.clone())),
            ("title", Value::from(self.summary.clone())),
            ("description", Value::from(self.description.clone())),
            ("location", Value::from(self.location.clone())),
            ("date", Value::from(date)),
            ("time", Value::from(time)),
            ("endDate", Value::from(end_date)),
            ("endTime", Value::from(end_time)),
            ("allDay", Value::from(self.all_day)),
            // Each occurrence is a row of its own.
            ("recurring", Value::from("none")),
            ("calendar", Value::from(account.calendar_name(collection))),
            ("space", Value::from(account.space(collection).to_owned())),
            ("reminder", Value::from(-1i32)),
            ("readOnly", Value::from(true)),
        ]))
    }
}

/// `dav-events.db`.
pub struct Events(Connection);

impl Events {
    pub fn open(path: &Path) -> rusqlite::Result<Self> {
        let db = Connection::open(path)?;
        // `events` was keyed by UID alone and had no resource to delete by.
        // Sync tokens live in memory, so the first sync refills the new table.
        db.execute_batch(
            "PRAGMA journal_mode = WAL;
             DROP TABLE IF EXISTS events;
             DROP TABLE IF EXISTS calendar_events;
             CREATE TABLE IF NOT EXISTS synced_events (account_id TEXT NOT NULL,
                 collection TEXT NOT NULL, href TEXT NOT NULL, uid TEXT NOT NULL,
                 recurrence_id TEXT NOT NULL, summary TEXT NOT NULL, description TEXT NOT NULL,
                 location TEXT NOT NULL, start_ms INTEGER NOT NULL, end_ms INTEGER NOT NULL,
                 all_day INTEGER NOT NULL, rule TEXT NOT NULL, replaces_ms INTEGER,
                 PRIMARY KEY (account_id, collection, href, uid, recurrence_id));
             CREATE INDEX IF NOT EXISTS idx_synced_events_start ON synced_events(start_ms);",
        )?;
        Ok(Self(db))
    }

    /// Stores one sync of `collection`, in one transaction.
    pub fn apply(
        &mut self,
        account: &str,
        collection: &str,
        change: &Change,
    ) -> rusqlite::Result<()> {
        let tx = self.0.transaction()?;
        let drop_href = |href: &str| {
            tx.execute(
                "DELETE FROM synced_events WHERE account_id = ?1 AND collection = ?2 AND href = ?3",
                params![account, collection, href],
            )
        };
        if change.full {
            let stored: Vec<String> = tx
                .prepare("SELECT DISTINCT href FROM synced_events WHERE account_id = ?1 AND collection = ?2")?
                .query_map(params![account, collection], |row| row.get(0))?
                .collect::<rusqlite::Result<_>>()?;
            for href in stored.iter().filter(|h| !change.kept.contains(h)) {
                drop_href(href)?;
            }
        }
        for href in change
            .deleted
            .iter()
            .chain(change.resources.iter().map(|r| &r.href))
        {
            drop_href(href)?;
        }
        for resource in &change.resources {
            for e in &resource.events {
                tx.execute(
                    "INSERT OR REPLACE INTO synced_events VALUES
                     (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
                    params![
                        account,
                        collection,
                        resource.href,
                        e.uid,
                        e.recurrence_id,
                        e.summary,
                        e.description,
                        e.location,
                        e.start_ms,
                        e.end_ms,
                        e.all_day,
                        e.rule,
                        e.replaces_ms
                    ],
                )?;
            }
        }
        tx.commit()
    }

    /// Drops a removed account's events.
    pub fn forget(&self, account: &str) -> rusqlite::Result<usize> {
        self.0.execute(
            "DELETE FROM synced_events WHERE account_id = ?1",
            params![account],
        )
    }

    /// The events of `accounts`' enabled calendars, those that repeat on each
    /// of their days around `now`.
    pub fn list(&self, accounts: &[Account], now: i64) -> rusqlite::Result<Vec<Value<'static>>> {
        let zone = tz::TimeZone::local().unwrap_or_else(|_| tz::TimeZone::utc());
        let mut query = self.0.prepare(
            "SELECT account_id, collection, uid, recurrence_id, summary, description, location,
                 start_ms, end_ms, all_day, rule, replaces_ms
             FROM synced_events ORDER BY start_ms",
        )?;
        let rows = query.query_map([], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, String>(1)?,
                Event {
                    uid: row.get(2)?,
                    recurrence_id: row.get(3)?,
                    summary: row.get(4)?,
                    description: row.get(5)?,
                    location: row.get(6)?,
                    start_ms: row.get(7)?,
                    end_ms: row.get(8)?,
                    all_day: row.get(9)?,
                    rule: row.get(10)?,
                    replaces_ms: row.get(11)?,
                },
            ))
        })?;
        let rows = rows.collect::<rusqlite::Result<Vec<_>>>()?;
        let replaced: HashSet<(&str, &str, &str, i64)> = rows
            .iter()
            .filter_map(|(id, collection, e)| {
                Some((
                    id.as_str(),
                    collection.as_str(),
                    e.uid.as_str(),
                    e.replaces_ms?,
                ))
            })
            .collect();
        let mut events = Vec::new();
        for (id, collection, event) in &rows {
            let Some(account) = accounts.iter().find(|a| {
                a.enabled
                    && a.id == *id
                    && a.collections_calendar.contains(collection)
                    && a.space(collection) != OFF
            }) else {
                continue;
            };
            let days = (now - PAST * DAY_MS, now + AHEAD * DAY_MS);
            let starts = if event.rule.is_empty() {
                None
            } else {
                starts(&event.rule, days.0, days.1)
            };
            // A rule that cannot be read shows its first day.
            for start in starts.unwrap_or_else(|| vec![event.start_ms]) {
                if !replaced.contains(&(id, collection, &event.uid, start)) {
                    events.push((start, event.row(account, collection, &zone, start)));
                }
            }
        }
        events.sort_by_key(|(start, _)| *start);
        Ok(events.into_iter().map(|(_, row)| row).collect())
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use std::io::BufReader;

    use super::*;

    fn parse(ics: &str) -> Vec<Option<Event>> {
        let calendar = ical::IcalParser::new(BufReader::new(ics.as_bytes()))
            .next()
            .unwrap()
            .unwrap();
        calendar.events.iter().map(Event::from_ical).collect()
    }

    fn vevent(body: &str) -> String {
        format!("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\n{body}END:VEVENT\r\nEND:VCALENDAR\r\n")
    }

    fn event(uid: &str, start_ms: i64) -> Event {
        Event {
            uid: uid.to_owned(),
            start_ms,
            end_ms: start_ms,
            ..Event::default()
        }
    }

    fn account(id: &str, collection: &str) -> Account {
        Account {
            id: id.to_owned(),
            display_name: "Work".to_owned(),
            enabled: true,
            collections_calendar: vec![collection.to_owned()],
            ..Account::default()
        }
    }

    fn field(row: &Value<'_>, key: &str) -> String {
        let Value::Dict(dict) = row else {
            unreachable!("a row is a dict")
        };
        let value: Value<'_> = dict.get(&key).unwrap().unwrap();
        match value {
            Value::Str(s) => s.to_string(),
            Value::Bool(b) => b.to_string(),
            other => format!("{other:?}"),
        }
    }

    #[test]
    fn an_event_is_read() {
        let ics = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:e1\r\nSUMMARY:Standup\r\nDTSTART:20261020T100000Z\r\nDTEND:20261020T101500Z\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nUID:e2\r\nDTSTART;VALUE=DATE:20261021\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        let events = parse(ics);
        let first = events[0].as_ref().unwrap();
        assert_eq!(
            (first.summary.as_str(), first.start_ms, first.end_ms),
            ("Standup", 1_792_490_400_000, 1_792_491_300_000)
        );
        let second = events[1].as_ref().unwrap();
        assert_eq!(
            (second.start_ms, second.end_ms, second.all_day),
            (1_792_540_800_000, 1_792_627_200_000, true)
        );
    }

    #[test]
    fn a_tzid_start_is_in_its_zone() {
        let e = parse(&vevent(
            "UID:t\r\nDTSTART;TZID=America/New_York:20261020T090000\r\n",
        ));
        assert_eq!(e[0].as_ref().unwrap().start_ms, 1_792_501_200_000);
    }

    #[test]
    fn an_event_without_uid_or_start_is_not_read() {
        assert_eq!(parse(&vevent("DTSTART:20261020T100000Z\r\n"))[0], None);
        assert_eq!(parse(&vevent("UID:x\r\nDTSTART:garbage\r\n"))[0], None);
        assert_eq!(parse(&vevent("UID:x\r\n"))[0], None);
    }

    /// The days and times a calendar shows, seen from 24 October 2026.
    fn shown(ics: &str) -> Vec<String> {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Events::open(&dir.path().join("dav-events.db")).unwrap();
        let change = Change {
            resources: vec![Resource {
                href: "/1.ics".to_owned(),
                events: parse(ics).into_iter().flatten().collect(),
            }],
            full: true,
            ..Change::default()
        };
        store.apply("a", "cal", &change).unwrap();
        let rows = store
            .list(&[account("a", "cal")], 1_792_800_000_000)
            .unwrap();
        rows.iter()
            .map(|r| format!("{} {}", field(r, "date"), field(r, "title")))
            .collect()
    }

    #[test]
    fn a_rule_is_shown_on_each_of_its_days() {
        // Monday and Wednesday, as Google and Apple write every weekly event.
        let days = shown(&vevent(
            "UID:r\r\nSUMMARY:Gym\r\nDTSTART:20261019T100000Z\r\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE;COUNT=5\r\nEXDATE:20261026T100000Z\r\n",
        ));
        assert_eq!(
            days,
            [
                "2026-10-19 Gym",
                "2026-10-21 Gym",
                "2026-10-28 Gym",
                "2026-11-02 Gym"
            ]
        );
        let monthly = shown(&vevent(
            "UID:m\r\nSUMMARY:Rent\r\nDTSTART;VALUE=DATE:20260901\r\nRRULE:FREQ=MONTHLY;UNTIL=20261201\r\n",
        ));
        assert_eq!(
            monthly,
            [
                "2026-09-01 Rent",
                "2026-10-01 Rent",
                "2026-11-01 Rent",
                "2026-12-01 Rent"
            ]
        );
    }

    #[test]
    fn a_rule_keeps_its_hour_when_the_clocks_change() {
        let e = parse(&vevent(
            "UID:t\r\nDTSTART;TZID=America/New_York:20261026T090000\r\nRRULE:FREQ=WEEKLY;COUNT=2\r\n",
        ));
        let rule = &e[0].as_ref().unwrap().rule;
        let from = 1_792_800_000_000;
        // 13:00 UTC in October, 14:00 in November.
        assert_eq!(
            starts(rule, from, from + 30 * DAY_MS).unwrap(),
            [1_793_019_600_000, 1_793_628_000_000]
        );
    }

    #[test]
    fn a_moved_occurrence_stands_in_for_its_own() {
        let days = shown(
            "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:s\r\nSUMMARY:Standup\r\nDTSTART:20261020T100000Z\r\nRRULE:FREQ=DAILY;COUNT=3\r\nEND:VEVENT\r\nBEGIN:VEVENT\r\nUID:s\r\nSUMMARY:Late standup\r\nRECURRENCE-ID:20261021T100000Z\r\nDTSTART:20261021T150000Z\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n",
        );
        assert_eq!(
            days,
            [
                "2026-10-20 Standup",
                "2026-10-21 Late standup",
                "2026-10-22 Standup"
            ]
        );
    }

    #[test]
    fn a_sync_replaces_deletes_and_keeps_by_resource() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Events::open(&dir.path().join("dav-events.db")).unwrap();
        let accounts = [account("a", "cal")];
        let resource = |href: &str, uid: &str| Resource {
            href: href.to_owned(),
            events: vec![event(uid, 1_792_490_400_000)],
        };
        let titles = |store: &Events| {
            store
                .list(&accounts, 1_792_490_400_000)
                .unwrap()
                .iter()
                .map(|r| field(r, "id"))
                .collect::<Vec<_>>()
        };
        let first = Change {
            resources: vec![
                resource("/1.ics", "one"),
                resource("/2.ics", "two"),
                resource("/3.ics", "three"),
            ],
            full: true,
            ..Change::default()
        };
        store.apply("a", "cal", &first).unwrap();
        assert_eq!(titles(&store).len(), 3);

        // The server deleted /1.ics.
        let gone = Change {
            deleted: vec!["/1.ics".to_owned()],
            ..Change::default()
        };
        store.apply("a", "cal", &gone).unwrap();
        assert!(!titles(&store).iter().any(|id| id.contains("\"one\"")));

        // An empty calendar, synced from scratch, empties the store.
        store
            .apply(
                "a",
                "cal",
                &Change {
                    full: true,
                    ..Change::default()
                },
            )
            .unwrap();
        assert_eq!(titles(&store), Vec::<String>::new());

        // A full resync lists /3.ics and cannot read /2.ics: /2.ics keeps its
        // last copy, and /1.ics, unlisted, goes.
        store.apply("a", "cal", &first).unwrap();
        let partial = Change {
            resources: vec![resource("/3.ics", "three")],
            kept: vec!["/2.ics".to_owned()],
            full: true,
            ..Change::default()
        };
        store.apply("a", "cal", &partial).unwrap();
        let ids = titles(&store);
        assert_eq!(ids.len(), 2);
        assert!(ids.iter().any(|id| id.contains("\"two\"")));
        assert!(ids.iter().any(|id| id.contains("\"three\"")));

        store.forget("a").unwrap();
        assert_eq!(titles(&store), Vec::<String>::new());
    }

    #[test]
    fn only_enabled_accounts_current_calendars_list() {
        let dir = tempfile::tempdir().unwrap();
        let mut store = Events::open(&dir.path().join("dav-events.db")).unwrap();
        let change = Change {
            resources: vec![Resource {
                href: "/1.ics".to_owned(),
                events: vec![Event {
                    summary: "Standup".to_owned(),
                    ..event("one", 1_792_490_400_000)
                }],
            }],
            full: true,
            ..Change::default()
        };
        store.apply("a", "cal", &change).unwrap();
        let rows = store.list(&[account("a", "cal")], 0).unwrap();
        assert_eq!(field(&rows[0], "title"), "Standup");
        assert_eq!(field(&rows[0], "source"), "caldav");
        assert_eq!(field(&rows[0], "readOnly"), "true");
        assert_eq!(field(&rows[0], "accountLabel"), "Work");
        assert_eq!(field(&rows[0], "space"), "personal");
        let mut marked = account("a", "cal");
        marked.spaces.insert("cal".to_owned(), "work".to_owned());
        let rows = store.list(std::slice::from_ref(&marked), 0).unwrap();
        assert_eq!(field(&rows[0], "space"), "work");
        marked.spaces.insert("cal".to_owned(), OFF.to_owned());
        assert_eq!(store.list(&[marked], 0).unwrap().len(), 0);
        assert_eq!(store.list(&[account("a", "other")], 0).unwrap().len(), 0);
        let disabled = Account {
            enabled: false,
            ..account("a", "cal")
        };
        assert_eq!(store.list(&[disabled], 0).unwrap().len(), 0);
    }
}
