// SPDX-License-Identifier: Apache-2.0
//! Observed-day descriptive analytics; never a score or device-specific baseline.

pub const CAPACITY: usize = 90;

#[repr(C)]
pub struct RangeInput {
    pub values: [i64; CAPACITY],
    pub days: i32,
    pub metric: i32,
}

#[repr(C)]
#[derive(Debug, PartialEq, Eq)]
pub struct RangeStats {
    pub mean: i64,
    pub minimum: i64,
    pub maximum: i64,
    pub observed: i32,
    pub missing: i32,
    pub held: i32,
    pub ambiguous: i32,
    pub current: i32,
    pub uncertain: i32,
    pub state: i32,
    pub reserved: i32,
}

impl Default for RangeStats {
    fn default() -> Self {
        Self {
            mean: -1,
            minimum: -1,
            maximum: -1,
            observed: 0,
            missing: 0,
            held: 0,
            ambiguous: 0,
            current: 0,
            uncertain: 0,
            state: 0,
            reserved: 0,
        }
    }
}

fn bounds(metric: i32) -> Option<(i64, i64)> {
    match metric {
        0 => Some((0, 1_000_000)),
        1 | 4 => Some((1, 500)),
        2 | 6 => Some((0, 1_440)),
        5 => Some((0, 5_000)),
        7 => Some((0, 124_274)),
        8 => Some((0, 100_000)),
        9 => Some((0, 1_000)),
        11 | 12 | 15 => Some((0, 100)),
        13 => Some((8_000, 12_000)),
        _ => None,
    }
}

// -1 missing, -2 held/denied, -3 ambiguous, -4 current day, -5 stale/estimated.
// All other negative values and out-of-bound values invalidate the complete input.
// state: 0 invalid, 1 insufficient, 2 comparable descriptive summary, 3 method withheld.
#[no_mangle]
pub extern "C" fn sh_observed_stats(input: RangeInput) -> RangeStats {
    let Some((lower, upper)) = bounds(input.metric) else {
        return RangeStats::default();
    };
    if ![7, 30, 90].contains(&input.days) {
        return RangeStats::default();
    }
    let mut result = RangeStats::default();
    let (mut sum, mut minimum, mut maximum) = (0, upper, lower);
    for value in input.values.into_iter().take(input.days as usize) {
        match value {
            -1 => result.missing += 1,
            -2 => result.held += 1,
            -3 => result.ambiguous += 1,
            -4 => result.current += 1,
            -5 => result.uncertain += 1,
            v if (lower..=upper).contains(&v) => {
                sum += v;
                minimum = minimum.min(v);
                maximum = maximum.max(v);
                result.observed += 1;
            }
            _ => return RangeStats::default(),
        }
    }
    // Only these normalized daily quantities are summarized. Vitals and
    // energy lack verified common device/method/estimation context.
    if ![0, 2, 6, 7, 9].contains(&input.metric) {
        result.state = 3;
    } else if result.observed < 2 {
        result.state = 1;
    } else {
        result.state = 2;
        let count = i64::from(result.observed);
        result.mean = (sum + count / 2) / count;
        result.minimum = minimum;
        result.maximum = maximum;
    }
    result
}

/// Rounded tenths of a percent of elapsed session time, or -1.
#[no_mangle]
pub extern "C" fn sh_session_percentage(elapsed: i64, part: i64) -> i32 {
    if !(1..=172_800_000).contains(&elapsed) || !(0..=elapsed).contains(&part) {
        return -1;
    }
    ((part * 1000 + elapsed / 2) / elapsed) as i32
}

#[cfg(test)]
mod tests {
    use super::*;

    fn input(metric: i32, days: i32, fill: i64) -> RangeInput {
        RangeInput {
            values: [fill; CAPACITY],
            days,
            metric,
        }
    }

    #[test]
    fn observed_only_and_true_zero() {
        let mut data = input(0, 7, -1);
        data.values[..7].copy_from_slice(&[0, 101, -1, -2, -3, -4, -5]);
        let result = sh_observed_stats(data);
        assert_eq!(
            result,
            RangeStats {
                mean: 51,
                minimum: 0,
                maximum: 101,
                observed: 2,
                missing: 1,
                held: 1,
                ambiguous: 1,
                current: 1,
                uncertain: 1,
                state: 2,
                reserved: 0,
            }
        );
        for days in [7, 30, 90] {
            for metric in [0, 2, 6, 7, 9] {
                let result = sh_observed_stats(input(metric, days, 0));
                assert_eq!((result.state, result.observed, result.mean), (2, days, 0));
            }
        }
    }

    #[test]
    fn missing_and_incompatible_methods_do_not_become_a_mean() {
        for value in [-1, -2, -3, -4, -5] {
            let result = sh_observed_stats(input(0, 7, value));
            assert_eq!((result.state, result.observed, result.mean), (1, 0, -1));
        }
        let mut data = input(0, 7, -1);
        data.values[0] = 7;
        assert_eq!(sh_observed_stats(data).state, 1);
        for (metric, value) in [
            (1, 70),
            (4, 60),
            (5, 25),
            (8, 1_000),
            (11, 15),
            (12, 96),
            (13, 10_050),
            (15, 40),
        ] {
            let result = sh_observed_stats(input(metric, 7, value));
            assert_eq!((result.state, result.observed, result.mean), (3, 7, -1));
        }
    }

    #[test]
    fn invalid_input_is_closed_and_ratio_is_bounded() {
        for (metric, days, value) in [
            (-1, 7, 0),
            (0, 8, 0),
            (0, 7, -6),
            (0, 7, i64::MAX),
            (1, 7, 0),
            (13, 7, 12_001),
        ] {
            assert_eq!(
                sh_observed_stats(input(metric, days, value)),
                RangeStats::default()
            );
        }
        for (elapsed, part) in [(0, 0), (10, -1), (10, 11), (172_800_001, 1)] {
            assert_eq!(sh_session_percentage(elapsed, part), -1);
        }
        assert_eq!(sh_session_percentage(3, 1), 333);
        assert_eq!(sh_session_percentage(3, 2), 667);
        assert_eq!(sh_session_percentage(100, 0), 0);
        assert_eq!(sh_session_percentage(172_800_000, 172_800_000), 1000);
    }
}
