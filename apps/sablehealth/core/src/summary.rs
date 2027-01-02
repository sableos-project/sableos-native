// SPDX-License-Identifier: Apache-2.0
//! Bounded native read-only summary normalization. No mutable global state.

/// Return validated display units, or -1 for missing/invalid input.
/// IDs match the existing widget catalog; distance is hundredths of a mile,
/// sleep is minutes asleep, heart rate is a daily average rounded to bpm.
#[no_mangle]
pub extern "C" fn sh_summary_value(id: i32, value: f64) -> i64 {
    if !value.is_finite() || (value < 0.0 && id != 13) {
        return -1;
    }
    let range = match id {
        0 => 0.0..=1_000_000.0,
        1 | 4 => 1.0..=500.0,
        5 => 0.0..=5_000.0,
        6 => 0.0..=1_440.0,
        8 => 0.0..=100_000.0,
        9 => 0.0..=1_000.0,
        11 => 0.0..=100.0,
        12 | 15 => 0.0..=100.0,
        13 => -20.0..=20.0,
        2 => 0.0..=1_440.0,
        7 => 0.0..=2_000_000_000.0,
        _ => return -1,
    };
    if !range.contains(&value) || (![1, 5, 8, 11, 12, 13, 15].contains(&id) && value.fract() != 0.0)
    {
        return -1;
    }
    if id == 13 {
        (value * 100.0).round() as i64 + 10000
    } else if id == 7 {
        (value / 16_093.44).round() as i64
    } else {
        value.round() as i64
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn valid_summary_units_and_true_zero() {
        for (id, input, expected) in [
            (0, 0.0, 0),
            (0, 7420.0, 7420),
            (1, 73.6, 74),
            (2, 462.0, 462),
            (7, 1_609_344.0, 100),
            (7, 0.0, 0),
            (4, 61.0, 61),
            (5, 43.2, 43),
            (6, 42.0, 42),
            (8, 512.1, 512),
            (9, 2.0, 2),
            (11, 17.4, 17),
            (12, 98.0, 98),
            (13, -1.0, 9900),
            (13, 0.5, 10050),
            (15, 42.3, 42),
        ] {
            assert_eq!(sh_summary_value(id, input), expected);
        }
    }

    #[test]
    fn missing_and_invalid_never_become_zero() {
        for (id, input) in [
            (0, f64::NAN),
            (0, f64::INFINITY),
            (0, -1.0),
            (0, 0.5),
            (0, 1_000_001.0),
            (1, 0.0),
            (1, 501.0),
            (2, 1441.0),
            (7, 2_000_000_001.0),
            (99, 1.0),
        ] {
            assert_eq!(sh_summary_value(id, input), -1);
        }
    }
}

/// Legacy Sable Health illustrative bands; max/rest must be supplied explicitly.
/// Five equal percentage bands are an explanation, not an exercise prescription.
#[no_mangle]
pub extern "C" fn sh_zone_boundary(maximum: i32, resting: i32, band: i32, upper: bool) -> f64 {
    if !(1..=300).contains(&maximum) || !(0..maximum).contains(&resting) || !(0..5).contains(&band)
    {
        return -1.0;
    }
    let percent = 50 + 10 * (band + i32::from(upper));
    f64::from(resting) + f64::from(maximum - resting) * f64::from(percent) / 100.0
}

#[cfg(test)]
mod zone_tests {
    use super::sh_zone_boundary;

    #[test]
    fn legacy_golden_vectors_and_boundaries() {
        for (band, expected) in [130.0, 144.0, 158.0, 172.0, 186.0].into_iter().enumerate() {
            assert_eq!(sh_zone_boundary(200, 60, band as i32, false), expected);
            assert_eq!(
                sh_zone_boundary(200, 0, band as i32, false),
                100.0 + 20.0 * band as f64
            );
        }
        assert_eq!(sh_zone_boundary(193, 57, 0, true), 138.6);
        assert_eq!(sh_zone_boundary(193, 57, 4, true), 193.0);
        for (max, rest, band) in [
            (0, 0, 0),
            (301, 0, 0),
            (180, 180, 0),
            (180, -1, 0),
            (180, 60, -1),
            (180, 60, 5),
        ] {
            assert_eq!(sh_zone_boundary(max, rest, band, false), -1.0);
        }
    }
}
