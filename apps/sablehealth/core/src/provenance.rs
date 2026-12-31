// SPDX-License-Identifier: Apache-2.0
//! Google-reported origin vocabulary and bounded presentation, never device inference.
use std::ffi::{c_char, CStr};

const PLATFORMS: [(&CStr, &CStr); 8] = [
    (c"FITBIT", c"Fitbit"),
    (c"HEALTH_KIT", c"Apple Health"),
    (c"HEALTH_CONNECT", c"Health Connect"),
    (c"FIT", c"Google Fit"),
    (c"FITBIT_WEB_API", c"Fitbit Web API"),
    (c"GOOGLE_WEB_API", c"Google Health API"),
    (c"GOOGLE_PARTNER_INTEGRATION", c"Google partner"),
    (c"NEST", c"Google Nest"),
];

#[no_mangle]
pub extern "C" fn sh_source_text(id: i32, field: i32) -> *const c_char {
    let text = match PLATFORMS.get(id as usize) {
        Some(row) if field == 0 => row.0,
        Some(row) if field == 1 => row.1,
        _ if field == 1 => c"Origin not reported",
        _ => c"",
    };
    text.as_ptr()
}

#[no_mangle]
pub extern "C" fn sh_source_limit(kind: i32) -> i32 {
    match kind {
        0 => 80, // Plain-text provider device name, never a client/account ID.
        1 => 16, // Visible origin groups.
        2 => 8,  // Visible sleep records.
        _ => 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn origins_are_upload_platforms_not_assumed_watch_models() {
        for (index, row) in PLATFORMS.iter().enumerate() {
            assert_eq!(sh_source_text(index as i32, 0), row.0.as_ptr());
            assert_eq!(sh_source_text(index as i32, 1), row.1.as_ptr());
            assert!(!row.1.to_bytes().windows(5).any(|word| word == b"Watch"));
        }
        assert_eq!(sh_source_text(1, 1), c"Apple Health".as_ptr());
        assert_eq!(sh_source_text(-1, 1), c"Origin not reported".as_ptr());
        assert_eq!(sh_source_text(99, 1), c"Origin not reported".as_ptr());
        assert_eq!(sh_source_text(0, 99), c"".as_ptr());
        assert_eq!(sh_source_text(-1, 0), c"".as_ptr());
    }

    #[test]
    fn source_output_is_bounded() {
        assert_eq!(sh_source_limit(0), 80);
        assert_eq!(sh_source_limit(1), 16);
        assert_eq!(sh_source_limit(2), 8);
        assert_eq!(sh_source_limit(-1), 0);
        assert_eq!(sh_source_limit(3), 0);
    }
}
