#!/usr/bin/env bash
# Source repository cache.
#
# Every external repository is cloned once into
#
#   $SOURCE_CACHE/repos/<name>
#
# and reused by every workspace. The cache only ever holds upstream content:
# a build checks out the pinned commit there, exports a clean copy (without
# .git) into the workspace, and applies the patch series to that copy. Nothing
# in this tree writes to the cache after it has been made, so a broken patch
# series can never poison the next build.
#
# SOURCE_CACHE defaults to <repository>/sources, which is git-ignored. Point it
# somewhere else (a faster disk, a CI cache mount) with SOURCE_CACHE=... or
# fetch-sources.sh --source-cache DIR. Changing the workspace no longer
# re-downloads two gigabytes of kernel.

source_cache_root() {
  printf '%s\n' "${SOURCE_CACHE:-$ROOT/sources}"
}

# source_repo_path <name> - where the cache keeps one repository.
source_repo_path() {
  printf '%s/repos/%s\n' "$(source_cache_root)" "$1"
}

# cache_commit <dir> - the commit the cache entry sits on, empty if unusable.
cache_commit() {
  git -C "$1" rev-parse HEAD 2>/dev/null || true
}

# cache_has <dir> <commit> - is the entry present and at that exact commit?
cache_has() {
  [ -d "$1/.git" ] || return 1
  [ "$(cache_commit "$1")" = "$2" ]
}

# cache_usable <dir> - a cache entry that can be fetched into: a git directory
# whose HEAD resolves. An interrupted clone leaves a .git that fails here and
# is thrown away rather than used.
cache_usable() {
  [ -d "$1/.git" ] || return 1
  [ -n "$(cache_commit "$1")" ]
}

# cache_discard <dir> <label> - remove an unusable entry and say why.
cache_discard() {
  if [ -e "$1" ]; then
    printf '==> %s: discarding an unusable cache entry (%s)\n' "$2" "$1"
    rm -rf "$1"
  fi
}

# cache_export <src> <dest> - copy the checkout into a workspace, no git data.
cache_export() {
  local src="$1" dest="$2"
  mkdir -p "$dest"
  rsync -a --exclude=.git "$src/" "$dest/"
}

# cache_refresh <dir> <label> - best-effort refresh from origin.
#
# Only needed when a build follows a branch instead of a commit (--ack-ref):
# every other pin is an exact commit, so the cached copy cannot go stale.
# A network failure warns and keeps the cache, which is what makes an offline
# rebuild possible.
cache_refresh() {
  local dir="$1" label="$2"
  [ -d "$dir/.git" ] || return 0
  if ! git -C "$dir" fetch --prune --tags --force origin >/dev/null 2>&1; then
    printf '==> %s: could not refresh from origin, using the cached copy\n' "$label"
  fi
}

# cache_summary - one line per cached repository, largest last.
cache_summary() {
  local root repo
  root="$(source_cache_root)"
  [ -d "$root/repos" ] || return 0
  printf '==> source cache: %s\n' "$root"
  for repo in "$root"/repos/*/; do
    [ -d "$repo/.git" ] || continue
    printf '    %-12s %-40s %s\n' \
      "$(basename "$repo")" \
      "$(cache_commit "$repo" | cut -c1-12)" \
      "$(du -sh "$repo" 2>/dev/null | cut -f1)"
  done
}
