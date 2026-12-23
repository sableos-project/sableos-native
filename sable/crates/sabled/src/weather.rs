//! The morning summary and the rain alert, from marathon-weatherd's
//! forecast. Both are off until the owner turns them on in Weather.

use std::time::Duration;

use async_io::Timer;
use jiff::civil::Time;
use jiff::{ToSpan as _, Zoned};
use marathon_rt::units::Units;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::{notify, service, Fault};

const FILE: &str = "weather-alerts.json";
const TOLD: &str = "weather-told.json";
const SERVICE: &str = "org.marathonos.Weather";
const PATH: &str = "/org/marathonos/Weather";
const IFACE: &str = "org.marathonos.Weather1";
/// Rain that starts within this many seconds is near.
const NEAR: i64 = 2 * 3600;
/// Less than this in an hour, in millimetres, is not worth an alert.
const WET: f64 = 0.2;
/// How long the phone's network gets after it woke.
const FETCH: Duration = Duration::from_secs(20);

#[derive(Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Alerts {
    morning: Option<Time>,
    pub rain: bool,
}

impl Alerts {
    pub fn new(morning: &str, rain: bool) -> Result<Self, jiff::Error> {
        let morning = if morning.is_empty() {
            None
        } else {
            Some(Time::strptime("%H:%M", morning)?)
        };
        Ok(Self { morning, rain })
    }

    pub fn load() -> Self {
        service::load(FILE)
    }

    pub fn save(&self) -> Result<(), Fault> {
        service::save(FILE, self)
    }

    pub fn morning_text(&self) -> String {
        self.morning
            .map_or_default(|t| t.strftime("%H:%M").to_string())
    }

    /// The next morning summary after `now`, in seconds since the epoch.
    fn next(&self, now: &Zoned) -> Option<i64> {
        let at = |day: jiff::civil::Date| {
            now.time_zone()
                .to_zoned(day.to_datetime(self.morning?))
                .ok()
                .map(|z| z.timestamp().as_second())
        };
        at(now.date())
            .filter(|t| *t > now.timestamp().as_second())
            .or_else(|| at(now.date().checked_add(1.day()).ok()?))
    }
}

/// The phone's forecast as weatherd last had it.
pub async fn forecast() -> Result<Value, Fault> {
    let bus = marathon_rt::io::session_bus().await?;
    let text = service::property(&bus, SERVICE, PATH, IFACE, "Forecast").await?;
    if text.is_empty() {
        return Err("no forecast".into());
    }
    Ok(serde_json::from_str(&text)?)
}

/// The forecast after a refresh, or the old one if none came.
async fn fresh() -> Result<Value, Fault> {
    let bus = marathon_rt::io::session_bus().await?;
    bus.call_method(Some(SERVICE), PATH, Some(IFACE), "Refresh", &())
        .await?;
    Timer::after(FETCH).await;
    forecast().await
}

/// Sets the timer for the next summary, or takes it away.
pub async fn arm() -> Result<(), Fault> {
    let next = blocking::unblock(|| Alerts::load().next(&Zoned::now())).await;
    service::wake_for("morning", next.unwrap_or(0)).await
}

fn degrees(value: &Value, units: Units) -> Option<String> {
    let celsius = value.as_f64()?;
    let shown = if units.fahrenheit {
        celsius * 9.0 / 5.0 + 32.0
    } else {
        celsius
    };
    // `+ 0.0` turns -0 into 0.
    Some(format!("{:.0}°", shown.round() + 0.0))
}

fn words(symbol: &str) -> &'static str {
    let has = |part: &str| symbol.contains(part);
    match symbol {
        _ if has("thunder") => "Thunderstorms",
        _ if has("snow") => "Snow",
        _ if has("sleet") => "Sleet",
        _ if has("heavyrain") => "Heavy rain",
        _ if has("lightrain") => "Light rain",
        _ if has("rain") => "Rain",
        _ if has("fog") => "Fog",
        _ if has("partlycloudy") => "Partly cloudy",
        _ if has("cloudy") => "Cloudy",
        _ if has("fair") => "Mostly clear",
        _ if has("clearsky") => "Clear",
        _ => "",
    }
}

/// Today in two lines.
fn summary(forecast: &Value, units: Units) -> Option<(String, String)> {
    let today = forecast["daily"].get(0)?;
    let place = forecast["location"]["name"].as_str().unwrap_or_default();
    let sky = words(today["symbol"].as_str().unwrap_or_default());
    let mut line = format!(
        "High {}, low {}",
        degrees(&today["high"], units)?,
        degrees(&today["low"], units)?
    );
    if let Some(chance) = today["precipitation_probability"]
        .as_i64()
        .filter(|c| *c >= 20)
    {
        line = format!("{line}. {chance}% chance of rain");
    }
    let title = match (sky, place) {
        ("", place) => format!("Weather today in {place}"),
        (sky, "") => format!("{sky} today"),
        (sky, place) => format!("{sky} today in {place}"),
    };
    Some((title, line))
}

pub async fn morning() -> Result<(), Fault> {
    // First, so that a failure today does not end the summaries.
    arm().await?;
    if blocking::unblock(Alerts::load).await.morning.is_none() {
        return Ok(());
    }
    let forecast = fresh().await?;
    if let Some((title, line)) = summary(&forecast, Units::current()) {
        notify::show("weather", "weather", &title, &line).await?;
    }
    Ok(())
}

/// When rain or snow that is not falling yet starts, if that is near.
fn starts(forecast: &Value, now: i64) -> Option<(i64, &'static str)> {
    let wet = |step: &Value| step["precipitation"].as_f64().unwrap_or(0.0) >= WET;
    if forecast["current"]["precipitation_1h"]
        .as_f64()
        .unwrap_or(0.0)
        >= WET
    {
        return None;
    }
    let first = forecast["hourly"].as_array()?.iter().find(|s| wet(s))?;
    let at = first["time"].as_i64()?;
    let symbol = first["symbol"].as_str().unwrap_or_default();
    let kind = if symbol.contains("snow") {
        "Snow"
    } else if symbol.contains("sleet") {
        "Sleet"
    } else {
        "Rain"
    };
    (at > now - 3600 && at <= now + NEAR).then_some((at, kind))
}

pub async fn rain() -> Result<(), Fault> {
    if !blocking::unblock(Alerts::load).await.rain {
        return Ok(());
    }
    let forecast = forecast().await?;
    let now = Zoned::now();
    let second = now.timestamp().as_second();
    let told: i64 = blocking::unblock(|| service::load(TOLD)).await;
    // One alert for one spell of rain.
    let Some((at, kind)) = starts(&forecast, second).filter(|_| second > told + 6 * 3600) else {
        return Ok(());
    };
    let hour = jiff::Timestamp::from_second(at)?
        .to_zoned(now.time_zone().clone())
        .strftime("%H:%M")
        .to_string();
    let place = forecast["location"]["name"].as_str().unwrap_or_default();
    let title = if at <= second {
        format!("{kind} is about to start")
    } else {
        format!("{kind} from about {hour}")
    };
    notify::show("weather", "weather", &title, place).await?;
    blocking::unblock(move || service::save(TOLD, &second)).await
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn the_summary_reads_in_the_owners_units() {
        let forecast = json!({
            "location": {"name": "New York"},
            "daily": [{"high": 6.2, "low": -0.3, "symbol": "lightrainshowers_day",
                       "precipitation_probability": 60}]
        });
        let imperial = Units {
            fahrenheit: true,
            miles_per_hour: true,
        };
        assert_eq!(
            summary(&forecast, imperial).unwrap(),
            (
                "Light rain today in New York".to_owned(),
                "High 43°, low 31°. 60% chance of rain".to_owned()
            )
        );
        let (_, metric) = summary(&forecast, Units::default()).unwrap();
        assert!(metric.starts_with("High 6°, low 0°"), "{metric}");
        assert!(summary(&json!({}), Units::default()).is_none());
    }

    #[test]
    fn rain_is_told_only_before_it_starts_and_when_near() {
        let hours = |mm: [f64; 4]| -> Value {
            let steps: Vec<Value> = mm
                .iter()
                .zip(0i64..)
                .map(|(mm, i)| json!({"time": 1000 + 3600 * i, "precipitation": mm, "symbol": "rain"}))
                .collect();
            json!({"current": {"precipitation_1h": 0.0}, "hourly": steps})
        };
        assert_eq!(
            starts(&hours([0.0, 1.0, 1.0, 0.0]), 1000),
            Some((4600, "Rain"))
        );
        assert_eq!(starts(&hours([0.0, 0.0, 0.0, 2.0]), 1000), None);
        assert_eq!(starts(&hours([0.0; 4]), 1000), None);
        let mut raining = hours([1.0; 4]);
        raining["current"]["precipitation_1h"] = json!(0.8);
        assert_eq!(starts(&raining, 1000), None);
    }

    #[test]
    fn the_next_morning_is_today_or_tomorrow() {
        let alerts = Alerts::new("07:30", false).unwrap();
        let day = |h| {
            jiff::civil::date(2026, 12, 23)
                .at(h, 0, 0, 0)
                .to_zoned(jiff::tz::TimeZone::UTC)
                .unwrap()
        };
        let next = |h| alerts.next(&day(h)).unwrap() - day(0).timestamp().as_second();
        assert_eq!(next(6), 7 * 3600 + 1800);
        assert_eq!(next(9), 24 * 3600 + 7 * 3600 + 1800);
        assert_eq!(Alerts::new("", true).unwrap().next(&day(6)), None);
        assert!(Alerts::new("25:00", true).is_err());
    }
}
