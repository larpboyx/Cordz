//! Cordz core logic in Rust.
//!
//! Original implementation. The behavior of astral's plugin, theme and
//! settings systems was studied as inspiration (astral.llc); no astral
//! code is used here.
//!
//! The Objective-C tweak shell owns everything UIKit/Phoenix and calls
//! into this crate through the small C FFI at the bottom of this file:
//! theme palette resolution, plugin lifecycle transitions, permission
//! checks, catalog counts and settings-key validation. Every FFI entry
//! point is panic-guarded; nothing unwinds across the boundary.

pub mod catalog;
pub mod plugin;
pub mod settings;
pub mod theme;

use std::ffi::{c_char, CStr};
use std::panic::{catch_unwind, AssertUnwindSafe};

/// Palette handed to the ObjC shell: 6 ARGB colors
/// (accent, bg, card, elevated, text, muted).
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct CdPalette {
    pub accent: u32,
    pub bg: u32,
    pub card: u32,
    pub elevated: u32,
    pub text: u32,
    pub muted: u32,
}

fn cstr<'a>(ptr: *const c_char) -> Option<&'a str> {
    if ptr.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(ptr) }.to_str().ok()
}

/// Resolve a theme palette from its accent/bg/card hex strings.
/// Returns 1 on success, 0 on bad input (out untouched).
///
/// # Safety
/// Pointers must be valid C strings or null; `out` must be writable.
#[no_mangle]
pub unsafe extern "C" fn cordz_theme_palette(
    accent_hex: *const c_char,
    bg_hex: *const c_char,
    card_hex: *const c_char,
    out: *mut CdPalette,
) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let (Some(accent), Some(bg), Some(card)) =
            (cstr(accent_hex), cstr(bg_hex), cstr(card_hex))
        else {
            return 0;
        };
        if out.is_null() {
            return 0;
        }
        match theme::resolve_palette(accent, bg, card) {
            Some(p) => {
                unsafe {
                    *out = CdPalette {
                        accent: p.accent.to_argb(),
                        bg: p.bg.to_argb(),
                        card: p.card.to_argb(),
                        elevated: p.elevated.to_argb(),
                        text: p.text.to_argb(),
                        muted: p.muted.to_argb(),
                    }
                };
                1
            }
            None => 0,
        }
    }));
    result.unwrap_or(0)
}

/// Map one Discord color (ARGB) through a resolved palette, astral-style
/// exact-value/bucket substitution. Returns the mapped ARGB, or the
/// input unchanged when the color must not be touched (saturated role
/// colors, media, already-themed values).
///
/// # Safety
/// `palette` must point to a valid CdPalette or be null.
#[no_mangle]
pub unsafe extern "C" fn cordz_theme_map_color(argb: u32, palette: *const CdPalette) -> u32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        if palette.is_null() {
            return argb;
        }
        let p = unsafe { &*palette };
        let palette = theme::Palette {
            accent: theme::Color::from_argb(p.accent),
            bg: theme::Color::from_argb(p.bg),
            card: theme::Color::from_argb(p.card),
            elevated: theme::Color::from_argb(p.elevated),
            text: theme::Color::from_argb(p.text),
            muted: theme::Color::from_argb(p.muted),
        };
        theme::map_color(theme::Color::from_argb(argb), &palette).to_argb()
    }));
    result.unwrap_or(argb)
}

/// Plugin lifecycle transition. States: 0 disabled, 1 starting,
/// 2 running, 3 failed. Events: 0 enable, 1 start-ok, 2 start-failed,
/// 3 disable, 4 delete. Returns the new state, or -1 for an invalid
/// transition (caller keeps the old state).
#[no_mangle]
pub extern "C" fn cordz_plugin_transition(state: i32, event: i32) -> i32 {
    let result = catch_unwind(|| {
        let (Some(state), Some(event)) = (
            plugin::State::from_i32(state),
            plugin::Event::from_i32(event),
        ) else {
            return -1;
        };
        plugin::transition(state, event).map_or(-1, |s| s as i32)
    });
    result.unwrap_or(-1)
}

/// Is `permission` in the comma-separated declared permission list?
/// Exact match only; empty permission is never allowed.
///
/// # Safety
/// Pointers must be valid C strings or null.
#[no_mangle]
pub unsafe extern "C" fn cordz_permission_allowed(
    declared_csv: *const c_char,
    permission: *const c_char,
) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let (Some(declared), Some(perm)) = (cstr(declared_csv), cstr(permission)) else {
            return 0;
        };
        i32::from(plugin::permission_allowed(declared, perm))
    }));
    result.unwrap_or(0)
}

/// Count catalog statuses from a comma-separated status list
/// ("implemented,partial,coming,..."). Writes
/// [implemented, partial, coming, unknown] into out[0..4].
///
/// # Safety
/// `statuses_csv` must be a valid C string or null; `out` writable for
/// 4 i32s.
#[no_mangle]
pub unsafe extern "C" fn cordz_catalog_counts(statuses_csv: *const c_char, out: *mut i32) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let Some(csv) = cstr(statuses_csv) else { return 0 };
        if out.is_null() {
            return 0;
        }
        let counts = catalog::count_statuses(csv);
        unsafe {
            *out = counts.implemented as i32;
            *out.add(1) = counts.partial as i32;
            *out.add(2) = counts.coming as i32;
            *out.add(3) = counts.unknown as i32;
        }
        1
    }));
    result.unwrap_or(0)
}

/// Validate a Cordz settings key (cordz.* namespace, safe characters).
///
/// # Safety
/// `key` must be a valid C string or null.
#[no_mangle]
pub unsafe extern "C" fn cordz_settings_key_valid(key: *const c_char) -> i32 {
    let result = catch_unwind(AssertUnwindSafe(|| {
        let Some(key) = cstr(key) else { return 0 };
        i32::from(settings::key_valid(key))
    }));
    result.unwrap_or(0)
}

/// Core version string, for Diagnostics. Static, never freed.
#[no_mangle]
pub extern "C" fn cordz_core_version() -> *const c_char {
    static VERSION: &[u8] = b"cordz-core 0.1.0 (rust)\0";
    VERSION.as_ptr() as *const c_char
}
