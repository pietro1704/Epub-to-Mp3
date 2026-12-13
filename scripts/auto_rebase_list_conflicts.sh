#!/usr/bin/env bash
# Rebases a conflicting (DIRTY) PR whose only conflicts are the sorted one-per-line class lists,
# resolving each list by sorted union, and pushes it with --force-with-lease.
#
#   scripts/auto_rebase_list_conflicts.sh [--dry-run] <pr-number>
#
# Union rule per list: entries of both sides, minus entries either side removed from the common
# ancestor. Header comments come from the base branch. Any other conflicted file aborts with
# exit 2 and touches nothing. Works in a temporary worktree; the current checkout is not changed.
# Compatible with macOS /bin/bash 3.2 (no mapfile, no associative arrays).
set -eu

LISTS=".github/ios-simulator-test-classes.txt
.github/macos-test-classes.txt
.github/xctest-no-job-exclusions.txt
.github/ios-simulator-test-exclusions.txt"
REMOTE="${AUTO_REBASE_REMOTE:-origin}"

dry_run=0
pr=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) pr="$arg" ;;
  esac
done
[ -n "$pr" ] || { echo "usage: $0 [--dry-run] <pr-number>" >&2; exit 64; }

info=$(gh pr view "$pr" --json headRefName,baseRefName,mergeStateStatus,isCrossRepository \
  -q '[.headRefName,.baseRefName,.mergeStateStatus,(.isCrossRepository|tostring)]|join("\t")')
head=$(printf '%s' "$info" | cut -f1)
base=$(printf '%s' "$info" | cut -f2)
state=$(printf '%s' "$info" | cut -f3)
cross=$(printf '%s' "$info" | cut -f4)
[ "$state" = "DIRTY" ] || { echo "PR #$pr is $state, not DIRTY: nothing to do"; exit 0; }
[ "$cross" = "false" ] || { echo "PR #$pr comes from a fork: not pushing to it" >&2; exit 2; }

git fetch -q "$REMOTE" "$base" "$head"
expected=$(git rev-parse "$REMOTE/$head")
work=$(mktemp -d "${TMPDIR:-/tmp}/auto-rebase.XXXXXX")
trap 'git worktree remove --force "$work/tree" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
git worktree add -q --detach "$work/tree" "$REMOTE/$head"
cd "$work/tree"

is_list() { printf '%s\n' "$LISTS" | grep -Fxq -- "$1"; }

entries() { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' | LC_ALL=C sort -u; }

resolve_list() {
  file="$1"
  git show ":1:$file" 2>/dev/null | entries > "$work/base" || : > "$work/base"
  git show ":2:$file" 2>/dev/null | entries > "$work/ours" || : > "$work/ours"
  git show ":3:$file" 2>/dev/null | entries > "$work/theirs" || : > "$work/theirs"
  LC_ALL=C comm -23 "$work/base" "$work/ours" > "$work/removed"
  LC_ALL=C comm -23 "$work/base" "$work/theirs" >> "$work/removed"
  LC_ALL=C sort -u "$work/removed" -o "$work/removed"
  cat "$work/ours" "$work/theirs" | LC_ALL=C sort -u | LC_ALL=C comm -23 - "$work/removed" > "$work/union"
  { git show ":2:$file" 2>/dev/null | grep -e '^[[:space:]]*#' || true; cat "$work/union"; } > "$file"
  git add -- "$file"
}

if git rebase "$REMOTE/$base" >/dev/null 2>&1; then
  echo "PR #$pr rebased without conflicts"
else
  rounds=0
  while [ -d "$(git rev-parse --git-path rebase-merge)" ] || [ -d "$(git rev-parse --git-path rebase-apply)" ]; do
    rounds=$((rounds + 1))
    [ "$rounds" -le 200 ] || { echo "too many rebase steps" >&2; git rebase --abort; exit 2; }
    conflicted=$(git diff --name-only --diff-filter=U)
    [ -n "$conflicted" ] || { echo "rebase stopped without a conflict to resolve" >&2; git rebase --abort; exit 2; }
    for file in $conflicted; do
      if ! is_list "$file"; then
        echo "PR #$pr also conflicts in $file: resolve by hand" >&2
        git rebase --abort
        exit 2
      fi
    done
    for file in $conflicted; do resolve_list "$file"; done
    GIT_EDITOR=true git rebase --continue >/dev/null 2>&1 || true
  done
  echo "PR #$pr: list conflicts resolved by sorted union in $rounds step(s)"
fi

echo "result: $(git rev-list --count "$REMOTE/$base..HEAD") commit(s) on $REMOTE/$base"
if [ "$dry_run" = 1 ]; then
  echo "dry run: not pushing $head"
  exit 0
fi
git push --force-with-lease="refs/heads/$head:$expected" "$REMOTE" "HEAD:refs/heads/$head"
echo "pushed $head"
