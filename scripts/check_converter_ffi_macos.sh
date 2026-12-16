#!/usr/bin/env bash
# Xcode post-build step: the embedded macOS converter-ffi must match the Rust sources.
# The copy phase takes target/release as it is, so a stale one is rebuilt (or replaced
# by the matching prebuilt) and embedded again, or the build is refused.
set -euo pipefail
[[ "${PLATFORM_NAME:-}" == macosx ]] || exit 0
# The local Debug loop embeds target/local-dev, which keeps its own content stamp.
[[ -z "${EPUB2MP3_LOCAL_FFI_DYLIB:-}" ]] || exit 0
# Content keys are published for Intel only. A translated process on Apple silicon (the
# CodeQL tracer) sees x86_64 in uname, so ask the hardware.
host_arch="${FFI_HOST_ARCH:-$(uname -m)}"
if [[ -z "${FFI_HOST_ARCH:-}" && "$(PATH="$PATH:/usr/sbin" sysctl -n hw.optional.arm64 2>/dev/null || true)" == 1 ]]; then
  host_arch=arm64
fi
[[ "$host_arch" == x86_64 ]] || exit 0
root="$(cd "$(dirname "$0")/.." && pwd)"
artifact="$root/target/release/libconverter_ffi.dylib"
# Xcode build phases get a minimal PATH.
PATH="$PATH:${HOME:-}/.local/bin:/opt/homebrew/bin:/usr/local/bin"
current() {
  mise -C "$root" exec -- ruby "$root/scripts/ffi_prebuilt.rb" check macos-x86_64 --root "$root"
}
current && exit 0
find "$root/crates" -path '*/src/lib.rs' -exec touch {} + 2>/dev/null || true
# Xcode's environment can point at another SDK and at the toolchain clang, which finds no
# headers by itself (ring: TargetConditionals.h). Build with the macOS SDK and /usr/bin/cc.
if command -v "${XCRUN:-xcrun}" >/dev/null; then
  mise_bin="$(command -v mise)"
  sdk="$("${XCRUN:-xcrun}" --sdk macosx --show-sdk-path)"
  env SDKROOT="$sdk" PATH="/usr/bin:$PATH" "$mise_bin" -C "$root" run converter-ffi:build
else
  # No Xcode (the script tests on Linux): nothing to override.
  mise -C "$root" run converter-ffi:build
fi
current || { echo "error: $artifact was built from older Rust sources; refusing to embed it" >&2; exit 1; }
embedded="${TARGET_BUILD_DIR:?}/${FRAMEWORKS_FOLDER_PATH:?}/libconverter_ffi.dylib"
cp "$artifact" "$embedded"
if [[ "${CODE_SIGNING_ALLOWED:-NO}" == YES ]]; then
  codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$embedded"
fi
