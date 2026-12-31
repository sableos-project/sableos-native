// SPDX-License-Identifier: Apache-2.0
//! Official Google v4 metric catalog. Qt performs platform I/O; Rust owns
//! endpoint/field selection and value policy. Empty fields mean unsupported.
use std::ffi::{c_char, CStr};

fn spec(id: i32) -> (&'static CStr, &'static CStr, &'static CStr, i32) {
    match id {
        0 => (c"steps", c"steps", c"countSum", 0),
        1 => (c"heart-rate", c"heartRate", c"beatsPerMinuteAvg", 0),
        2 | 3 | 10 => (c"sleep", c"sleep", c"minutesAsleep", 1),
        4 => (
            c"daily-resting-heart-rate",
            c"dailyRestingHeartRate",
            c"beatsPerMinute",
            2,
        ),
        5 => (
            c"daily-heart-rate-variability",
            c"dailyHeartRateVariability",
            c"averageHeartRateVariabilityMilliseconds",
            2,
        ),
        6 => (
            c"active-minutes",
            c"activeMinutes",
            c"activeMinutesRollupByActivityLevel",
            0,
        ),
        7 => (c"distance", c"distance", c"millimetersSum", 0),
        8 => (c"total-calories", c"totalCalories", c"kcalSum", 0),
        9 => (c"exercise", c"exercise", c"", 3),
        11 => (
            c"daily-respiratory-rate",
            c"dailyRespiratoryRate",
            c"breathsPerMinute",
            2,
        ),
        12 => (
            c"daily-oxygen-saturation",
            c"dailyOxygenSaturation",
            c"averagePercentage",
            2,
        ),
        13 => (
            c"daily-sleep-temperature-derivations",
            c"dailySleepTemperatureDerivations",
            c"nightlyTemperatureCelsius",
            2,
        ),
        15 => (c"daily-vo2-max", c"dailyVo2Max", c"vo2Max", 2),
        _ => (c"", c"", c"", -1),
    }
}

#[no_mangle]
pub extern "C" fn sh_provider_field(id: i32, field: i32) -> *const c_char {
    let row = spec(id);
    match field {
        0 => row.0,
        1 => row.1,
        2 => row.2,
        _ => c"",
    }
    .as_ptr()
}

#[no_mangle]
pub extern "C" fn sh_provider_kind(id: i32) -> i32 {
    spec(id).3
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catalog_is_explicit_and_read_only() {
        for id in 0..20 {
            let row = spec(id);
            assert_eq!(sh_provider_kind(id), row.3);
            assert_eq!(sh_provider_field(id, 0), row.0.as_ptr());
            assert_eq!(sh_provider_field(id, 1), row.1.as_ptr());
            assert_eq!(sh_provider_field(id, 2), row.2.as_ptr());
            assert_eq!(sh_provider_field(id, 99), c"".as_ptr());
            if row.3 >= 0 {
                assert!(!row.0.is_empty());
                assert!(!row.1.is_empty());
            }
        }
        assert_eq!(sh_provider_kind(-1), -1);
        assert_eq!(sh_provider_kind(20), -1);
    }
}
