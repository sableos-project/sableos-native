//! What the person's day has beside the events they typed in: the synced
//! calendars' events, from marathon-davd, and `SableOS`'s tasks that are due.

use serde_json::Value as Json;
use zbus::OwnedVariant;

use super::marathon::{call, day_start, hhmm, json, str_field};
use super::CalendarEvent;
use crate::localtime::{self, LocalNow};

/// Both, overlapping `[from, to)`. What cannot be read is left out: the
/// typed events are still an answer.
pub async fn more(session: &zbus::Connection, from: i64, to: i64) -> Vec<CalendarEvent> {
    let rows: Vec<OwnedVariant> = call(session, "CalendarEvents", "ListEvents", &())
        .await
        .unwrap_or_else(|e| {
            log::info!("synced calendars: {e}");
            Vec::new()
        });
    let rows: Vec<Json> = rows.iter().map(|r| json(r)).collect();
    let mut all = synced(&rows, from, to, localtime::at);
    if all.iter().any(|e| e.work) && work_paused(session).await {
        all.retain(|e| !e.work);
    }
    let tasks = crate::privilege::home()
        .and_then(|h| std::fs::read_to_string(h.join(".local/share/sable/tasks.json")).ok())
        .and_then(|text| serde_json::from_str(&text).ok())
        .unwrap_or(Json::Null);
    all.extend(due(&tasks, from, to, localtime::at));
    all
}

/// The person has a Work space, and it is off.
async fn work_paused(session: &zbus::Connection) -> bool {
    let state = session
        .call_method(
            Some("org.sableos.Work"),
            "/org/sableos/Work",
            Some("org.sableos.Work1"),
            "State",
            &(),
        )
        .await
        .and_then(|reply| reply.body().deserialize::<String>());
    let Ok(state) = state else { return false };
    let state: Json = serde_json::from_str(&state).unwrap_or(Json::Null);
    state["made"] == true && state["on"] == false
}

/// `date` (`yyyy-MM-dd`) at `time` (`HH:mm`, else midnight).
fn moment(date: &str, time: Option<&str>, reference: &LocalNow) -> Option<i64> {
    let mut parts = date.split('-').map(str::parse::<u32>);
    let (year, month, day) = (
        parts.next()?.ok()?,
        parts.next()?.ok()?,
        parts.next()?.ok()?,
    );
    let midnight = day_start(i32::try_from(year).ok()?, month, day, reference);
    let Some((hour, minute)) = time.and_then(hhmm) else {
        return Some(midnight);
    };
    // Whole days from the reference's own, so that a day the clocks change
    // on keeps its hours.
    let days = (midnight - reference.midnight() + 43_200).div_euclid(86_400);
    Some(reference.local_time(days, hour, minute))
}

fn synced(rows: &[Json], from: i64, to: i64, at: fn(i64) -> LocalNow) -> Vec<CalendarEvent> {
    let reference = at(from);
    rows.iter()
        .filter_map(|row| {
            let all_day = row["allDay"] == true;
            let time = |key| (!all_day).then_some(str_field(row, key));
            let start = moment(str_field(row, "date"), time("time"), &reference)?;
            let end = moment(str_field(row, "endDate"), time("endTime"), &reference)
                .unwrap_or(start)
                .max(start);
            // One without a length is still at its time.
            (start < to && end.max(start + 1) > from).then(|| CalendarEvent {
                title: str_field(row, "title").to_owned(),
                start,
                end,
                all_day,
                location: Some(str_field(row, "location").to_owned()).filter(|l| !l.is_empty()),
                work: str_field(row, "space") == "work",
                task: false,
            })
        })
        .collect()
}

/// The tasks not done that are due: on a day, or at a time of it.
fn due(tasks: &Json, from: i64, to: i64, at: fn(i64) -> LocalNow) -> Vec<CalendarEvent> {
    let reference = at(from);
    let list = tasks["tasks"].as_array().map_or(&[][..], Vec::as_slice);
    list.iter()
        .filter(|t| t["done"].is_null())
        .filter_map(|t| {
            let time = t["time"].as_str().map(|t| t.get(..5).unwrap_or(t));
            let start = moment(str_field(t, "due"), time, &reference)?;
            let all_day = time.is_none();
            // One for today is still due once its day has begun.
            let end = if all_day { start + 86_400 } else { start };
            (start < to && end.max(start + 1) > from).then(|| CalendarEvent {
                title: str_field(t, "title").to_owned(),
                start,
                end,
                all_day,
                task: true,
                ..CalendarEvent::default()
            })
        })
        .collect()
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use serde_json::json;

    use super::*;

    /// 2 October 2026, 15:42:30 UTC.
    const NOW: i64 = 1_790_955_750;

    fn at(epoch: i64) -> LocalNow {
        LocalNow::fixed_utc(epoch)
    }

    #[test]
    fn synced_events_keep_their_days_and_their_space() {
        let rows = [
            json!({"title": "Standup", "date": "2026-10-03", "time": "09:00", "endDate": "2026-10-03",
                   "endTime": "09:15", "allDay": false, "space": "work", "location": "Room 4"}),
            json!({"title": "Holiday", "date": "2026-10-01", "time": "00:00", "endDate": "2026-10-05",
                   "endTime": "00:00", "allDay": true, "space": "personal", "location": ""}),
            json!({"title": "Over", "date": "2026-10-02", "time": "08:00", "endDate": "2026-10-02",
                   "endTime": "09:00", "allDay": false, "space": "personal"}),
        ];
        let found = synced(&rows, NOW, NOW + 86_400, at);
        let titles: Vec<_> = found.iter().map(|e| (e.title.as_str(), e.work)).collect();
        assert_eq!(titles, [("Standup", true), ("Holiday", false)]);
        assert_eq!(at(found[0].start).hhmm(), "09:00");
        assert_eq!(found[0].end - found[0].start, 900);
        assert_eq!(found[1].end - found[1].start, 4 * 86_400);
    }

    #[test]
    fn tasks_are_due_on_their_day_or_at_their_time() {
        let tasks = json!({"tasks": [
            {"id": 1, "title": "Call mum", "due": "2026-10-03", "time": "18:00:00", "done": null},
            {"id": 2, "title": "Water plants", "due": "2026-10-02", "time": null, "done": null},
            {"id": 3, "title": "Done", "due": "2026-10-03", "time": null, "done": 5},
            {"id": 4, "title": "Some day", "due": null, "time": null, "done": null},
        ]});
        let found = due(&tasks, NOW, NOW + 2 * 86_400, at);
        let titles: Vec<_> = found
            .iter()
            .map(|e| (e.title.as_str(), e.all_day))
            .collect();
        assert_eq!(titles, [("Call mum", false), ("Water plants", true)]);
        assert_eq!(at(found[0].start).hhmm(), "18:00");
        assert_eq!(due(&Json::Null, NOW, NOW + 86_400, at), []);
    }
}
