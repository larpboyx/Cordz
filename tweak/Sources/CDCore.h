// Cordz core (Rust) FFI. Implemented in rust/cordz-core, linked as a
// static library when the build has a Rust toolchain
// (CORDZ_HAS_RUST=1, scripts/build-rust.sh). Without it, the shell
// uses the identical Objective-C fallbacks — behavior is the same,
// only where the logic runs changes.
#ifndef CDCORE_H
#define CDCORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  uint32_t accent;
  uint32_t bg;
  uint32_t card;
  uint32_t elevated;
  uint32_t text;
  uint32_t muted;
} CDPalette;

// 1 on success, 0 on bad input (out untouched).
int cordz_theme_palette(const char *accent_hex, const char *bg_hex,
                        const char *card_hex, CDPalette *out);
// Map one ARGB color through a palette; input returned unchanged when
// the color must not be touched.
uint32_t cordz_theme_map_color(uint32_t argb, const CDPalette *palette);
// Plugin lifecycle: states 0 disabled, 1 starting, 2 running, 3 failed;
// events 0 enable, 1 start-ok, 2 start-failed, 3 disable, 4 delete.
// New state, or -1 for an invalid transition.
int cordz_plugin_transition(int state, int event);
// Exact-match permission check against a comma-separated declared list.
int cordz_permission_allowed(const char *declared_csv, const char *permission);
// Writes [implemented, partial, coming, unknown] into out[0..4].
int cordz_catalog_counts(const char *statuses_csv, int *out);
// cordz.* namespace validation for settings keys.
int cordz_settings_key_valid(const char *key);
// Static version string for Diagnostics, never freed.
const char *cordz_core_version(void);

#ifdef __cplusplus
}
#endif

#endif
