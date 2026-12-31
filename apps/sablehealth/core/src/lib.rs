// SPDX-License-Identifier: Apache-2.0
//! Live-only native presentation catalog and bounded measurement normalization.
#![forbid(unsafe_op_in_unsafe_fn)]
pub mod analytics;
pub mod history;
pub mod provenance;
pub mod provider;
pub mod summary;
use std::ffi::{c_char, CStr};
static WIDGETS: [&CStr; 20] = [
    c"Steps",
    c"Heart rate",
    c"Sleep duration",
    c"Sleep stages",
    c"Resting heart rate",
    c"HRV",
    c"Active minutes",
    c"Distance",
    c"Calories burned",
    c"Exercise sessions",
    c"Sleep schedule",
    c"Respiratory rate",
    c"SpO₂",
    c"Skin temperature variation",
    c"Heart rate zones",
    c"Cardio fitness",
    c"Weekly activity goal",
    c"Readiness",
    c"Personal baseline",
    c"Data freshness details",
];
const DEFAULTS: [i32; 4] = [0, 1, 3, 5];
#[no_mangle]
pub extern "C" fn sh_widget_count() -> i32 {
    WIDGETS.len() as i32
}
#[no_mangle]
pub extern "C" fn sh_widget_name(id: i32) -> *const c_char {
    WIDGETS
        .get(id as usize)
        .copied()
        .unwrap_or(c"Unavailable")
        .as_ptr()
}
#[no_mangle]
pub extern "C" fn sh_default_widget(slot: i32) -> i32 {
    DEFAULTS.get(slot as usize).copied().unwrap_or(-1)
}
#[no_mangle]
pub extern "C" fn sh_selection_valid(a: i32, b: i32, c: i32, d: i32) -> bool {
    let ids = [a, b, c, d];
    ids.iter()
        .enumerate()
        .all(|(i, id)| (0..sh_widget_count()).contains(id) && !ids[..i].contains(id))
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn live_catalog_and_selection_are_bounded() {
        assert_eq!(sh_widget_count(), 20);
        for (id, name) in WIDGETS.iter().enumerate() {
            assert_eq!(sh_widget_name(id as i32), name.as_ptr());
        }
        for id in [-1, i32::MIN, 20, i32::MAX] {
            assert_eq!(sh_widget_name(id), c"Unavailable".as_ptr());
        }
        for (slot, id) in DEFAULTS.iter().enumerate() {
            assert_eq!(sh_default_widget(slot as i32), *id);
        }
        assert_eq!(sh_default_widget(-1), -1);
        assert_eq!(sh_default_widget(4), -1);
        assert!(sh_selection_valid(0, 1, 3, 5));
        assert!(sh_selection_valid(19, 18, 17, 16));
        assert!(!sh_selection_valid(0, 1, 3, 3));
        assert!(!sh_selection_valid(-1, 1, 3, 5));
        assert!(!sh_selection_valid(0, 1, 3, 20));
    }
}
