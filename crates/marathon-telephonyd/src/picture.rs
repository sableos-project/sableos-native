//! Picture messages with two SIMs in the phone. mmsd-tng sees to one SIM
//! only, so each message here goes by the SIM of its chat and comes by the
//! one it was sent to, over that SIM's own connection, whichever has mobile
//! data. With one SIM, mmsd-tng does all of it.

use std::collections::HashMap;
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

use async_io::Timer;
use marathon_rt::{io, log};
use zbus::OwnedObjectPath;

use crate::mmsc::{Failure, Link};
use crate::pdu::{self, Notification, Part, Refusal};
use crate::{bearer, mms, modem, now_ms, Core};

/// Minutes until the next try at a message that could not be fetched.
const WAITS: [u64; 6] = [1, 2, 5, 15, 60, 240];
/// Tries in one connection: a SIM just given the data may need a moment.
const TRIES: u32 = 3;
const BETWEEN: Duration = Duration::from_secs(5);

/// The messages being fetched or waiting for another try: how many there
/// were, and when the next is due, none while one runs.
type Waiting = HashMap<String, (usize, Option<Instant>)>;
static WAITING: Mutex<Option<Waiting>> = Mutex::new(None);

fn waiting<R>(with: impl FnOnce(&mut Waiting) -> R) -> R {
    let mut waiting = WAITING.lock().unwrap_or_else(PoisonError::into_inner);
    with(waiting.get_or_insert_default())
}

/// Whether to try now; if so, a try runs from here on.
fn due(waiting: &mut Waiting, key: &str, now: Instant) -> bool {
    match waiting.get_mut(key) {
        None => {
            waiting.insert(key.to_owned(), (0, None));
            true
        }
        Some((_, next)) if next.is_some_and(|at| at <= now) => {
            *next = None;
            true
        }
        Some(_) => false,
    }
}

fn put_off(waiting: &mut Waiting, key: &str, now: Instant) {
    if let Some((tries, next)) = waiting.get_mut(key) {
        let minutes = WAITS[(*tries).min(WAITS.len() - 1)];
        *tries += 1;
        *next = Some(now + Duration::from_mins(minutes));
    }
}

/// What a stored message has for mmsd-tng's path.
fn key(slot: i32, id: &str) -> String {
    format!("sim{slot}:{id}")
}

impl From<Refusal> for Failure {
    fn from(refusal: Refusal) -> Self {
        match refusal {
            Refusal::ForNow(why) => Self::ForNow(why),
            Refusal::Final(why) => Self::Final(why),
        }
    }
}

/// Says something to the carrier until it is understood.
async fn talk<R: Send + 'static>(
    link: &Link,
    proxy: &str,
    url: &str,
    body: Option<Vec<u8>>,
    read: fn(&[u8]) -> Result<R, Refusal>,
) -> Result<R, Failure> {
    let mut tries = 0;
    loop {
        let (link, proxy, url) = (link.clone(), proxy.to_owned(), url.to_owned());
        let said = body.clone();
        let result = blocking::unblock(move || {
            let answer = link.talk(&proxy, &url, said.as_deref())?;
            Ok(read(&answer)?)
        })
        .await;
        tries += 1;
        match result {
            Err(Failure::ForNow(_)) if tries < TRIES => {
                Timer::after(BETWEEN).await;
            }
            result => return result,
        }
    }
}

/// A message waits at the carrier of the SIM in `slot`, as the text at `path`
/// says: fetches it, unless that is under way or put off.
pub fn arrived(core: &Core, slot: i32, path: OwnedObjectPath, told: Notification) {
    let key = key(slot, &told.transaction);
    if !waiting(|w| due(w, &key, Instant::now())) {
        return;
    }
    let core = core.clone();
    io::spawn(async move {
        match fetch(&core, slot, &key, &told).await {
            Ok(()) => {}
            Err(Failure::ForNow(why)) => {
                log::warn("Mms", format_args!("a message by SIM {slot} waits: {why}"));
                return waiting(|w| put_off(w, &key, Instant::now()));
            }
            Err(Failure::Final(why)) => {
                log::warn(
                    "Mms",
                    format_args!("a message by SIM {slot} is lost: {why}"),
                );
                let nothing = (String::new(), Vec::new());
                keep(&core, slot, &key, told.from.clone(), nothing, "incomplete").await;
            }
        }
        if modem::delete(slot, &path).await {
            waiting(|w| w.remove(&key));
        } else {
            waiting(|w| put_off(w, &key, Instant::now()));
        }
    });
}

/// Says once that the text at `path` has neither words nor a notice of a
/// message; it stays on the modem.
pub fn unread(slot: i32, path: &OwnedObjectPath, length: usize) {
    if waiting(|w| due(w, path.as_str(), Instant::now())) {
        log::warn(
            "Mms",
            format_args!("SIM {slot} has a text of {length} bytes of data that is no message"),
        );
    }
}

async fn keep(
    core: &Core,
    slot: i32,
    key: &str,
    from: String,
    (text, parts): (String, Vec<Part>),
    status: &'static str,
) {
    let attachments = parts
        .into_iter()
        .map(|part| (part.content_type, part.name, part.data))
        .collect();
    core.receive(
        from,
        text,
        now_ms(),
        status,
        key.to_owned(),
        attachments,
        slot,
    )
    .await;
}

async fn is_kept(core: &Core, key: &str) -> bool {
    let key = key.to_owned();
    core.store
        .with(move |s| s.has_mms(&key))
        .await
        .unwrap_or_else(|e| {
            log::warn("Mms", format_args!("cannot look for a message: {e}"));
            false
        })
}

async fn fetch(core: &Core, slot: i32, key: &str, told: &Notification) -> Result<(), Failure> {
    if is_kept(core, key).await {
        return Ok(());
    }
    let carrier = mms::carrier(core, slot)
        .await
        .ok_or_else(|| Failure::ForNow("no MMS settings for its carrier".to_owned()))?;
    let held = bearer::hold(slot, &carrier.apn)
        .await
        .map_err(Failure::ForNow)?;
    let link = held.link().clone();
    let result = talk(&link, &carrier.proxy, &told.location, None, pdu::received).await;
    let done = match result {
        Ok(message) => {
            let from = if message.from.is_empty() {
                told.from.clone()
            } else {
                message.from
            };
            let said = (message.text, message.parts);
            keep(core, slot, key, from, said, "received").await;
            // The carrier would tell of it again; nothing more is lost by it.
            let thanks = pdu::fetched(&told.transaction);
            let (proxy, mmsc) = (carrier.proxy, carrier.mmsc);
            let heard =
                blocking::unblock(move || link.talk(&proxy, &mmsc, Some(&thanks)).map(drop)).await;
            if let Err(e) = heard {
                log::warn(
                    "Mms",
                    format_args!("the carrier wasn't told of a fetch: {e:?}"),
                );
            }
            Ok(())
        }
        Err(e) => Err(e),
    };
    held.release().await;
    done
}

/// Sends message `id` by the SIM in `slot`; why it was not, as `SendFailed`
/// has it.
pub async fn send(
    core: &Core,
    id: i32,
    recipients: &[String],
    parts: Vec<Part>,
    slot: i32,
) -> Result<(), &'static str> {
    let transaction = format!("T{:x}{id:x}", now_ms());
    let path = key(slot, &transaction);
    core.store
        .with(move |s| s.set_mms_path(id, &path))
        .await
        .ok();
    let Some(carrier) = mms::carrier(core, slot).await else {
        log::warn("Mms", format_args!("no MMS settings for SIM {slot}"));
        return Err("mms-unavailable");
    };
    let held = bearer::hold(slot, &carrier.apn).await.map_err(|e| {
        log::warn(
            "Mms",
            format_args!("a message by SIM {slot} was not sent: {e}"),
        );
        "network"
    })?;
    let body = pdu::send(&transaction, recipients, &parts);
    let sent = talk(
        held.link(),
        &carrier.proxy,
        &carrier.mmsc,
        Some(body),
        pdu::sent,
    )
    .await;
    held.release().await;
    sent.map_err(|e| {
        log::warn(
            "Mms",
            format_args!("a message by SIM {slot} was not sent: {e:?}"),
        );
        match e {
            Failure::ForNow(_) => "network",
            Failure::Final(_) => "refused",
        }
    })
}

/// Messages an earlier run was sending when it ended were not sent, as far as
/// anyone knows.
pub async fn settle(core: &Core) {
    let stuck = core.store.with(|s| s.sending_mms()).await;
    for path in stuck.unwrap_or_default() {
        if let Ok(Some(id)) = core.store.with(move |s| s.sent_as(&path)).await {
            core.set_status(id, "failed").await;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_message_is_tried_once_at_a_time_and_ever_later() {
        let mut waiting = Waiting::new();
        let now = Instant::now();
        assert!(due(&mut waiting, "a", now));
        assert!(!due(&mut waiting, "a", now + Duration::from_hours(9)));
        assert!(due(&mut waiting, "b", now));
        for minutes in [1, 2, 5, 15, 60, 240, 240] {
            put_off(&mut waiting, "a", now);
            let at = now + Duration::from_mins(minutes);
            let early = now + Duration::from_secs(minutes * 60 - 1);
            assert!(!due(&mut waiting, "a", early));
            assert!(due(&mut waiting, "a", at));
        }
    }
}
