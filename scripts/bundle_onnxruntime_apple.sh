#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
case "${PLATFORM_NAME:-}" in
  macosx)
    case "${ARCHS:-}" in
      x86_64|arm64) runtime_arch="$ARCHS" ;;
      *) echo "error: ONNX packaging requires one explicit architecture" >&2; exit 2 ;;
    esac
    ;;
  iphonesimulator)
    source="$root/target/onnxruntime-ios15-src/build/iOS/Release/Release-iphonesimulator/libonnxruntime.1.24.2.dylib"
    ;;
  *) exit 0 ;;
esac
artifact="${TARGET_BUILD_DIR:?}/${FRAMEWORKS_FOLDER_PATH:?}/libconverter_ffi.dylib"
if [[ "${PLATFORM_NAME:-}" == macosx ]]; then
  mise exec -- ruby - "$artifact" <<'RUBY_GUARD'
require 'rubygems/version'
load_commands = IO.popen(['xcrun', 'otool', '-l', ARGV.fetch(0)], &:read)
minimum = load_commands[/\bminos\s+(\S+)/, 1] || load_commands[/LC_VERSION_MIN_MACOSX\s+cmdsize\s+\d+\s+version\s+(\S+)/m, 1]
abort "Embedded converter-ffi exceeds macOS 12: #{minimum.inspect}" unless minimum && Gem::Version.new(minimum) <= Gem::Version.new('12.0')
RUBY_GUARD
fi

# Inspect successfully before distinguishing static and dynamic inference builds.
# A missing inspection tool must never silently omit a required runtime.
if ! linked_libraries="$(otool -L "$artifact")"; then
  echo "error: cannot inspect linked ONNX Runtime dependencies: $artifact" >&2
  exit 1
fi
linked_name="$(printf '%s\n' "$linked_libraries" | awk '/libonnxruntime/ { name=$1; sub(/^.*\//, "", name); print name; exit }')"
[[ -n "$linked_name" ]] || exit 0
if [[ "${PLATFORM_NAME:-}" == macosx ]]; then
  runtime_directory="$(ONNXRUNTIME_MACOS_ARCH="$runtime_arch" mise exec -- ruby "$root/scripts/prepare_onnxruntime_macos.rb")"
  source="$runtime_directory/libonnxruntime.dylib"
fi
[[ -f "$source" ]] || { echo "error: missing linked ONNX Runtime: $source" >&2; exit 1; }
destination="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}/$linked_name"
signing_identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [[ "${PLATFORM_NAME:-}" == macosx ]]; then
  # Local symbols are about a third of the prebuilt dylib. Strip and ad-hoc sign
  # a private copy so the incremental comparison below sees the packaged bytes.
  staging="$(mktemp -d)"
  trap 'rm -rf "$staging"' EXIT
  # strip always warns that it invalidates the signature; show it only on failure.
  if ! strip_log="$(xcrun strip -x -o "$staging/$linked_name" "$source" 2>&1)"; then
    echo "error: cannot strip ONNX Runtime: $strip_log" >&2
    exit 1
  fi
  source="$staging/$linked_name"
  if ! sign_log="$(codesign --force --sign - "$source" 2>&1)"; then
    echo "error: cannot sign the stripped ONNX Runtime: $sign_log" >&2
    exit 1
  fi
fi
# The verified macOS source already has the canonical install name. Preserve an
# identical, valid ad-hoc copy instead of rewriting and signing it on every build.
# Certificate signing and Simulator packaging keep their existing full path.
if [[ "${PLATFORM_NAME:-}" == macosx && "$signing_identity" == - &&
      "$linked_name" == libonnxruntime.dylib && -f "$destination" && ! -L "$destination" ]] &&
    cmp -s "$source" "$destination"; then
  if signature_details="$(codesign --display --verbose=2 "$destination" 2>&1)" &&
      printf '%s\n' "$signature_details" | grep -Fxq 'Signature=adhoc' &&
      codesign --verify --strict "$destination"; then
    echo "ONNX Runtime unchanged; preserved verified ad-hoc signature"
    exit 0
  fi
fi
cp "$source" "$destination"
# Avoid invalidating the copied signature when the install name already matches.
if ! install_names="$(otool -D "$destination")"; then
  echo "error: cannot inspect ONNX Runtime install name: $destination" >&2
  exit 1
fi
current_name="$(printf '%s\n' "$install_names" | awk 'NR > 1 && NF { print }')"
[[ -n "$current_name" && "$current_name" != *$'\n'* ]] || {
  echo "error: missing or ambiguous ONNX Runtime install name: $destination" >&2
  exit 1
}
if [[ "$current_name" != "@rpath/$linked_name" ]]; then
  install_name_tool -id "@rpath/$linked_name" "$destination"
fi
codesign --force --sign "$signing_identity" "$destination"
codesign --verify --strict "$destination"
