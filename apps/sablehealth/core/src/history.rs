// SPDX-License-Identifier: Apache-2.0
//! Bounded history and UI policy. No credentials, storage or mutable state.
use std::ffi::{c_char, CStr};

const METRICS: [i32; 13] = [0, 1, 2, 4, 5, 6, 7, 8, 9, 11, 12, 13, 15];
const WINDOWS: [i32; 3] = [7, 30, 90];

#[no_mangle]
pub extern "C" fn sh_range_option(kind: i32, index: i32) -> i32 {
    let options = match kind {
        0 => METRICS.as_slice(),
        1 => WINDOWS.as_slice(),
        _ => return -1,
    };
    options.get(index as usize).copied().unwrap_or(-1)
}

#[no_mangle]
pub extern "C" fn sh_range_chunk_days(id: i32) -> i32 {
    if !METRICS.contains(&id) {
        return 0;
    }
    if [1, 6, 8].contains(&id) {
        14
    } else {
        90
    }
}

#[no_mangle]
pub extern "C" fn sh_range_unit(id: i32) -> *const c_char {
    let text: &CStr = match id {
        0 => c"steps",
        1 | 4 => c"bpm",
        2 | 6 => c"min",
        5 => c"ms",
        7 => c"mi",
        8 => c"kcal",
        9 => c"sessions",
        11 => c"/min",
        12 => c"%",
        13 => c"°F variation",
        15 => c"ml/kg/min",
        _ => c"",
    };
    text.as_ptr()
}

#[no_mangle]
pub extern "C" fn sh_range_plot(id: i32) -> i32 {
    if !METRICS.contains(&id) {
        return -1;
    }
    i32::from(![0, 6, 7, 8, 9].contains(&id))
}

#[no_mangle]
pub extern "C" fn sh_day_valid(offset: i32) -> bool {
    (0..=365).contains(&offset)
}

#[no_mangle]
pub extern "C" fn sh_style_valid(id: i32, style: i32) -> bool {
    (0..20).contains(&id) && (style == 0 || (style == 1 && [0, 3].contains(&id)))
}

#[no_mangle]
pub extern "C" fn sh_style_default(slot: i32) -> i32 {
    match slot {
        0 | 2 => 1,
        1 | 3 => 0,
        _ => -1,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn ranges_use_only_verified_catalog_and_bounded_windows() {
        for (i, metric) in METRICS.iter().enumerate() {
            assert_eq!(sh_range_option(0, i as i32), *metric);
            assert!(!sh_range_unit(*metric).is_null());
            assert!([14, 90].contains(&sh_range_chunk_days(*metric)));
            assert!([0, 1].contains(&sh_range_plot(*metric)));
        }
        for (i, days) in WINDOWS.iter().enumerate() {
            assert_eq!(sh_range_option(1, i as i32), *days);
        }
        for index in [-1, 99] {
            assert_eq!(sh_range_option(0, index), -1);
        }
        assert_eq!(sh_range_option(9, 0), -1);
        assert_eq!(sh_range_chunk_days(-1), 0);
        assert_eq!(sh_range_plot(17), -1);
        assert_eq!(sh_range_unit(-1), c"".as_ptr());
        for metric in [1, 6, 8] {
            assert_eq!(sh_range_chunk_days(metric), 14);
        }
    }
    #[test]
    fn preferences_never_imply_missing_live_data() {
        for id in 0..20 {
            assert!(sh_style_valid(id, 0));
            assert_eq!(sh_style_valid(id, 1), [0, 3].contains(&id));
            assert!(!sh_style_valid(id, 2));
        }
        for offset in [-1, 366] {
            assert!(!sh_day_valid(offset));
        }
        for offset in [0, 1, 365] {
            assert!(sh_day_valid(offset));
        }
        assert!(!sh_style_valid(-1, 0));
        assert!(!sh_style_valid(20, 0));
        assert_eq!(
            (0..4)
                .map(|slot| sh_style_default(slot))
                .collect::<Vec<_>>(),
            [1, 0, 1, 0]
        );
        assert_eq!(sh_style_default(4), -1);
    }
}
