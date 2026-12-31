#!/bin/bash
# Build the Rust core (rust/cordz-core) as a static library for the
# tweak's iOS target and stage it where the Theos Makefile links it:
# tweak/vendor/rust/libcordz_core.a
#
# If no Rust toolchain is available the script exits 0 without staging
# anything and the tweak builds with the Objective-C fallback paths
# (identical behavior). CI installs Rust, so release builds link the
# Rust core. Set CORDZ_REQUIRE_RUST=1 to make a missing toolchain or a
# failed build fatal instead.
set -u
cd "$(dirname "$0")/.." || exit 1

TARGET="${CORDZ_RUST_TARGET:-aarch64-apple-ios}"
OUT_DIR="tweak/vendor/rust"
LIB="rust/cordz-core/target/$TARGET/release/libcordz_core.a"

if ! command -v cargo >/dev/null 2>&1; then
  if [ -x "$HOME/.cargo/bin/cargo" ]; then
    PATH="$HOME/.cargo/bin:$PATH"
  else
    echo "build-rust: no cargo found, building without Rust core (ObjC fallback)"
    [ "${CORDZ_REQUIRE_RUST:-0}" = "1" ] && exit 1
    exit 0
  fi
fi

# iOS target stdlib (no-op if already installed; needs rustup).
if command -v rustup >/dev/null 2>&1; then
  rustup target add "$TARGET" >/dev/null 2>&1 || true
fi

if ! cargo build --manifest-path rust/cordz-core/Cargo.toml \
      --release --target "$TARGET"; then
  echo "build-rust: cargo build failed for $TARGET" >&2
  [ "${CORDZ_REQUIRE_RUST:-0}" = "1" ] && exit 1
  echo "build-rust: continuing without Rust core (ObjC fallback)" >&2
  exit 0
fi

mkdir -p "$OUT_DIR"
cp "$LIB" "$OUT_DIR/libcordz_core.a"
echo "build-rust: staged $OUT_DIR/libcordz_core.a ($TARGET)"
