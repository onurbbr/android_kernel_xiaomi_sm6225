#!/usr/bin/env bash
# Fetch the pinned upstream sources and apply the local patch series.
#
#   scripts/fetch-sources.sh [--root kernelsu-next|none]
#                          [--features LIST] [--ack-ref REF]
#                          [--workspace DIR] [--source-cache DIR]
#                          [--pull|--no-pull] [--list-cache] [--keep]
#
# Produces, under the workspace directory (default: ./workspace):
#   common/     Linux 6.18 ACK at the pinned ref, with patches/kernel applied
#   soc/        OnePlus SM8850 driver subset, with patches/vendor/soc applied
#   techpacks/vendor/qcom/opensource/
#               the OPPO khaje module trees, with patches/vendor/techpacks applied
#   xiaomi/     the board extras, copied from patches/xiaomi
#
# The repositories are cached outside the workspace, in <repository>/sources/repos
# by default, and shared by every workspace, so a second build tree does not
# download them again. The cache holds upstream content only; patches are
# applied to the exported copy in the workspace.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=config/sources.env
. "$ROOT/configs/sources.env"
# shellcheck source=lib/manifest.sh
. "$ROOT/scripts/lib/manifest.sh"
# shellcheck source=lib/sourcecache.sh
. "$ROOT/scripts/lib/sourcecache.sh"

WORKSPACE="$ROOT/workspace"
ACK_REF_REQUEST=""
ROOT_FLAVOR="none"
FEATURES="none"
KEEP=0
FORCE_PULL=0
LIST_CACHE=0

usage() {
  cat <<'EOF'
usage: scripts/fetch-sources.sh [options]

  --root NAME        root implementation: kernelsu-next or none (default: none)
  --features LIST    comma-separated feature groups to apply on top of the
                     device series: susfs, bbg, networking, droidspaces,
                     usb-arsenal, ntsync, unicode-fix, performance, misc,
                     nomount. `all` selects every one, `none` (the
                     default) selects nothing. susfs needs a root.
  --ack-ref REF      fetch this ACK ref instead of the pinned one (the commit
                     pin is then not checked; run check-patches.sh first)
  --workspace DIR    where to build the source trees (default: ./workspace)
  --source-cache DIR keep the upstream clones here (default: ./sources).
                     The cache is shared by every workspace; a new workspace
                     reuses it instead of downloading the trees again.
  --pull             refresh the cached clones from their remotes before use.
                     Only a branch pin (--ack-ref) needs this: every other pin
                     is an exact commit.
  --no-pull          do not refresh (the default; --ack-ref still refreshes).
  --list-cache       print the cached repositories and exit.
  --keep             suppress the workspace size summary
  -h, --help         this text
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT_FLAVOR="$2"; shift 2 ;;
    --features) FEATURES="$2"; shift 2 ;;
    --ack-ref) ACK_REF_REQUEST="$2"; shift 2 ;;
    --workspace) WORKSPACE="$2"; shift 2 ;;
    --source-cache) SOURCE_CACHE="$2"; shift 2 ;;
    --pull) FORCE_PULL=1; shift ;;
    --no-pull) FORCE_PULL=0; shift ;;
    --list-cache) LIST_CACHE=1; shift ;;
    --keep) KEEP=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

manifest_root_valid "$ROOT_FLAVOR" >/dev/null || exit 2
FEATURES="$(features_normalize "$FEATURES")" || exit 2
features_validate "$ROOT_FLAVOR" "$FEATURES" || exit 2

ACK_REF="${ACK_REF_REQUEST:-$ACK_REF}"

# A workspace made by an older revision kept its clones in <workspace>/.cache
# as .cache/<name>. Adopt those entries into the shared cache instead of
# downloading two gigabytes again, then leave them where the new layout looks.
if [ -z "${SOURCE_CACHE:-}" ] && [ ! -d "$ROOT/sources/repos" ] \
   && [ -d "$WORKSPACE/.cache/common" ]; then
  mkdir -p "$ROOT/sources/repos"
  for old_dir in common ksun soc techpacks touch; do
    if [ -d "$WORKSPACE/.cache/$old_dir" ] && [ ! -e "$ROOT/sources/repos/$old_dir" ]; then
      mv "$WORKSPACE/.cache/$old_dir" "$ROOT/sources/repos/$old_dir"
    fi
  done
  rmdir "$WORKSPACE/.cache" 2>/dev/null || true
fi

if [ "$LIST_CACHE" = 1 ]; then
  cache_summary
  exit 0
fi

mkdir -p "$(source_cache_root)/repos"

# A branch pin can move, so it is always refreshed before use; a commit pin
# cannot, so the cached copy is used as it is unless --pull was given.
if [ -n "$ACK_REF_REQUEST" ]; then
  FORCE_PULL=1
fi

# A marker from an earlier run says "this workspace is complete and matches the
# series". Drop it now: if this run dies half way, no marker is left behind and
# build.sh refuses the partial tree instead of packaging it.
rm -f "$WORKSPACE/.selection"

manifest_validate || {
  echo "ERROR: patches/features/series is not usable; see the messages above" >&2
  exit 1
}

log() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# KernelSU-Next works out the version it reports from its own git history:
# major * 30000 + the number of commits on its base branch. A vendored tree
# has no history, so the driver falls back to "1" and "v0.0.1".
#
# The fix is the one the GKI_KernelSU_SUSFS project applies, minus its
# unshallow step: the numbers are computed from the pinned commit, at fetch
# time, and written into the Kbuild the patch has just produced. Writing them
# by hand is what this replaces — a hand-written count goes stale the moment
# the pin moves.
ksu_pin_version() {
  local group="$1"
  local dir="$WORKSPACE/common/drivers/kernelsu"
  local prefix repo repo_url commit branch base count tag

  [ -d "$dir" ] || return 0

  # The two root groups come from two repositories; the version the driver
  # reports must be the one the manager built from that repository expects.
  case "$group" in
    kernelsu)      prefix=FEATURE_KERNELSU ;;
    kernelsu-susfs) prefix=FEATURE_KERNELSU_SUSFS ;;
    *) die "kernelsu: unknown root group '$group'" ;;
  esac
  eval "repo_url=\${${prefix}_REMOTE:-}"
  eval "commit=\${${prefix}_COMMIT:-}"
  eval "branch=\${${prefix}_BRANCH:-dev}"

  repo="$(source_repo_path "${group/kernelsu/ksun}")"

  if [ -z "$repo_url" ] || [ -z "$commit" ]; then
    die "kernelsu: ${prefix}_REMOTE and ${prefix}_COMMIT must be set in configs/sources.env"
  fi

  if [ ! -d "$repo/.git" ]; then
    log "kernelsu: cloning $repo_url for the version count"
    rm -rf "$repo"
    git clone -q --filter=blob:none --no-checkout "$repo_url" "$repo" \
      || die "kernelsu: cannot clone $repo_url"
  elif ! git -C "$repo" cat-file -e "$commit^{commit}" 2>/dev/null; then
    git -C "$repo" fetch -q --filter=blob:none origin "$commit" \
      || die "kernelsu: cannot fetch $commit from $repo_url"
  fi

  if ! git -C "$repo" rev-parse -q --verify "$commit^{commit}" >/dev/null; then
    die "kernelsu: $commit is not a commit in $repo_url"
  fi

  # The merge base is measured against the upstream branch tip, so refresh the
  # remote-tracking ref: a cache populated before a pin moved still points at
  # the old tip and would report the previous version code. Best effort, so an
  # offline rebuild keeps the cached ref instead of failing.
  if ! git -C "$repo" fetch -q --filter=blob:none origin \
      "+refs/heads/$branch:refs/remotes/origin/$branch" 2>/dev/null; then
    log "kernelsu: could not refresh origin/$branch, using the cached ref"
  fi

  # If the pinned commit is not connected to the upstream branch (pinned from a
  # fork point, say), count from the commit itself rather than guessing.
  base=$(git -C "$repo" merge-base "$commit" "refs/remotes/origin/$branch" 2>/dev/null) \
    || base="$commit"
  count=$(git -C "$repo" rev-list --count "$base")
  tag=$(git -C "$repo" describe --tags --abbrev=0 "$base" 2>/dev/null) || tag=""

  case "$count" in
    ''|*[!0-9]*) die "kernelsu: could not count the commits at $base" ;;
  esac
  [ -n "$tag" ] || die "kernelsu: no tag at or before $base; cannot name the version"

  python3 - "$dir/Kbuild" "$((30000 + count))" "$count" "$tag" <<'PY' || die "kernelsu: the Kbuild does not look like the one this expects"
import sys
path, version, count, tag = sys.argv[1:5]
text = open(path).read()
pairs = [
    ("KSU_VERSION_FALLBACK := 1", "KSU_VERSION_FALLBACK := " + version),
    ('$(warning "KSU_GIT_VERSION not defined! It is better to make KernelSU-Next a git repository!")',
     "# tapas build: the version comes from the pinned commit (scripts/fetch-sources.sh)"),
    ("$(info -- KernelSU-Next version fallback: $(KSU_VERSION_FALLBACK))",
     "$(info -- KernelSU-Next version (pinned): $(KSU_VERSION_FALLBACK))"),
    ("KSU_VERSION_TAG_FALLBACK := v0.0.1", "KSU_VERSION_TAG_FALLBACK := " + tag),
    ('$(warning "KSU_VERSION_TAG not defined! It is better to make KernelSU-Next a git submodule!")',
     "# tapas build: the tag comes from the pinned commit (scripts/fetch-sources.sh)"),
    ("$(info -- KernelSU-Next tag fallback: $(KSU_VERSION_TAG_FALLBACK))",
     "$(info -- KernelSU-Next tag (pinned): $(KSU_VERSION_TAG_FALLBACK))"),
]
for old, new in pairs:
    if old not in text:
        sys.exit("missing: " + old)
    text = text.replace(old, new, 1)
open(path, "w").write(text)
PY
  log "kernelsu: version $((30000 + count)), tag $tag (from ${commit:0:12} on $branch)"
}

# ------------------------------------------------------------ tree patches ---
# git apply resolves the paths in a patch against the *repository root* when
# the target directory sits inside a git repository, and then quietly skips
# every file it cannot find there while still exiting 0. The workspace lives
# inside this repository by default, so `git -C workspace/soc apply` applied
# nothing and reported success, and the build later failed on an unpatched
# tree. Hiding the enclosing repository makes git apply use the ordinary
# working-directory semantics it uses outside a repository.
apply_tree_patch() { # dir label patch
  local dir="$1" label="$2" p="$3" out
  out=$(GIT_CEILING_DIRECTORIES="$(dirname "$dir")" \
        git -C "$dir" apply -p2 --verbose --whitespace=nowarn "$p" 2>&1) || {
    printf '%s\n' "$out" >&2
    die "$label: ${p##*/} does not apply"
  }
  # A skip is not an error to git apply, so it has to be made one here.
  if printf '%s\n' "$out" | grep -q '^Skipped patch'; then
    printf '%s\n' "$out" | grep '^Skipped patch' | sed -n '1,5p' >&2
    die "$label: ${p##*/} patched nothing (git apply skipped the files)"
  fi
}

# ---------------------------------------------------------------- kernel ---
fetch_kernel() {
  local dir ref="$ACK_REF" want
  dir="$(source_repo_path common)"
  mkdir -p "$(dirname "$dir")"
  cache_usable "$dir" || cache_discard "$dir" kernel

  if [ -n "$ACK_REF_REQUEST" ]; then
    # A branch pin: its head can move, so the cached clone is refreshed first.
    log "kernel: fetching $ref (override)"
    if [ -d "$dir/.git" ]; then
      git -C "$dir" fetch --depth 1 origin "refs/heads/$ref:refs/remotes/origin/$ref" \
        || die "kernel: cannot fetch $ref from $ACK_REMOTE"
    else
      git clone --depth 1 --branch "$ref" "$ACK_REMOTE" "$dir" \
        || die "kernel: cannot clone $ref from $ACK_REMOTE"
    fi
    want=$(git -C "$dir" rev-parse "refs/remotes/origin/$ref")
  else
    want="$ACK_COMMIT"
    if cache_has "$dir" "$want"; then
      log "kernel: cached $want"
      [ "$FORCE_PULL" = 1 ] && cache_refresh "$dir" kernel
    else
      [ "$FORCE_PULL" = 1 ] && cache_refresh "$dir" kernel
      if [ ! -d "$dir/.git" ]; then
        log "kernel: cloning $ACK_REF"
        git clone --depth 1 --branch "$ACK_REF" "$ACK_REMOTE" "$dir" \
          || die "kernel: cannot clone $ACK_REF from $ACK_REMOTE"
      fi
      if ! git -C "$dir" cat-file -e "$want^{commit}" 2>/dev/null; then
        log "kernel: fetching the pinned commit"
        git -C "$dir" fetch --depth 1 origin "$want" \
          || die "kernel: cannot fetch $want from $ACK_REMOTE"
      fi
    fi
  fi

  if ! cache_has "$dir" "$want"; then
    git -C "$dir" checkout -q --detach "$want" \
      || die "kernel: cannot check out $want in the cache"
  fi
  [ "$(cache_commit "$dir")" = "$want" ] \
    || die "kernel: the cache is at $(cache_commit "$dir"), expected $want"

  local sub
  sub=$(sed -n 's/^SUBLEVEL = //p' "$dir/Makefile" | head -n 1)
  log "kernel: Linux 6.18.$sub at $(git -C "$dir" rev-parse --short HEAD)"
  if [ -z "$ACK_REF_REQUEST" ] && [ "$sub" != "${ACK_VERSION#6.18.}" ]; then
    die "kernel: expected 6.18.${ACK_VERSION#6.18.}, got 6.18.$sub"
  fi

  # The release string names this repository's HEAD and the number of commits
  # above the imported tree, so the history is made reproducible: fixed
  # identity, the Android release's own date on the import, and the patch
  # author's date as the commit date. Without that, two fetches of the same
  # pins would report different versions.
  local cdate
  cdate=$(git -C "$dir" log -1 --format=%cD HEAD)
  rm -rf "$WORKSPACE/common"
  cache_export "$dir" "$WORKSPACE/common"
  git -C "$WORKSPACE/common" init -q
  git -C "$WORKSPACE/common" add -A
  GIT_AUTHOR_DATE="$cdate" GIT_COMMITTER_DATE="$cdate" \
    git -C "$WORKSPACE/common" -c user.name="tapas build" -c user.email="build@localhost" \
    commit -q -m "upstream $ref"
  log "kernel: applying $(ls "$ROOT"/patches/kernel/*.patch | wc -l) patches"
  if ! git -C "$WORKSPACE/common" -c user.name="tapas build" -c user.email="build@localhost" \
      am --quiet --committer-date-is-author-date "$ROOT"/patches/kernel/*.patch; then
    git -C "$WORKSPACE/common" am --abort 2>/dev/null || true
    die "kernel: the patch series does not apply to $ref; run scripts/check-patches.sh --ref $ref"
  fi

  # Groups in series order: the always list, the root group if one was
  # chosen, then the selected features.
  local name dir p applied
  for name in $(groups_for "$ROOT_FLAVOR" "$FEATURES"); do
    dir="$ROOT/patches/features/$name"
    applied=0
    while IFS= read -r p; do
      log "feature $name: ${p##*/}"
      git -C "$WORKSPACE/common" apply -p1 --whitespace=nowarn "$p" \
        || die "feature $name: ${p##*/} does not apply"
      applied=$((applied + 1))
    done < <(find "$dir" -maxdepth 1 -type f -name '*.patch' | LC_ALL=C sort)
    if [ -d "$dir/install" ]; then
      log "feature $name: installing the tree"
      cp -a "$dir/install/." "$WORKSPACE/common/"
      applied=$((applied + 1))
    fi
    # A group may legitimately be a fragment alone (in-tree drivers, config).
    [ "$applied" -gt 0 ] || [ -f "$dir/fragment" ] \
      || die "feature $name: the group is empty"
  done

  ksu_pin_version "$(manifest_root_group "$ROOT_FLAVOR" "$FEATURES")"

  # Commit the feature layer. setlocalversion appends "+" to a dirty tree
  # whatever LOCALVERSION_AUTO says, and the kernel release must carry the
  # stock string alone.
  if [ -n "$(git -C "$WORKSPACE/common" status --porcelain)" ]; then
    local fdate
    fdate=$(git -C "$WORKSPACE/common" log -1 --format=%cD)
    git -C "$WORKSPACE/common" add -A
    GIT_AUTHOR_DATE="$fdate" GIT_COMMITTER_DATE="$fdate" \
      git -C "$WORKSPACE/common" -c user.name="tapas build" -c user.email="build@localhost" \
      commit -q -m "groups: root=$ROOT_FLAVOR features=${FEATURES:-none}"
  fi
}

# ------------------------------------------------------------------- soc ---
fetch_soc() {
  local dir
  dir="$(source_repo_path soc)"
  mkdir -p "$(dirname "$dir")"
  cache_usable "$dir" || cache_discard "$dir" soc
  [ "$FORCE_PULL" = 1 ] && cache_refresh "$dir" soc

  if cache_has "$dir" "$SOC_COMMIT"; then
    log "soc: cached $SOC_COMMIT"
  else
    if [ ! -d "$dir/.git" ]; then
      log "soc: cloning OnePlus SM8850 at ${SOC_COMMIT:0:12}"
      git clone --depth 1 --filter=blob:none --no-checkout "$SOC_REMOTE" "$dir" \
        || die "soc: cannot clone $SOC_REMOTE"
    fi
    log "soc: fetching ${SOC_COMMIT:0:12}"
    git -C "$dir" fetch --depth 1 origin "$SOC_COMMIT" \
      || die "soc: cannot fetch $SOC_COMMIT"
    git -C "$dir" checkout -q --detach "$SOC_COMMIT" \
      || die "soc: cannot check out $SOC_COMMIT"
  fi
  [ "$(cache_commit "$dir")" = "$SOC_COMMIT" ] \
    || die "soc: the cache is at $(cache_commit "$dir"), expected $SOC_COMMIT"

  rm -rf "$WORKSPACE/soc"
  cache_export "$dir" "$WORKSPACE/soc"
  log "soc: applying the local state patch"
  local sp
  for sp in "$ROOT"/patches/vendor/soc/*.patch; do
    apply_tree_patch "$WORKSPACE/soc" soc "$sp"
  done
  [ -f "$WORKSPACE/soc/Kbuild" ] \
    || die "soc: the patch series did not create Kbuild"
}

# ------------------------------------------------------------- techpacks ---
fetch_techpacks() {
  local dir
  dir="$(source_repo_path techpacks)"
  mkdir -p "$(dirname "$dir")"
  cache_usable "$dir" || cache_discard "$dir" techpacks
  [ "$FORCE_PULL" = 1 ] && cache_refresh "$dir" techpacks

  if cache_has "$dir" "$TECHPACK_COMMIT"; then
    log "techpacks: cached ${TECHPACK_COMMIT:0:12}"
  else
    if [ ! -d "$dir/.git" ]; then
      log "techpacks: sparse clone of OPPO $TECHPACK_REF at ${TECHPACK_COMMIT:0:12}"
      git clone --depth 1 --filter=blob:none --sparse --branch "$TECHPACK_REF" \
        "$TECHPACK_REMOTE" "$dir" || die "techpacks: cannot clone $TECHPACK_REMOTE"
      git -C "$dir" sparse-checkout set "$TECHPACK_SPARSE"
    fi
    if ! git -C "$dir" cat-file -e "$TECHPACK_COMMIT^{commit}" 2>/dev/null; then
      log "techpacks: fetching ${TECHPACK_COMMIT:0:12}"
      git -C "$dir" fetch --depth 1 origin "$TECHPACK_COMMIT" \
        || die "techpacks: cannot fetch $TECHPACK_COMMIT"
    fi
    git -C "$dir" checkout -q --detach "$TECHPACK_COMMIT" \
      || die "techpacks: cannot check out $TECHPACK_COMMIT"
  fi
  [ "$(cache_commit "$dir")" = "$TECHPACK_COMMIT" ] \
    || die "techpacks: the cache is at $(cache_commit "$dir"), expected $TECHPACK_COMMIT"
  # The vendor code hardcodes paths such as
  # ../../../../vendor/qcom/opensource/<tree>/... relative to the module
  # directory, so the trees are fetched under exactly that nesting.
  local tproot="$WORKSPACE/techpacks/vendor/qcom/opensource"
  rm -rf "$WORKSPACE/techpacks"
  mkdir -p "$tproot"
  local d
  for d in "$dir/$TECHPACK_SPARSE"/*/; do
    case " $TECHPACK_SKIP " in
      *" $(basename "$d") "*) continue ;;
    esac
    rsync -a "$d" "$tproot/$(basename "$d")/"
  done
  log "techpacks: applying the tree patches"
  local p tree
  for p in "$ROOT"/patches/vendor/techpacks/*.patch; do
    tree="$(basename "$p" .patch)"
    # touch-drivers comes from its own repository; fetch_touch() handles it.
    [ "$tree" = touch-drivers ] && continue
    [ -d "$tproot/$tree" ] || die "techpacks: $tree missing from the OPPO checkout"
    apply_tree_patch "$tproot/$tree" "techpacks/$tree" "$p"
  done
}

# ----------------------------------------------------------------- touch ---
fetch_touch() {
  local dir
  dir="$(source_repo_path touch)"
  mkdir -p "$(dirname "$dir")"
  cache_usable "$dir" || cache_discard "$dir" touch
  [ "$FORCE_PULL" = 1 ] && cache_refresh "$dir" touch

  if cache_has "$dir" "$TOUCH_COMMIT"; then
    log "touch: cached ${TOUCH_COMMIT:0:12}"
  else
    if [ ! -d "$dir/.git" ]; then
      log "touch: sparse clone at ${TOUCH_COMMIT:0:12}"
      git clone --depth 1 --filter=blob:none --sparse --no-checkout "$TOUCH_REMOTE" "$dir" \
        || die "touch: cannot clone $TOUCH_REMOTE"
      git -C "$dir" sparse-checkout set "$TOUCH_SPARSE"
    fi
    log "touch: fetching ${TOUCH_COMMIT:0:12}"
    git -C "$dir" fetch --depth 1 origin "$TOUCH_COMMIT" \
      || die "touch: cannot fetch $TOUCH_COMMIT"
    git -C "$dir" checkout -q --detach "$TOUCH_COMMIT" \
      || die "touch: cannot check out $TOUCH_COMMIT"
  fi
  [ "$(cache_commit "$dir")" = "$TOUCH_COMMIT" ] \
    || die "touch: the cache is at $(cache_commit "$dir"), expected $TOUCH_COMMIT"
  local tproot="$WORKSPACE/techpacks/vendor/qcom/opensource"
  mkdir -p "$tproot"
  rm -rf "$tproot/touch-drivers"
  cache_export "$dir/$TOUCH_SPARSE" "$tproot/touch-drivers"
  log "touch: applying the local state patch"
  apply_tree_patch "$tproot/touch-drivers" touch \
    "$ROOT/patches/vendor/techpacks/touch-drivers.patch"
}

# ---------------------------------------------------------------- xiaomi ---
fetch_xiaomi() {
  log "xiaomi: copying the board extras"
  rm -rf "$WORKSPACE/xiaomi"
  mkdir -p "$WORKSPACE/xiaomi"
  rsync -a "$ROOT/patches/xiaomi/" "$WORKSPACE/xiaomi/"
}

fetch_kernel
fetch_soc
fetch_techpacks
fetch_touch
fetch_xiaomi

state_write "$WORKSPACE" "$ROOT_FLAVOR" "$FEATURES"
log "selection: --root $ROOT_FLAVOR --features ${FEATURES:-none} (Linux 6.18.$(state_field "$WORKSPACE" 4), $(manifest_hash "$ROOT_FLAVOR" "$FEATURES" | cut -c1-12))"

if [ "$KEEP" = 0 ]; then
  log "sources ready in $WORKSPACE"
  du -sh "$WORKSPACE"/* 2>/dev/null || true
fi
cache_summary
