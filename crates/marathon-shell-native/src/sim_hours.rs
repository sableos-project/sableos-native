//! The hours in which a SIM is on, such as a work SIM's: it goes on and off
//! at their edges, and a switch in between holds until the next edge. A call
//! on the SIM ends first. The SIM that mobile data uses stays on.

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::OnceLock;
use std::time::Duration;

use async_channel::{Receiver, Sender};
use marathon_rt::sims;
use tz::{TimeZone, TimeZoneRef};

use crate::modem::qobject::Modem;
use crate::night_light::local;
use crate::{clock, io, ipc, log};
use marathon_rt::wake_timer::WakeTimer;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Hours {
    /// The days it is on, a bit each from Sunday's 1; 0 for no hours.
    pub days: i32,
    /// Minutes after midnight; an end that isn't later is the next day's.
    pub from: i32,
    pub to: i32,
}

impl Hours {
    pub fn is_sound(&self) -> bool {
        (0..128).contains(&self.days)
            && [self.from, self.to]
                .iter()
                .all(|at| (0..24 * 60).contains(at))
    }

    /// Whether the SIM is on at `now`, and when that may change next.
    fn state(&self, now: i64, zone: TimeZoneRef<'_>) -> Option<(bool, i64)> {
        let day = now.div_euclid(86_400);
        let spans: Vec<(i64, i64)> = (day - 2..=day + 8)
            // Day 0 was a Thursday.
            .filter(|d| self.days & (1 << (d + 4).rem_euclid(7)) != 0)
            .filter_map(|d| {
                let end = if self.to <= self.from { d + 1 } else { d };
                Some((local(d, self.from, zone)?, local(end, self.to, zone)?))
            })
            .collect();
        let on = spans.iter().any(|&(start, end)| start <= now && now < end);
        let next = spans
            .iter()
            .flat_map(|&(start, end)| [start, end])
            .filter(|&at| at > now)
            .min()?;
        Some((on, next))
    }
}

/// A line of ICCID, days, start and end for each SIM with hours.
fn file() -> PathBuf {
    marathon_rt::dirs::data().join("marathon/sim-hours")
}

fn hours_in(text: &str) -> BTreeMap<String, Hours> {
    text.lines()
        .filter_map(|line| {
            let mut words = line.split_whitespace();
            let sim = words.next()?.to_owned();
            let mut number = || words.next()?.parse().ok();
            let hours = Hours {
                days: number()?,
                from: number()?,
                to: number()?,
            };
            (hours.is_sound() && hours.days != 0).then_some((sim, hours))
        })
        .collect()
}

pub fn all() -> BTreeMap<String, Hours> {
    hours_in(&std::fs::read_to_string(file()).unwrap_or_default())
}

/// Keeps the hours of the SIM with this ICCID, and goes by them at once.
pub fn give(iccid: &str, hours: Hours) -> std::io::Result<()> {
    let mut all = all();
    if hours.days == 0 {
        all.remove(iccid);
    } else {
        all.insert(iccid.to_owned(), hours);
    }
    let lines = all.iter().fold(String::new(), |lines, (sim, h)| {
        lines + &format!("{sim} {} {} {}\n", h.days, h.from, h.to)
    });
    sims::keep(&file(), &lines)?;
    if let Some(changed) = CHANGED.get() {
        changed.try_send(()).ok();
    }
    Ok(())
}

static CHANGED: OnceLock<Sender<()>> = OnceLock::new();

pub fn start(qt: cxx_qt::CxxQtThread<Modem>) {
    let (tx, rx) = async_channel::bounded(1);
    if CHANGED.set(tx).is_ok() {
        io::spawn(run(qt, rx));
    }
}

async fn run(qt: cxx_qt::CxxQtThread<Modem>, changed: Receiver<()>) {
    let mut wake = WakeTimer::new("sim-hours".into());
    // What the hours last made of each SIM.
    let mut done: BTreeMap<String, (Hours, bool)> = BTreeMap::new();
    loop {
        let (all, zone) = blocking::unblock(|| (all(), TimeZone::local().ok())).await;
        let now = clock::now();
        let mut next = None;
        done.retain(|sim, (hours, _)| all.get(sim) == Some(hours));
        for (sim, hours) in &all {
            let Some((on, edge)) = zone.as_ref().and_then(|z| hours.state(now, z.as_ref())) else {
                continue;
            };
            next = Some(next.map_or(edge, |n: i64| n.min(edge)));
            if done.get(sim) == Some(&(*hours, on)) {
                continue;
            }
            let iccid = sim.clone();
            match ipc::on_gui(&qt, move |obj| obj.by_hours(&iccid, on)).await {
                Ok(true) => {
                    done.insert(sim.clone(), (*hours, on));
                }
                // Not in the phone, or in a call: again in a minute.
                Ok(false) => {}
                Err(_stopping) => return,
            }
        }
        if let Ok(bus) = io::session_bus().await {
            if let Err(e) = wake.set(&bus, next.unwrap_or(0)).await {
                log::warn("modem", format_args!("the SIM's hours: {e}"));
            }
        }
        // A minute at most: time asleep does not count on the timer, and the
        // clock may be set.
        let wait = next.map(|at| {
            Duration::from_secs(u64::try_from(at - clock::now()).unwrap_or(0).clamp(1, 60))
        });
        if let Some(Err(_)) = io::recv_within(&changed, wait).await {
            return;
        }
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use tz::UtcDateTime;

    fn utc(day: u8, hour: u8, minute: u8) -> i64 {
        // November 2026; the 1st is a Sunday.
        UtcDateTime::new(2026, 11, day, hour, minute, 0, 0)
            .unwrap()
            .unix_time()
    }

    #[test]
    fn a_work_sim_is_on_in_its_hours() {
        let zone = TimeZone::utc();
        let work = Hours {
            days: 0b011_1110,
            from: 8 * 60,
            to: 18 * 60,
        };
        let at = |now| work.state(now, zone.as_ref()).unwrap();
        assert_eq!(at(utc(2, 9, 0)), (true, utc(2, 18, 0)));
        assert_eq!(at(utc(2, 7, 59)), (false, utc(2, 8, 0)));
        // Friday evening to Monday.
        assert_eq!(at(utc(6, 18, 0)), (false, utc(9, 8, 0)));
    }

    #[test]
    fn hours_may_go_over_midnight() {
        let zone = TimeZone::utc();
        let night = Hours {
            days: 1,
            from: 22 * 60,
            to: 6 * 60,
        };
        let at = |now| night.state(now, zone.as_ref()).unwrap();
        assert_eq!(at(utc(2, 5, 0)), (true, utc(2, 6, 0)));
        assert_eq!(at(utc(1, 5, 0)), (false, utc(1, 22, 0)));
    }

    #[test]
    fn only_sound_lines_are_read() {
        let all = hours_in("8901 62 480 1080\n8902 0 0 0\n8903 1 9999 0\n8904 1\n");
        assert_eq!(all.keys().collect::<Vec<_>>(), ["8901"]);
    }
}
