#!/usr/bin/env bash
set -euo pipefail

mode="${1-full}"
if [[ "$#" -gt 1 ]]; then
  echo 'Expected one fixed Android verification mode.' >&2
  exit 64
fi
case "$mode" in
  full|identity) ;;
  *) echo 'Unknown Android verification mode.' >&2; exit 64 ;;
esac

cd "$(dirname "${BASH_SOURCE[0]}")/.."
api_level="$(adb shell getprop ro.build.version.sdk | tr -d '\r')"
abi_list="$(adb shell getprop ro.product.cpu.abilist | tr -d '\r')"
native_bridge="$(adb shell getprop ro.dalvik.vm.native.bridge | tr -d '\r')"
arm64_isa="$(adb shell getprop ro.dalvik.vm.isa.arm64 | tr -d '\r')"
test "$api_level" = "35"
case ",$abi_list," in *,arm64-v8a,*) ;; *) echo "ARM64 ABI is unavailable: $abi_list" >&2; exit 1 ;; esac
test "$native_bridge" = "libndk_translation.so"
test "$arm64_isa" = "x86_64"
printf 'ANDROID_ARM64_ABI_TRANSLATION: api=%s guest=%s arm64Bridge=%s arm64Isa=%s\n' \
  "$api_level" "$(adb shell getprop ro.product.cpu.abi | tr -d '\r')" "$native_bridge" "$arm64_isa"
mkdir -p .reports/tts-preferences

# Runs only after a failed drive, while the runner and a possibly dead emulator still exist.
collect_diagnostics() {
  local state report=../.reports/tts-preferences/android-diagnostics.log
  state="$(adb -s emulator-5554 get-state 2>&1 | tr -d '\r' | tail -n 1)" || true
  {
    echo "ANDROID_DIAGNOSTICS: adbState=$state"
    adb devices -l || true
    echo '--- emulator processes'
    ps -eo pid,etime,rss,args | grep -E '[q]emu-system|[e]mulator -' || echo 'no emulator process'
    echo '--- host memory and kernel kills'
    if command -v free >/dev/null; then free -m; fi
    if command -v dmesg >/dev/null; then
      sudo -n dmesg 2>/dev/null | grep -iE 'out of memory|oom-kill|killed process|segfault' | tail -n 20 || true
    fi
    # logcat blocks waiting for a device that is not online.
    if [[ "$state" == device ]]; then
      echo '--- logcat'
      adb -s emulator-5554 logcat -d -b crash,main -t 400 || true
    fi
  } 2>&1 | tee -a "$report"
}

# A normal drive takes about 4 minutes. When the app never publishes its VM Service, flutter
# drive retries the connection forever, so stop it well before the job limit.
drive_timeout="${ANDROID_DRIVE_TIMEOUT_SECONDS:-720}"
run_drive() {
  timeout --kill-after=30 "$drive_timeout" mise exec -- flutter drive --use-application-binary=build/app/outputs/flutter-apk/app-debug.apk --driver=test_driver/integration_test.dart --target=integration_test/android_piper_inference_test.dart -d emulator-5554 2>&1 | tee ../.reports/tts-preferences/android-inference.log
}

# True when the emulator dropped off adb before any test reported a result, and came back in time.
emulator_lost_and_back() {
  local deadline
  if [[ "$(adb -s emulator-5554 get-state 2>/dev/null | tr -d '\r')" == device ]]; then return 1; fi
  if grep -qF 'Some tests failed' ../.reports/tts-preferences/android-inference.log; then return 1; fi
  adb reconnect offline || true
  deadline=$((SECONDS + ${ANDROID_RECONNECT_TIMEOUT_SECONDS:-120}))
  while [[ "$(adb -s emulator-5554 get-state 2>/dev/null | tr -d '\r')" != device ]]; do
    if (( SECONDS >= deadline )); then return 1; fi
    sleep 1
  done
}

cd flutter_app
for attempt in 1 2; do
  drive_status=0
  run_drive || drive_status=$?
  if [[ "$drive_status" -eq 0 ]]; then break; fi
  collect_diagnostics || true
  # 124: stopped at the limit; 137: needed SIGKILL. Only a hang or a lost emulator is retried, never a test failure.
  if [[ "$attempt" -eq 1 && ( "$drive_status" -eq 124 || "$drive_status" -eq 137 ) ]]; then
    echo "::warning::flutter drive hung for ${drive_timeout}s; retrying once."
    continue
  fi
  if [[ "$attempt" -eq 1 ]] && emulator_lost_and_back; then
    echo '::warning::The emulator went offline before any test result; it is back, retrying once.'
    continue
  fi
  exit "$drive_status"
done
grep -F 'ANDROID_JNI_JOB_IDENTITY: defaults=2 distinct=true state=failed audio=none' ../.reports/tts-preferences/android-inference.log
if [[ "$mode" == full ]]; then
  grep -F 'ANDROID_FABER_ABI_TRANSLATION: model=pt_BR-faber-medium' ../.reports/tts-preferences/android-inference.log
fi
