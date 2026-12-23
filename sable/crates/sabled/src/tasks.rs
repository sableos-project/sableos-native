//! `org.sableos.Tasks`: the to-do list, and its reminders. A task that has a
//! time reminds then; one that repeats comes back when it is ticked.

use jiff::civil::{Date, Time, Weekday};
use jiff::tz::TimeZone;
use jiff::{ToSpan as _, Zoned};
use marathon_rt::daemon::Shared;
use serde::{Deserialize, Serialize};
use zbus::{fdo, interface};

use crate::service::{self, failed};
use crate::{notify, Fault};

const FILE: &str = "tasks.json";
const REMINDED: &str = "tasks-reminded.json";
/// Ticked tasks kept, the newest.
const KEPT: usize = 200;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
enum Repeat {
    #[default]
    None,
    Daily,
    Weekdays,
    Weekly,
    Monthly,
    Yearly,
}

impl Repeat {
    /// The first date after `date` and not before `today`.
    fn next(self, date: Date, today: Date) -> Option<Date> {
        let mut n = 0;
        loop {
            n += 1;
            let next = match self {
                Self::None => return None,
                Self::Daily | Self::Weekdays => date.checked_add(n.days()).ok()?,
                Self::Weekly => date.checked_add(n.weeks()).ok()?,
                // From the first date, so the 31st comes back after June.
                Self::Monthly => date.checked_add(n.months()).ok()?,
                Self::Yearly => date.checked_add(n.years()).ok()?,
            };
            let weekend = matches!(next.weekday(), Weekday::Saturday | Weekday::Sunday);
            if next >= today && !(self == Self::Weekdays && weekend) {
                return Some(next);
            }
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
struct Task {
    id: u64,
    title: String,
    note: String,
    due: Option<Date>,
    /// With a time, it reminds.
    time: Option<Time>,
    repeat: Repeat,
    important: bool,
    /// When it was ticked, in seconds since the epoch.
    done: Option<i64>,
}

impl Task {
    fn at(&self, zone: &TimeZone) -> Option<i64> {
        let moment = self.due?.to_datetime(self.time?);
        Some(zone.to_zoned(moment).ok()?.timestamp().as_second())
    }
}

#[derive(Debug, Default, Serialize, Deserialize)]
#[serde(default)]
struct List {
    next: u64,
    tasks: Vec<Task>,
}

impl List {
    /// Adds a task, or replaces the one of its id. Its id.
    fn put(&mut self, mut task: Task) -> Result<u64, &'static str> {
        task.title = task.title.trim().to_owned();
        if task.title.is_empty() {
            return Err("a task needs a title");
        }
        if task.due.is_none() {
            task.time = None;
            task.repeat = Repeat::None;
        }
        if let Some(old) = self.tasks.iter_mut().find(|t| t.id == task.id) {
            *old = task;
            return Ok(old.id);
        }
        self.next = self
            .next
            .max(self.tasks.iter().map(|t| t.id).max().unwrap_or(0))
            + 1;
        task.id = self.next;
        self.tasks.push(task);
        Ok(self.next)
    }

    /// Ticks or unticks a task. Ticking one that repeats leaves the ticked
    /// day behind and moves the task on.
    fn tick(&mut self, id: u64, done: bool, now: &Zoned) -> bool {
        let Some(task) = self.tasks.iter_mut().find(|t| t.id == id) else {
            return false;
        };
        if !done {
            task.done = None;
            return true;
        }
        let ticked = Some(now.timestamp().as_second());
        let next = task.due.and_then(|d| task.repeat.next(d, now.date()));
        if let Some(next) = next {
            let past = Task {
                id: 0,
                repeat: Repeat::None,
                done: ticked,
                ..task.clone()
            };
            task.due = Some(next);
            self.next += 1;
            self.tasks.push(Task {
                id: self.next,
                ..past
            });
        } else {
            task.done = ticked;
        }
        let mut old: Vec<i64> = self.tasks.iter().filter_map(|t| t.done).collect();
        if old.len() > KEPT {
            old.sort_unstable();
            let from = old[old.len() - KEPT];
            self.tasks.retain(|t| t.done.is_none_or(|d| d >= from));
        }
        true
    }

    /// The tasks whose time came after `since`, up to `now`.
    fn due(&self, since: i64, now: i64, zone: &TimeZone) -> Vec<&Task> {
        self.tasks
            .iter()
            .filter(|t| t.done.is_none())
            .filter(|t| t.at(zone).is_some_and(|at| at > since && at <= now))
            .collect()
    }

    fn next_reminder(&self, now: i64, zone: &TimeZone) -> i64 {
        self.tasks
            .iter()
            .filter(|t| t.done.is_none())
            .filter_map(|t| t.at(zone))
            .filter(|at| *at > now)
            .min()
            .unwrap_or(0)
    }
}

async fn arm(next: i64) {
    if let Err(e) = service::wake_for("remind", next).await {
        marathon_rt::log::warn("tasks", format_args!("reminders: {e}"));
    }
}

fn upcoming(list: &List) -> i64 {
    let now = Zoned::now();
    list.next_reminder(now.timestamp().as_second(), now.time_zone())
}

struct Tasks(Shared<List>);

impl Tasks {
    /// `change`s the list and, when that worked, keeps it.
    async fn change<R: Send + 'static>(
        &self,
        change: impl FnOnce(&mut List) -> Result<R, &'static str> + Send + 'static,
    ) -> fdo::Result<R> {
        service::used();
        let (answer, next) = self
            .0
            .with(move |list| {
                let answer = change(list).map_err(failed)?;
                service::save(FILE, list).map_err(failed)?;
                Ok::<_, fdo::Error>((answer, upcoming(list)))
            })
            .await?;
        arm(next).await;
        Ok(answer)
    }
}

#[interface(name = "org.sableos.Tasks1")]
impl Tasks {
    /// Every task, as a JSON list.
    async fn list(&self) -> fdo::Result<String> {
        service::used();
        self.0
            .with(|list| serde_json::to_string(&list.tasks))
            .await
            .map_err(failed)
    }

    /// Adds a task (`id` 0 or left out) or replaces one; its id.
    async fn save(&self, task: String) -> fdo::Result<u64> {
        let task: Task =
            serde_json::from_str(&task).map_err(|e| fdo::Error::InvalidArgs(e.to_string()))?;
        self.change(move |list| list.put(task)).await
    }

    async fn tick(&self, id: u64, done: bool) -> fdo::Result<()> {
        let now = Zoned::now();
        self.change(move |list| {
            list.tick(id, done, &now)
                .then_some(())
                .ok_or("no such task")
        })
        .await
    }

    async fn remove(&self, id: u64) -> fdo::Result<()> {
        self.change(move |list| {
            list.tasks.retain(|t| t.id != id);
            Ok(())
        })
        .await
    }

    async fn clear_done(&self) -> fdo::Result<()> {
        self.change(|list| {
            list.tasks.retain(|t| t.done.is_none());
            Ok(())
        })
        .await
    }
}

pub async fn serve() -> Result<(), Fault> {
    let list = blocking::unblock(|| service::load(FILE)).await;
    service::serve("Tasks", Tasks(Shared::new(list))).await
}

/// Shows the reminders that came due since the last time and sets the timer
/// for the next. The first time, only from now on.
pub async fn remind() -> Result<(), Fault> {
    let list: List = blocking::unblock(|| service::load(FILE)).await;
    let now = Zoned::now();
    let (zone, now) = (now.time_zone().clone(), now.timestamp().as_second());
    let since: Option<i64> = blocking::unblock(|| service::load(REMINDED)).await;
    for task in list.due(since.unwrap_or(now), now, &zone) {
        let time = task
            .time
            .map_or_default(|t| t.strftime("%H:%M").to_string());
        let body = if task.note.is_empty() {
            time
        } else {
            format!("{time}  {}", task.note)
        };
        notify::show("tasks", "reminder", &task.title, &body).await?;
    }
    blocking::unblock(move || service::save(REMINDED, &Some(now))).await?;
    arm(list.next_reminder(now, &zone)).await;
    Ok(())
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use jiff::civil::{date, time};

    fn task(title: &str, due: Date) -> Task {
        Task {
            title: title.into(),
            due: Some(due),
            ..Task::default()
        }
    }

    fn noon(d: Date) -> Zoned {
        d.at(12, 0, 0, 0).to_zoned(TimeZone::UTC).unwrap()
    }

    #[test]
    fn a_task_needs_a_title_and_a_day_for_a_time() {
        let mut list = List::default();
        assert!(list.put(task("  ", date(2026, 12, 24))).is_err());
        let mut t = task(" Buy milk ", date(2026, 12, 24));
        t.due = None;
        t.time = Some(time(9, 0, 0, 0));
        t.repeat = Repeat::Daily;
        let id = list.put(t).unwrap();
        let kept = &list.tasks[0];
        assert_eq!((kept.id, kept.title.as_str()), (id, "Buy milk"));
        assert_eq!((kept.time, kept.repeat), (None, Repeat::None));
    }

    #[test]
    fn saving_again_replaces() {
        let mut list = List::default();
        let id = list.put(task("One", date(2026, 1, 1))).unwrap();
        list.put(task("Two", date(2026, 1, 2))).unwrap();
        let mut again = task("Uno", date(2026, 1, 1));
        again.id = id;
        assert_eq!(list.put(again).unwrap(), id);
        assert_eq!(list.tasks.len(), 2);
        assert_eq!(list.tasks[0].title, "Uno");
    }

    #[test]
    fn a_repeating_task_moves_on_when_ticked() {
        let mut list = List::default();
        let mut t = task("Water the plants", date(2026, 12, 1));
        t.repeat = Repeat::Weekly;
        let id = list.put(t).unwrap();
        // Three weeks late: next is the first Tuesday still to come.
        assert!(list.tick(id, true, &noon(date(2026, 12, 23))));
        let open: Vec<_> = list.tasks.iter().filter(|t| t.done.is_none()).collect();
        assert_eq!(open.len(), 1);
        assert_eq!(open[0].due, Some(date(2026, 12, 29)));
        let done: Vec<_> = list.tasks.iter().filter(|t| t.done.is_some()).collect();
        assert_eq!(done[0].due, Some(date(2026, 12, 1)));
        assert_eq!(done[0].repeat, Repeat::None);
        assert_ne!(done[0].id, open[0].id);
    }

    #[test]
    fn repeats_skip_weekends_and_keep_the_last_day() {
        let friday = date(2026, 12, 25);
        assert_eq!(
            Repeat::Weekdays.next(friday, friday),
            Some(date(2026, 12, 28))
        );
        let end = date(2027, 1, 31);
        assert_eq!(Repeat::Monthly.next(end, end), Some(date(2027, 2, 28)));
        assert_eq!(
            Repeat::Monthly.next(end, date(2027, 3, 1)),
            Some(date(2027, 3, 31))
        );
        assert_eq!(Repeat::None.next(end, end), None);
    }

    #[test]
    fn reminds_once_and_only_with_a_time() {
        let mut list = List::default();
        let day = date(2026, 12, 23);
        list.put(task("No time", day)).unwrap();
        let mut t = task("Call the dentist", day);
        t.time = Some(time(12, 0, 0, 0));
        let id = list.put(t).unwrap();
        let noon = noon(day).timestamp().as_second();
        let zone = TimeZone::UTC;
        assert_eq!(list.next_reminder(noon - 60, &zone), noon);
        assert_eq!(list.due(noon - 60, noon, &zone)[0].id, id);
        assert!(list.due(noon, noon + 60, &zone).is_empty());
        assert_eq!(list.next_reminder(noon, &zone), 0);
    }
}
