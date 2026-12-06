#!/bin/sh
# Values for the sccache hooks in mise.toml [env]. sccache is opt-in by presence:
# nothing changes on a host (or CI runner) where it is not installed.
#
#   sh scripts/rust_cache_env.sh wrapper   # absolute sccache path, or empty
#   sh scripts/rust_cache_env.sh size      # cache cap: 10G on macOS, 20G elsewhere
#
# EPUB2MP3_SCCACHE=0 turns it off for one command. An RUSTC_WRAPPER already set by
# the caller is kept as it is. POSIX sh only: mise renders [env] before any mise
# tool (including Ruby) is on PATH, so this must not depend on one.
set -u

case "${1:-}" in
  wrapper)
    if [ -n "${RUSTC_WRAPPER:-}" ]; then
      printf '%s\n' "$RUSTC_WRAPPER"
    elif [ "${EPUB2MP3_SCCACHE:-}" = 0 ]; then
      printf '\n'
    else
      found="$(command -v sccache 2>/dev/null || true)"
      if [ -z "$found" ] && [ -x "${MISE_DATA_DIR:-$HOME/.local/share/mise}/shims/sccache" ]; then
        found="${MISE_DATA_DIR:-$HOME/.local/share/mise}/shims/sccache"
      fi
      case "$found" in /*) printf '%s\n' "$found" ;; *) printf '\n' ;; esac
    fi
    ;;
  size)
    case "${SCCACHE_CACHE_SIZE:-}" in
      [1-9]|[1-9]*[0-9KMGT]) printf '%s\n' "$SCCACHE_CACHE_SIZE" ;;
      *) if [ "$(uname -s)" = Darwin ]; then printf '10G\n'; else printf '20G\n'; fi ;;
    esac
    ;;
  *)
    echo 'Usage: rust_cache_env.sh wrapper|size' >&2
    exit 2
    ;;
esac
