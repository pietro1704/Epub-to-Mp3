#!/usr/bin/env bash
# Cheap local gates, chosen by the paths changed against origin/master. Run before every push:
#
#   scripts/prepush_fast.sh [--dry-run] [base-ref]
#
# Covers the guards that broke the most PRs: XCTest class coverage and duplicate guard, workflow YAML,
# tests of the touched scripts, Rails browser-runtime node tests, `flutter analyze`, and a quick
# Rust fmt + check of the touched crates. Typically about 2 minutes; builds no app and no model.
# --dry-run prints the selected gates and runs none. Compatible with macOS /bin/bash 3.2.
set -eu

dry_run=0
base="origin/master"
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) base="$arg" ;;
  esac
done

root=$(git rev-parse --show-toplevel)
cd "$root"
git rev-parse --verify -q "$base" >/dev/null || { echo "unknown base ref: $base" >&2; exit 64; }

changed=$( { git diff --name-only "$base...HEAD"; git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u)
[ -n "$changed" ] || { echo "prepush_fast: nothing changed against $base"; exit 0; }

has() { printf '%s\n' "$changed" | grep -Eq "$1"; }
mise_x() { if command -v mise >/dev/null 2>&1; then mise exec -- "$@"; else "$@"; fi; }

gates=""   # one "label<TAB>command" per line
add() { gates="${gates}$1	$2
"; }

# --- scripts touched: their own tests (scripts/foo.rb -> scripts/test_foo.rb) ---
script_tests=""
for path in $(printf '%s\n' "$changed" | grep -E '^scripts/[^/]+\.(rb|mjs|sh)$' || true); do
  name=$(basename "$path"); stem=${name%.*}
  case "$name" in test_*) candidate="$path" ;; *) candidate="" ;; esac
  if [ -z "$candidate" ]; then
    for ext in rb mjs; do [ -f "scripts/test_$stem.$ext" ] && candidate="scripts/test_$stem.$ext"; done
  fi
  [ -n "$candidate" ] && [ -f "$candidate" ] && script_tests="${script_tests}${candidate}
"
done
for test in $(printf '%s' "$script_tests" | sort -u); do
  case "$test" in
    *.rb) add "script test $test" "mise_x ruby $test" ;;
    *.mjs) add "script test $test" "mise_x node --test $test" ;;
  esac
done

# --- CI lists, workflows and XCTest sources: coverage, order, scope, YAML ---
if has '^(\.github/|ios/EpubToMp3/EpubToMp3Tests/|ios/EpubToMp3/Package\.swift)'; then
  add "XCTest class coverage and duplicate guard" "mise_x ruby scripts/test_xctest_class_coverage.rb"
  add "iOS Simulator list" "mise_x ruby scripts/test_ios_simulator_test_list.rb"
fi
if has '^\.github/'; then
  add "CI runtime scope" "mise_x ruby scripts/test_ci_runtime_scope.rb"
  add "workflow YAML" "mise_x ruby -ryaml -e 'Dir[\".github/workflows/*.yml\"].each { |p| YAML.parse_file(p) }'"
fi

# --- Rails browser runtime (node contract tests) ---
if has '^ruby_app/rails_gateway/'; then
  add "Rails browser-runtime node tests" "(cd ruby_app/rails_gateway && mise_x node --import ./browser_runtime/importmap_resolver.mjs --test --test-concurrency=2 'browser_runtime/*.test.mjs')"
fi

# --- Flutter ---
if has '^flutter_app/'; then
  add "flutter analyze" "(cd flutter_app && mise_x flutter analyze)"
fi

# --- Rust: format and a type check of each touched crate ---
if has '^(crates|native)/.*\.rs$|(^|/)Cargo\.(toml|lock)$'; then
  add "cargo fmt --check" "mise_x cargo fmt --all -- --check"
  crates=$(printf '%s\n' "$changed" | sed -n 's#^crates/\([^/]*\)/.*#\1#p' | sort -u)
  for crate in $crates; do
    add "cargo check $crate" "nice -n 15 mise_x cargo check -q --locked -p $crate --all-targets"
  done
fi

gates=$(printf '%s' "$gates" | awk -F'\t' '!seen[$2]++')
[ -n "$gates" ] || { echo "prepush_fast: no fast gate applies to the changed paths"; exit 0; }

failed=""
export -f mise_x 2>/dev/null || true
OLDIFS=$IFS; IFS='
'
for line in $gates; do
  IFS=$OLDIFS
  label=${line%%	*}; command=${line#*	}
  if [ "$dry_run" = 1 ]; then echo "would run: $label  [$command]"; IFS='
'; continue; fi
  echo "==> $label"
  if ! bash -c "$(declare -f mise_x); $command"; then failed="${failed}  - $label
"; fi
  IFS='
'
done
IFS=$OLDIFS

[ "$dry_run" = 1 ] && exit 0
if [ -n "$failed" ]; then
  printf 'prepush_fast FAILED:\n%s' "$failed" >&2
  exit 1
fi
echo "prepush_fast: all gates passed"
