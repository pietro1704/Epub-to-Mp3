#!/usr/bin/env bash
set -euo pipefail

# Piper is the default offline provider; minimal compatibility builds may opt out.
[[ "${CONVERTER_FFI_ENABLE_PIPER:-1}" == 1 ]] || exit 0

root="$(cd "$(dirname "$0")/.." && pwd)"
data_root="$root/target/espeak-data"
if [[ ! -d "$data_root" ]]; then
  echo "error: eSpeak NG host data is absent; run the Simulator FFI build with all Simulators shut down" >&2
  exit 1
fi

source="$(find "$data_root" -path '*/out/build/espeak-ng-data/phontab' -type f -print -quit | sed 's#/phontab$##')"
if [[ -z "$source" || ! -f "$source/phondata" ]]; then
  echo "error: host build did not produce complete eSpeak NG runtime data" >&2
  exit 1
fi
destination="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/espeak-ng-data"
# The Apple apps ship dictionaries only for these languages. Keep in sync with
# APPLE_PHONEME_LANGUAGES in crates/converter-core/src/model_catalog.rs.
shipped=" pt en es it fr de la el grc "
excluded=(-x '*.excluded')
stale=0
for dictionary in "$source"/*_dict; do
  [[ -e "$dictionary" ]] || continue
  name="${dictionary##*/}"
  [[ "$shipped" == *" ${name%_dict} "* ]] && continue
  excluded+=(-x "$name")
  [[ -e "$destination/$name" ]] && stale=1
done
# Compare bytes as well as directory entries; timestamps alone can hide changes.
# Preserve existing generated resources when the complete tree is unchanged.
if [[ "$stale" == 0 && -d "$destination" && ! -L "$destination" ]] &&
    diff -qr "${excluded[@]}" "$source" "$destination" >/dev/null 2>&1; then
  echo "eSpeak NG data unchanged; preserved existing resources"
  exit 0
fi
mkdir -p "$destination"
ditto "$source" "$destination"
# Prune only the app's copy; the host data stays complete for other packages.
for dictionary in "$destination"/*_dict; do
  [[ -e "$dictionary" ]] || continue
  name="${dictionary##*/}"
  [[ "$shipped" == *" ${name%_dict} "* ]] || rm -f "$destination/$name"
done
