#!/usr/bin/env bash
# KernelSU-Next version resolution shared by fetch-sources.sh and build.sh.
#
# KernelSU-Next reports its version as
#
#   30000 + git rev-list --count $(git merge-base <pin> origin/<branch>)
#
# and a vendored tree has no git history, so the number is derived from the
# pin in configs/sources.env and written into the driver's Kbuild at fetch
# time. build.sh uses the same helpers before a build to check that the
# workspace carries the version its pin says it should.
#
# Sourced (not executed) after configs/sources.env and sourcecache.sh.

# ksu_pin_setup <group>
# Resolve the cache repository, pinned commit and branch for a root group and
# make sure the cache has the commit and a fresh origin/<branch> ref. Sets
# KSU_PIN_REMOTE, KSU_PIN_COMMIT, KSU_PIN_BRANCH and KSU_PIN_REPO. Returns
# nonzero with a message on stderr when the pin cannot be resolved.
ksu_pin_setup() {
  local group="${1:-}" prefix repo_url commit branch repo

  case "$group" in
    kernelsu)       prefix=FEATURE_KERNELSU ;;
    kernelsu-susfs) prefix=FEATURE_KERNELSU_SUSFS ;;
    '') return 0 ;;
    *)
      printf 'kernelsu: unknown root group '\''%s'\''\n' "$group" >&2
      return 1 ;;
  esac

  eval "repo_url=\${${prefix}_REMOTE:-}"
  eval "commit=\${${prefix}_COMMIT:-}"
  eval "branch=\${${prefix}_BRANCH:-dev}"

  if [ -z "$repo_url" ] || [ -z "$commit" ]; then
    printf 'kernelsu: %s_REMOTE and %s_COMMIT must be set in configs/sources.env\n' \
      "$prefix" "$prefix" >&2
    return 1
  fi

  repo="$(source_repo_path "${group/kernelsu/ksun}")"

  if [ ! -d "$repo/.git" ]; then
    printf '==> kernelsu: cloning %s for the version count\n' "$repo_url"
    rm -rf "$repo"
    if ! git clone -q --filter=blob:none --no-checkout "$repo_url" "$repo"; then
      printf 'kernelsu: cannot clone %s\n' "$repo_url" >&2
      return 1
    fi
  elif ! git -C "$repo" cat-file -e "$commit^{commit}" 2>/dev/null; then
    printf '==> kernelsu: fetching %s for the version count\n' "$commit"
    if ! git -C "$repo" fetch -q --filter=blob:none origin "$commit"; then
      printf 'kernelsu: cannot fetch %s from %s\n' "$commit" "$repo_url" >&2
      return 1
    fi
  fi

  if ! git -C "$repo" rev-parse -q --verify "$commit^{commit}" >/dev/null 2>&1; then
    printf 'kernelsu: %s is not a commit in %s\n' "$commit" "$repo_url" >&2
    return 1
  fi

  # The cached origin/<branch> ref can lag behind a moved pin; without this a
  # cache populated before the pin moved reports the previous version code.
  # Best effort, so an offline rebuild keeps the cached ref instead of failing.
  if ! git -C "$repo" fetch -q --filter=blob:none origin \
      "+refs/heads/$branch:refs/remotes/origin/$branch" 2>/dev/null; then
    printf '==> kernelsu: could not refresh origin/%s, using the cached ref\n' "$branch" >&2
  fi

  KSU_PIN_REMOTE="$repo_url"
  KSU_PIN_COMMIT="$commit"
  KSU_PIN_BRANCH="$branch"
  KSU_PIN_REPO="$repo"
  return 0
}

# ksu_pin_compute
# With the ksu_pin_setup result in KSU_PIN_*, compute the version and tag.
# Sets KSU_PIN_BASE, KSU_PIN_COUNT, KSU_PIN_TAG and KSU_PIN_VERSION.
ksu_pin_compute() {
  local base count tag

  # If the pinned commit is not connected to the upstream branch (pinned from
  # a fork point, say), count from the commit itself rather than guessing.
  if git -C "$KSU_PIN_REPO" merge-base "$KSU_PIN_COMMIT" \
      "refs/remotes/origin/$KSU_PIN_BRANCH" >/dev/null 2>&1; then
    base=$(git -C "$KSU_PIN_REPO" merge-base "$KSU_PIN_COMMIT" \
      "refs/remotes/origin/$KSU_PIN_BRANCH")
  else
    base="$KSU_PIN_COMMIT"
  fi

  if ! count=$(git -C "$KSU_PIN_REPO" rev-list --count "$base" 2>/dev/null); then
    printf 'kernelsu: could not count the commits at %s\n' "$base" >&2
    return 1
  fi
  case "$count" in
    ''|*[!0-9]*)
      printf 'kernelsu: could not count the commits at %s\n' "$base" >&2
      return 1 ;;
  esac

  tag=$(git -C "$KSU_PIN_REPO" describe --tags --abbrev=0 "$base" 2>/dev/null) || tag=""
  if [ -z "$tag" ]; then
    printf 'kernelsu: no tag at or before %s; cannot name the version\n' "$base" >&2
    return 1
  fi

  KSU_PIN_BASE="$base"
  KSU_PIN_COUNT="$count"
  KSU_PIN_TAG="$tag"
  KSU_PIN_VERSION=$((30000 + count))
  return 0
}
