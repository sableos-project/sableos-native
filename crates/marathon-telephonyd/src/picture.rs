//! Picture messages, with one SIM in the phone or two. mmsd-tng sees to one
//! modem only, so each message here goes by the SIM of its chat and comes by
//! the one it was sent to, over that SIM's own connection, whichever has
//! mobile data.

use std::collections::HashMap;
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

use async_io::Timer;
use marathon_rt::{io, log};
use zbus::OwnedObjectPath;

use crate::mmsc::{Failure, Route};
use crate::pdu::{self, Notification, Part, Refusal};
use crate::{bearer, mms, modem, now_ms, wifi, Core, SmsService};

/// Minutes until the next try at a message that could not be fetched.
const WAITS: [u64; 6] = [1, 2, 5, 15, 60, 240];
/// Tries in one connection: a SIM just given the data may need a moment.
const TRIES: u32 = 3;
const BETWEEN: Duration = Duration::from_secs(5);

/// What a SIM's messages go by.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Way {
    Mobile,
    /// Through Wi-Fi calling, while the SIM has no network of its own.
    Internet,
}

async fn way(slot: i32) -> Option<Way> {
    let system = io::system_bus().await.ok()?;
    if modem::has_network(&system, slot).await {
        Some(Way::Mobile)
    } else {
        wifi::carries(slot).await.then_some(Way::Internet)
    }
}

/// A message being fetched or waiting for another try.
struct Try {
    /// How many there were.
    tries: usize,
    /// When the next is due; none while one runs.
    next: Option<Instant>,
    /// What the last one went by.
    way: Way,
}

type Waiting = HashMap<String, Try>;
static WAITING: Mutex<Option<Waiting>> = Mutex::new(None);

fn waiting<R>(with: impl FnOnce(&mut Waiting) -> R) -> R {
    let mut waiting = WAITING.lock().unwrap_or_else(PoisonError::into_inner);
    with(waiting.get_or_insert_default())
}

/// Whether to try now; if so, a try runs from here on. What the carrier did
/// not give over the internet is asked for as soon as the SIM has a network.
fn due(waiting: &mut Waiting, key: &str, now: Instant, way: Way) -> bool {
    let Some(last) = waiting.get_mut(key) else {
        let first = Try {
            tries: 0,
            next: None,
            way,
        };
        waiting.insert(key.to_owned(), first);
        return true;
    };
    let Some(at) = last.next else {
        return false;
    };
    let better = last.way == Way::Internet && way == Way::Mobile;
    if at > now && !better {
        return false;
    }
    if better {
        last.tries = 0;
    }
    (last.next, last.way) = (None, way);
    true
}

fn put_off(waiting: &mut Waiting, key: &str, now: Instant) {
    if let Some(last) = waiting.get_mut(key) {
        let minutes = WAITS[last.tries.min(WAITS.len() - 1)];
        last.tries += 1;
        last.next = Some(now + Duration::from_mins(minutes));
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
    route: &Route,
    proxy: &str,
    url: &str,
    body: Option<Vec<u8>>,
    read: fn(&[u8]) -> Result<R, Refusal>,
) -> Result<R, Failure> {
    let mut tries = 0;
    loop {
        let (route, proxy, url) = (route.clone(), proxy.to_owned(), url.to_owned());
        let said = body.clone();
        let result = blocking::unblock(move || {
            let answer = route.talk(&proxy, &url, said.as_deref())?;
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

/// The way to a SIM's centre, up until it is released.
struct Reach {
    route: Route,
    held: Option<bearer::Held>,
}

impl Reach {
    async fn by(way: Way, slot: i32, apn: &str) -> Result<Self, String> {
        if way == Way::Internet {
            let apn = apn.to_owned();
            return Ok(Self {
                route: Route::Internet { slot, apn },
                held: None,
            });
        }
        let held = bearer::hold(slot, apn).await?;
        Ok(Self {
            route: Route::Mobile(held.link().clone()),
            held: Some(held),
        })
    }

    async fn release(self) {
        if let Some(held) = self.held {
            held.release().await;
        }
    }
}

/// Where the notice of a message is until that is fetched.
pub enum Notice {
    /// A text on the SIM's modem.
    Modem(OwnedObjectPath),
    /// In the store: it came over the internet.
    Store,
}

impl Notice {
    /// Whether it is gone, so that the message is not fetched again.
    async fn done(&self, core: &Core, slot: i32, key: &str) -> bool {
        match self {
            Self::Modem(path) => modem::delete(slot, path).await,
            Self::Store => {
                let key = key.to_owned();
                let gone = core.store.with(move |s| s.forget_notice(&key)).await;
                SmsService::conversations_changed(&core.sms()).await.ok();
                gone.inspect_err(|e| log::warn("Mms", format_args!("cannot forget a notice: {e}")))
                    .is_ok()
            }
        }
    }
}

/// Keeps the notice of a message that came over the internet and shows that it
/// waits; whether the sender of the notice may forget it.
pub async fn told(core: &Core, slot: i32, data: Vec<u8>) -> bool {
    let Some(told) = pdu::notification(&data) else {
        // A report that a message was delivered or read, or of a program.
        log::warn(
            "Mms",
            format_args!("SIM {slot} was told {} bytes of no message", data.len()),
        );
        return true;
    };
    let (key, from) = (key(slot, &told.transaction), told.from);
    let (sender, at) = (from.clone(), now_ms());
    let new = core
        .store
        .with(move |s| s.keep_notice(&key, &sender, at, slot, &data))
        .await;
    match new {
        Ok(true) => {
            SmsService::conversations_changed(&core.sms()).await.ok();
            SmsService::message_received(&core.sms(), &from, "", at)
                .await
                .ok();
        }
        Ok(false) => {}
        Err(e) => {
            log::warn("Mms", format_args!("cannot keep a notice: {e}"));
            return false;
        }
    }
    fetch_kept(core).await;
    true
}

/// Fetches the messages whose notices are in the store, by the SIMs that have
/// a network now or are signed in over the internet. The others wait for
/// theirs, without a try that would put them off further.
pub async fn fetch_kept(core: &Core) {
    let notices = match core.store.with(|s| s.notices()).await {
        Ok(notices) if notices.is_empty() => return,
        Ok(notices) => notices,
        Err(e) => return log::warn("Mms", format_args!("cannot read the notices: {e}")),
    };
    for (_, slot, data) in notices {
        if let (Some(way), Some(told)) = (way(slot).await, pdu::notification(&data)) {
            fetch_by(core, way, slot, Notice::Store, told);
        }
    }
}

/// A message waits at the carrier of the SIM in `slot`, as `notice` says:
/// fetches it, unless that is under way or put off.
pub async fn arrived(core: &Core, slot: i32, notice: Notice, told: Notification) {
    let way = way(slot).await.unwrap_or(Way::Mobile);
    fetch_by(core, way, slot, notice, told);
}

fn fetch_by(core: &Core, way: Way, slot: i32, notice: Notice, told: Notification) {
    let key = key(slot, &told.transaction);
    if !waiting(|w| due(w, &key, Instant::now(), way)) {
        return;
    }
    let core = core.clone();
    io::spawn(async move {
        match fetch(&core, way, slot, &key, &told).await {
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
        if notice.done(&core, slot, &key).await {
            waiting(|w| w.remove(&key));
        } else {
            waiting(|w| put_off(w, &key, Instant::now()));
        }
    });
}

/// Says once that the text at `path` has neither words nor a notice of a
/// message; it stays on the modem.
pub fn unread(slot: i32, path: &OwnedObjectPath, length: usize) {
    if waiting(|w| due(w, path.as_str(), Instant::now(), Way::Mobile)) {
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

async fn fetch(
    core: &Core,
    way: Way,
    slot: i32,
    key: &str,
    told: &Notification,
) -> Result<(), Failure> {
    if is_kept(core, key).await {
        return Ok(());
    }
    let carrier = mms::carrier(core, slot)
        .await
        .ok_or_else(|| Failure::ForNow("no MMS settings for its carrier".to_owned()))?;
    let reach = Reach::by(way, slot, &carrier.apn)
        .await
        .map_err(Failure::ForNow)?;
    let route = reach.route.clone();
    let result = talk(&route, &carrier.proxy, &told.location, None, pdu::received).await;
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
                blocking::unblock(move || route.talk(&proxy, &mmsc, Some(&thanks)).map(drop)).await;
            if let Err(e) = heard {
                log::warn(
                    "Mms",
                    format_args!("the carrier wasn't told of a fetch: {e:?}"),
                );
            }
            Ok(())
        }
        // Nothing is given up before the SIM's own network says so too.
        Err(Failure::Final(why)) if way == Way::Internet => Err(Failure::ForNow(why)),
        Err(e) => Err(e),
    };
    reach.release().await;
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
    let way = way(slot).await.unwrap_or(Way::Mobile);
    let reach = Reach::by(way, slot, &carrier.apn).await.map_err(|e| {
        log::warn(
            "Mms",
            format_args!("a message by SIM {slot} was not sent: {e}"),
        );
        "network"
    })?;
    let body = pdu::send(&transaction, recipients, &parts);
    let sent = talk(
        &reach.route,
        &carrier.proxy,
        &carrier.mmsc,
        Some(body),
        pdu::sent,
    )
    .await;
    reach.release().await;
    sent.map_err(|e| {
        log::warn(
            "Mms",
            format_args!("a message by SIM {slot} was not sent: {e:?}"),
        );
        match e {
            Failure::ForNow(_) if way == Way::Internet => "not-over-wifi",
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
        assert!(due(&mut waiting, "a", now, Way::Mobile));
        assert!(!due(
            &mut waiting,
            "a",
            now + Duration::from_hours(9),
            Way::Mobile
        ));
        assert!(due(&mut waiting, "b", now, Way::Mobile));
        for minutes in [1, 2, 5, 15, 60, 240, 240] {
            put_off(&mut waiting, "a", now);
            let at = now + Duration::from_mins(minutes);
            let early = now + Duration::from_secs(minutes * 60 - 1);
            assert!(!due(&mut waiting, "a", early, Way::Mobile));
            assert!(due(&mut waiting, "a", at, Way::Mobile));
        }
    }
    #[test]
    fn what_did_not_come_over_the_internet_comes_with_the_network() {
        let mut waiting = Waiting::new();
        let now = Instant::now();
        assert!(due(&mut waiting, "a", now, Way::Internet));
        assert!(!due(&mut waiting, "a", now, Way::Mobile));
        put_off(&mut waiting, "a", now);
        assert!(!due(&mut waiting, "a", now, Way::Internet));
        assert!(due(&mut waiting, "a", now, Way::Mobile));
        put_off(&mut waiting, "a", now);
        assert!(!due(&mut waiting, "a", now, Way::Mobile));
        assert!(!due(&mut waiting, "a", now, Way::Internet));
    }
}
