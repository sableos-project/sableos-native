//! `SableOS`'s app compatibility: how large an Android app draws, for one that
//! does not fit a small square screen. Android has one density for its whole
//! display, so an app's size is put on while it is in front, over the phone's
//! interface size, which `deckard-bridge` writes to the same file.

use std::path::PathBuf;

use cxx_qt_lib::{QString, QVariant};

use crate::{io, log};

/// The sizes in percent, in the order the shortcut goes through them.
const SIZES: [i32; 4] = [100, 85, 75, 115];

/// Where `deckard-watch` in Android looks for the density.
fn path() -> PathBuf {
    marathon_rt::dirs::data().join("deckard/data/deckard/density")
}

fn package(app_id: &str) -> Option<&str> {
    app_id.strip_prefix("deckard.").filter(|p| !p.is_empty())
}

fn key(package: &str) -> QString {
    QString::from(&format!("android/size/{package}"))
}

/// The size after `now`; an unknown one starts over.
fn next(now: i32) -> i32 {
    let at = SIZES.iter().position(|s| *s == now);
    at.and_then(|i| SIZES.get(i + 1))
        .copied()
        .unwrap_or(SIZES[0])
}

/// The density `deckard-watch` takes, in percent of the phone's own.
fn density(size: i32, user: f64, default: f64) -> Option<String> {
    if user <= 0.0 || default <= 0.0 {
        return None;
    }
    let percent = (user / default * f64::from(size)).round();
    (25.0..=400.0)
        .contains(&percent)
        .then(|| format!("{percent}\n"))
}

fn chosen(settings: &crate::settings::qobject::Settings, package: &str) -> i32 {
    settings
        .get(&key(package), &QVariant::from(&SIZES[0]))
        .value::<i32>()
        .filter(|s| SIZES.contains(s))
        .unwrap_or(SIZES[0])
}

fn apply(size: i32, user: f64, default: f64) {
    let Some(density) = density(size, user, default) else {
        return;
    };
    io::spawn(async move {
        let written = blocking::unblock(move || {
            let path = path();
            // Without the folder there is no Android to tell.
            if !path.parent().is_some_and(std::path::Path::is_dir)
                || std::fs::read(&path).is_ok_and(|now| now == density.as_bytes())
            {
                return Ok(());
            }
            marathon_rt::fs::write_atomic(&path, density.as_bytes())
        });
        if let Err(e) = written.await {
            log::warn("android", format_args!("the app's size: {e}"));
        }
    });
}

/// `app_id` came to the front. One that is no Android app changes nothing:
/// the next Android app brings its own.
pub fn front(app_id: &str) {
    let Some(package) = package(app_id).map(str::to_owned) else {
        return;
    };
    crate::settings::with(move |s| {
        apply(
            chosen(&s, &package),
            *s.user_scale_factor(),
            *s.default_user_scale_factor(),
        );
    });
}

/// Puts `app_id` at its next size: that size, or 0 for no Android app.
pub fn cycle(app_id: &str, done: impl FnOnce(i32) + Send + 'static) {
    let Some(package) = package(app_id).map(str::to_owned) else {
        return done(0);
    };
    crate::settings::with(move |s| {
        let size = next(chosen(&s, &package));
        let (user, default) = (*s.user_scale_factor(), *s.default_user_scale_factor());
        s.set(&key(&package), &QVariant::from(&size));
        apply(size, user, default);
        done(size);
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_shortcut_goes_through_every_size() {
        let mut seen = vec![100];
        while seen.len() < SIZES.len() {
            seen.push(next(seen[seen.len() - 1]));
        }
        assert_eq!(seen, SIZES);
        assert_eq!(next(115), 100);
        assert_eq!(next(42), 100);
    }

    #[test]
    fn a_size_is_over_the_interface_size() {
        assert_eq!(density(100, 1.0, 1.0).as_deref(), Some("100\n"));
        assert_eq!(density(75, 1.0, 1.0).as_deref(), Some("75\n"));
        assert_eq!(density(75, 1.25, 1.0).as_deref(), Some("94\n"));
        assert_eq!(density(100, 1.0, 0.0), None);
        assert_eq!(density(75, 0.2, 1.0), None);
    }

    #[test]
    fn only_android_apps_have_one() {
        assert_eq!(
            package("deckard.org.fdroid.fdroid"),
            Some("org.fdroid.fdroid")
        );
        assert_eq!(package("notes"), None);
        assert_eq!(package("deckard."), None);
    }
}
