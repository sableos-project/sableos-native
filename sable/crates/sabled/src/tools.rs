//! `org.sableos.Tools`: small answers for the Compass and Weather apps.

use world_magnetic_model::time::Date;
use world_magnetic_model::uom::si::angle::degree;
use world_magnetic_model::uom::si::f32::{Angle, Length};
use world_magnetic_model::uom::si::length::meter;
use world_magnetic_model::GeomagneticField;
use zbus::{fdo, interface};

use crate::service::{self, failed};
use crate::weather::{self, Alerts};
use crate::Fault;

struct Tools;

/// How far a compass points east of true north at a place, in degrees.
fn declination(latitude: f64, longitude: f64) -> Result<f64, Fault> {
    let now = jiff::Zoned::now();
    let date = Date::from_ordinal_date(now.year().into(), u16::try_from(now.day_of_year())?)?;
    #[allow(clippy::cast_possible_truncation, reason = "degrees")]
    let angle = |v: f64| Angle::new::<degree>(v as f32);
    let field = GeomagneticField::new(
        Length::new::<meter>(0.0),
        angle(latitude),
        angle(longitude),
        date,
    )
    .map_err(|e| format!("{e:?}"))?;
    Ok(field.declination().get::<degree>().into())
}

#[interface(name = "org.sableos.Tools1")]
impl Tools {
    /// Where the weather is shown for, and how far a compass is off true
    /// north there. Fails while no place is known.
    async fn declination(&self) -> fdo::Result<(f64, String)> {
        service::used();
        let forecast = weather::forecast().await.map_err(failed)?;
        let place = &forecast["location"];
        let (Some(lat), Some(lon)) = (place["latitude"].as_f64(), place["longitude"].as_f64())
        else {
            return Err(failed("no place is known"));
        };
        let name = place["name"].as_str().unwrap_or_default().to_owned();
        Ok((declination(lat, lon).map_err(failed)?, name))
    }

    /// Whether the owner's weather is in Fahrenheit, and its wind in miles.
    async fn units(&self) -> (bool, bool) {
        service::used();
        let units = blocking::unblock(marathon_rt::units::Units::current).await;
        (units.fahrenheit, units.miles_per_hour)
    }

    /// The time of the morning summary as `HH:MM`, "" for none, and whether
    /// to say when rain is near.
    async fn weather_alerts(&self) -> (String, bool) {
        service::used();
        let alerts = blocking::unblock(Alerts::load).await;
        (alerts.morning_text(), alerts.rain)
    }

    async fn set_weather_alerts(&self, morning: String, rain: bool) -> fdo::Result<()> {
        service::used();
        let alerts =
            Alerts::new(&morning, rain).map_err(|e| fdo::Error::InvalidArgs(e.to_string()))?;
        blocking::unblock(move || alerts.save())
            .await
            .map_err(failed)?;
        weather::arm().await.map_err(failed)
    }
}

pub async fn serve() -> Result<(), Fault> {
    service::serve("Tools", Tools).await
}

#[cfg(test)]
#[allow(clippy::unwrap_used, reason = "tests")]
mod tests {
    use super::declination;

    #[test]
    fn declination_is_west_in_new_york_and_east_in_san_francisco() {
        // About 12.5° west and 13° east.
        let new_york = declination(40.7, -74.0).unwrap();
        assert!((-14.0..-11.0).contains(&new_york), "{new_york}");
        let san_francisco = declination(37.8, -122.4).unwrap();
        assert!((11.0..15.0).contains(&san_francisco), "{san_francisco}");
    }
}
