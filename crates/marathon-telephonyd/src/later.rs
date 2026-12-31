//! Texts that go at a later time (`SendLater`). They wait in the store with
//! the status "later"; a user timer wakes the phone for the next.

use std::sync::OnceLock;
use std::time::Duration;

use async_channel::Sender;
use marathon_rt::wake_timer::WakeTimer;
use marathon_rt::{io, log};

use crate::modem::{self, SendError};
use crate::store::Later;
use crate::{now_ms, Core};

/// How long after its time a text still waits for a modem or a network, as
/// after the phone was off or in airplane mode.
const PATIENCE_MS: i64 = 60 * 60 * 1000;
const MINUTE: Duration = Duration::from_secs(60);

static CHANGED: OnceLock<Sender<()>> = OnceLock::new();

/// The texts that wait are others than before.
pub fn changed() {
    if let Some(changed) = CHANGED.get() {
        changed.try_send(()).ok();
    }
}

pub fn start(core: Core) {
    let (tx, rx) = async_channel::bounded(1);
    if CHANGED.set(tx).is_err() {
        return;
    }
    io::spawn(async move {
        let mut wake = WakeTimer::new("text-later".into());
        // The hour counts from here where the phone was off at the time.
        let started = now_ms();
        loop {
            let waiting = core.store.with(|s| s.later()).await.unwrap_or_else(|e| {
                log::warn("Sms", format_args!("the texts for later: {e}"));
                Vec::new()
            });
            let now = now_ms();
            for text in waiting.iter().filter(|l| l.at <= now) {
                send(&core, text, now - text.at.max(started) > PATIENCE_MS).await;
            }
            let next = waiting.iter().map(|l| l.at).find(|at| *at > now);
            match io::session_bus().await {
                // A second late rather than early.
                Ok(bus) => {
                    let at = next.map_or(0, |at| at / 1000 + 1);
                    if let Err(e) = wake.set(&bus, at).await {
                        log::warn("Sms", format_args!("no wake-up for a text: {e}"));
                    }
                }
                Err(e) => log::warn("Sms", format_args!("no session bus: {e}")),
            }
            if let Some(Err(_)) = io::recv_within(&rx, wait(&waiting, now)).await {
                return;
            }
        }
    });
}

/// Until the next one, but a minute at most: time asleep does not count on
/// the timer, and the clock may be set.
fn wait(waiting: &[Later], now: i64) -> Option<Duration> {
    if waiting.is_empty() {
        return None;
    }
    let next = waiting.iter().filter(|l| l.at > now).map(|l| l.at - now);
    let next = next.min().and_then(|ms| u64::try_from(ms).ok());
    Some(next.map_or(MINUTE, |ms| Duration::from_millis(ms).min(MINUTE)))
}

async fn send(core: &Core, text: &Later, last_try: bool) {
    let (id, now) = (text.id, now_ms());
    // Stopped halfway, it reads as failed, to be sent again by hand: better
    // than twice, or than nothing said.
    match core.store.with(move |s| s.take_later(id, now)).await {
        Ok(true) => {}
        // Called off meanwhile.
        Ok(false) => return,
        Err(e) => return log::warn("Sms", format_args!("a text for later: {e}")),
    }
    let (sim, sent) = modem::give(core, &text.recipient, &text.text, text.sim).await;
    let (id, again) = (
        text.id,
        !last_try && matches!(sent, Err(SendError::NoModem | SendError::Network)),
    );
    let at = text.at;
    let kept = core
        .store
        .with(move |s| {
            if again {
                s.wait_again(id, at)
            } else {
                s.delete_message(id)
            }
        })
        .await;
    if let Err(e) = kept {
        log::warn("Sms", format_args!("a text for later: {e}"));
    }
    if !again {
        modem::keep_sent(core, text.recipient.clone(), text.text.clone(), sim, sent).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_looks_again_at_the_time_or_in_a_minute() {
        let at = |at| Later {
            id: 1,
            recipient: "+15550001".into(),
            text: "hello".into(),
            sim: 0,
            at,
        };
        assert_eq!(wait(&[], 0), None);
        let half = Some(Duration::from_millis(500));
        assert_eq!(wait(&[at(1_500)], 1_000), half);
        assert_eq!(wait(&[at(9_000_000)], 0), Some(MINUTE));
        // Its time has come, and there may be no network yet.
        assert_eq!(wait(&[at(500)], 1_000), Some(MINUTE));
        assert_eq!(wait(&[at(500), at(1_500)], 1_000), half);
    }
}
