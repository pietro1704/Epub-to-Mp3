#!/usr/bin/env bash
set -euo pipefail

# Xcode build phase: every iOS bundle must contain its own compatible Rust dylib.
case "${PLATFORM_NAME:-}" in
  iphoneos)
    rust_target=aarch64-apple-ios
    expected_arch=arm64
    expected_platform=2
    rust_profile=release
    ;;
  iphonesimulator)
    case "${ARCHS:-}" in
      x86_64) rust_target=x86_64-apple-ios ;;
      arm64) rust_target=aarch64-apple-ios-sim ;;
      *) echo "error: Simulator Rust bundling requires one explicit architecture" >&2; exit 2 ;;
    esac
    expected_arch="$ARCHS"
    expected_platform=7
    rust_profile=release
    if [[ "${CONFIGURATION:-}" == Debug ]]; then
      rust_profile="${CONVERTER_FFI_SIMULATOR_PROFILE:-debug}"
      case "$rust_profile" in
        debug|release) ;;
        *) echo "error: Simulator Rust profile must be debug or release" >&2; exit 2 ;;
      esac
    fi
    ;;
  *) exit 0 ;;
esac
root="$(cd "${SRCROOT:?}/../.." && pwd)"
artifact="$root/target/$rust_target/$rust_profile/libconverter_ffi.dylib"
# A dylib is reused only while it matches the Rust sources. There is no published
# content key for the arm64 Simulator, so that one is only checked for existence.
case "$rust_target" in
  aarch64-apple-ios) stamp_target=ios-device ;;
  x86_64-apple-ios) stamp_target=ios-simulator-x86_64 ;;
  *) stamp_target="" ;;
esac
# Xcode build phases get a minimal PATH.
PATH="$PATH:${HOME:-}/.local/bin:/opt/homebrew/bin:/usr/local/bin"
current() {
  [[ -z "$stamp_target" ]] && return 0
  mise -C "$root" exec -- ruby "$root/scripts/ffi_prebuilt.rb" check "$stamp_target" \
    --profile "$rust_profile" --root "$root"
}
if [[ ! -f "$artifact" || "${CONVERTER_FFI_BUILD_ALWAYS:-0}" == 1 ]] || ! current; then
  # The Cargo target is shared between worktrees and trusts mtimes: make it rebuild these sources.
  find "$root/crates" -path '*/src/lib.rs' -exec touch {} + 2>/dev/null || true
  if [[ "$PLATFORM_NAME" == iphonesimulator ]]; then
    CONVERTER_FFI_BUILD_PROFILE="$rust_profile" mise -C "$root" run converter-ffi:ios-simulator
  else
    mise -C "$root" run converter-ffi:ios-device
  fi
  current || { echo "error: $artifact was built from older Rust sources; refusing to embed it" >&2; exit 1; }
fi
CONVERTER_FFI_IOS_ARTIFACT="$artifact" CONVERTER_FFI_IOS_ARCH="$expected_arch" \
  CONVERTER_FFI_IOS_PLATFORM="$expected_platform" bash "$root/scripts/verify_converter_ffi_ios.sh"
destination="${TARGET_BUILD_DIR:?}/${FRAMEWORKS_FOLDER_PATH:?}"
mkdir -p "$destination"
embedded="$destination/libconverter_ffi.dylib"
identity="${EXPANDED_CODE_SIGN_IDENTITY:-}"
if [[ "$PLATFORM_NAME" == iphonesimulator ]]; then
  identity="${identity:--}"
fi
# Build-only CI leaves the app and extensions unsigned. Sign only this copied
# dylib locally without declaring a fictitious signing identity for its host.
if [[ -z "$identity" && "${CODE_SIGNING_ALLOWED:-}" == NO ]]; then
  identity=-
fi
[[ -n "$identity" ]] || { echo "error: missing iOS dylib signing identity" >&2; exit 2; }
# An incremental build must not rewrite an embedded dylib that is already the
# artifact and still validly signed: the app bundle's seal covers it, and a
# rewrite after the app was signed ("a sealed resource is missing or invalid")
# fails the install. Signing rewrites the embedded copy, so it never matches the
# artifact byte for byte; compare against a record of what was embedded, kept
# outside the bundle, and replace the dylib only when the artifact or the
# signing identity changed.
stamp_dir="${TARGET_TEMP_DIR:-}"
stamp_source="$stamp_dir/converter_ffi_embedded.dylib"
stamp_identity="$stamp_dir/converter_ffi_embedded.identity"
if [[ -n "$stamp_dir" && -f "$embedded" && -f "$stamp_source" && -f "$stamp_identity" ]] \
  && cmp -s "$artifact" "$stamp_source" \
  && [[ "$(cat "$stamp_identity")" == "$identity" ]] \
  && codesign --verify --strict "$embedded" 2>/dev/null; then
  echo "note: embedded converter-ffi dylib is current; left untouched"
  exit 0
fi
cp "$artifact" "$embedded"
codesign --force --sign "$identity" "$embedded"
codesign --verify --strict "$embedded"
if [[ -n "$stamp_dir" ]]; then
  mkdir -p "$stamp_dir"
  cp "$artifact" "$stamp_source"
  printf '%s' "$identity" > "$stamp_identity"
fi
