//! Sable Games: the rules and the drawing of every game, for the Qt view in
//! `../src/GameView.cpp`, which hands over keys, touches and time, and plays
//! back the list of drawing steps it gets.

// Rules work in small whole numbers and drawing in 32-bit floats.
#![allow(clippy::cast_precision_loss, clippy::many_single_char_names)]

pub mod canvas;
pub mod catalog;
pub mod game;
pub mod games;
pub mod icons;
pub mod physics;
pub mod rng;
pub mod session;
pub mod store;

use game::Key;
use session::Session;
use std::ffi::{c_char, CStr};

/// # Safety
/// `s` is null or a string that ends in a zero byte.
unsafe fn read<'a>(s: *const c_char) -> &'a str {
    if s.is_null() {
        return "";
    }
    CStr::from_ptr(s).to_str().unwrap_or("")
}

/// Bytes the caller gives back with `sg_free`.
#[repr(C)]
pub struct Bytes {
    data: *mut u8,
    len: usize,
}

fn give(bytes: Vec<u8>) -> Bytes {
    let mut kept = bytes.into_boxed_slice();
    let out = Bytes {
        data: kept.as_mut_ptr(),
        len: kept.len(),
    };
    std::mem::forget(kept);
    out
}

/// # Safety
/// `bytes` came from this library and is given back once.
#[no_mangle]
pub unsafe extern "C" fn sg_free(bytes: Bytes) {
    if !bytes.data.is_null() {
        drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(
            bytes.data, bytes.len,
        )));
    }
}

/// Where scores and games in progress are kept.
///
/// # Safety
/// `folder` ends in a zero byte.
#[no_mangle]
pub unsafe extern "C" fn sg_open(folder: *const c_char) {
    store::open(read(folder));
}

/// Every game's name, colours, rules and keys, as JSON.
#[no_mangle]
pub extern "C" fn sg_catalog() -> Bytes {
    give(catalog::json().into_bytes())
}

/// A game's picture, 100 by 100.
///
/// # Safety
/// `id` ends in a zero byte.
#[no_mangle]
pub unsafe extern "C" fn sg_icon(id: *const c_char) -> Bytes {
    give(icons::draw(read(id)))
}

/// Null when there is no game called `id`.
///
/// # Safety
/// `id` ends in a zero byte.
#[no_mangle]
pub unsafe extern "C" fn sg_new(id: *const c_char, option: u32) -> *mut Session {
    Session::new(read(id), option as usize)
        .map_or(std::ptr::null_mut(), |s| Box::into_raw(Box::new(s)))
}

/// # Safety
/// `s` came from `sg_new` and is ended once.
#[no_mangle]
pub unsafe extern "C" fn sg_end(s: *mut Session) {
    if !s.is_null() {
        let mut s = Box::from_raw(s);
        s.game.keep();
    }
}

/// # Safety
/// `s` is null or a game from `sg_new` that has not ended; so for every call below.
#[no_mangle]
pub unsafe extern "C" fn sg_keep(s: *mut Session) {
    if let Some(s) = s.as_mut() {
        s.game.keep();
    }
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_resize(s: *mut Session, w: f32, h: f32) {
    if let Some(s) = s.as_mut() {
        s.resize(w, h);
    }
}

/// `code` is Qt's; false when the game has no use for the key.
///
/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_key(s: *mut Session, code: u32, down: bool, again: bool) -> bool {
    match (s.as_mut(), Key::from_qt(code)) {
        (Some(s), Some(key)) => s.key(key, down, again),
        _ => false,
    }
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_touch(s: *mut Session, phase: u32, x: f32, y: f32) {
    if let Some(s) = s.as_mut() {
        s.touch(phase, x, y);
    }
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_tilt(s: *mut Session, x: f32, y: f32) {
    if let Some(s) = s.as_mut() {
        s.game.tilt(x, y);
    }
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_live(s: *const Session) -> bool {
    s.as_ref().is_some_and(|s| s.game.live())
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_tick(s: *mut Session, seconds: f32) {
    if let Some(s) = s.as_mut() {
        s.game.tick(seconds.clamp(0.0, 0.05));
    }
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_draw(s: *const Session) -> Bytes {
    give(s.as_ref().map(Session::draw).unwrap_or_default())
}

/// What the game asks of the app since last asked: 1 pause, 2 the menu.
///
/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_asks(s: *mut Session) -> u32 {
    s.as_mut().map_or(0, Session::asks)
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_buzz(s: *mut Session) -> f32 {
    s.as_mut().map_or(0.0, |s| s.game.buzz())
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_restart(s: *mut Session) {
    if let Some(s) = s.as_mut() {
        s.game.restart();
    }
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_back(s: *mut Session) -> bool {
    s.as_mut().is_some_and(|s| s.game.back())
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_option(s: *mut Session, value: u32) {
    if let Some(s) = s.as_mut() {
        s.game.option(value as usize);
    }
}

/// What the pause menu offers for this game: "id label" lines.
///
/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_extras(s: *const Session) -> Bytes {
    let lines: Vec<String> = s
        .as_ref()
        .map(|s| s.game.extras())
        .unwrap_or_default()
        .into_iter()
        .map(|(label, id)| format!("{id} {label}"))
        .collect();
    give(lines.join("\n").into_bytes())
}

/// # Safety
/// As `sg_keep`.
#[no_mangle]
pub unsafe extern "C" fn sg_act(s: *mut Session, id: u32) {
    if let Some(s) = s.as_mut() {
        s.game.act(id);
    }
}
