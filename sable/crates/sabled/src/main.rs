//! What SableOS Native's own apps do outside their sandboxes.
//!
//! One program, started for one job at a time, so that a job's fault or
//! memory is its own:
//!
//! - `tasks`, `tools`, `reader`, `print`, `work`, `contacts`, `sound`,
//!   `podcasts`, `news`, `apps`: a service on the session bus, `org.sableos.<Name>`,
//!   started when an app calls it. It leaves once nothing has called it for a
//!   while.
//! - `listen`: the same for Cosgrove, as `org.shipwright.Pilot.Voice`.
//! - `remind`, `morning`, `rain`, `news-refresh`: run by timers. `arm` sets those timers when
//!   the owner signs in.
//! - `android`: run as root when Vault's rules change or Android starts.
//! - `android-app`: run as root when `apps` asks about an Android app.
//! - `face`: started by the shell for the lock screen and Settings.
//! - `car`: wireless Android Auto, for as long as the owner is signed in.
//! - `car-android`: run as root for `car`, to reach the app in Android.

mod android;
mod apk;
mod car;
mod car_talk;
mod car_wifi;
mod chosen;
mod contacts;
mod copies;
mod face;
mod inspect;
mod listen;
mod news;
mod notify;
mod podcasts;
mod print;
mod reader;
mod service;
mod sound;
mod tasks;
mod tools;
mod weather;
mod web;
mod work;

use std::process::ExitCode;

type Fault = Box<dyn std::error::Error + Send + Sync>;

async fn run(job: &str) -> Result<(), Fault> {
    match job {
        "android" => blocking::unblock(android::guard).await,
        "android-app" => blocking::unblock(inspect::answer).await,
        "apps" => inspect::serve().await,
        "car" => car::serve().await,
        "car-android" => car::serve_android().await,
        "contacts" => contacts::serve().await,
        "face" => {
            let what = std::env::args().nth(2).unwrap_or_default();
            blocking::unblock(move || face::run(&what)).await
        }
        "tasks" => tasks::serve().await,
        "podcasts" => podcasts::serve().await,
        "news" => news::serve().await,
        "news-refresh" => news::refresh().await,
        "print" => print::serve().await,
        "reader" => reader::serve().await,
        "tools" => tools::serve().await,
        "sound" => sound::serve().await,
        "listen" => listen::serve().await,
        "remind" => tasks::remind().await,
        "morning" => weather::morning().await,
        "rain" => weather::rain().await,
        "work" => work::serve().await,
        "arm" => {
            if let Err(e) = sound::arm().await {
                marathon_rt::log::warn("sabled", format_args!("equalizer: {e}"));
            }
            work::refresh().await?;
            weather::arm().await?;
            tasks::remind().await
        }
        _ => Err(format!("unknown job {job:?}").into()),
    }
}

fn main() -> ExitCode {
    let job = std::env::args().nth(1).unwrap_or_default();
    match async_io::block_on(run(&job)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            marathon_rt::log::warn("sabled", format_args!("{job}: {e}"));
            ExitCode::FAILURE
        }
    }
}
