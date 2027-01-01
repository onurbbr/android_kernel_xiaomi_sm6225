#!/usr/bin/env bash
# Dry-run the kernel patch series against an ACK ref.
#
#   scripts/check-patches.sh [--root R] [--features LIST] [--ref REF]
#                          [--remote URL] [--keep]
#
# Clones the ref into a temporary directory, applies patches/kernel with
# `git am --3way`, then the groups this selection applies, and stops at the
# first patch that conflicts, printing the patch and the files that need a
# hand resolution. The repository is never modified.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=config/sources.env
. "$ROOT/configs/sources.env"
# shellcheck source=lib/manifest.sh
. "$ROOT/scripts/lib/manifest.sh"
# shellcheck source=lib/ackconf.sh
. "$ROOT/scripts/lib/ackconf.sh"

ROOT_FLAVOR="none"
FEATURES="none"
REF="$ACK_REF"
REMOTE="$ACK_REMOTE"
KEEP=0

usage() {
  cat <<'EOF'
usage: scripts/check-patches.sh [options]

  --root NAME     root implementation: kernelsu-next or none (default: none)
  --features LIST comma-separated feature groups, `all` or `none` (default)
  --ref REF       ACK ref to test (default: the pin in sources.env)
  --remote URL    ACK remote to clone from
  --keep          keep the temporary checkout for inspection
  -h, --help      this text
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT_FLAVOR="$2"; shift 2 ;;
    --features) FEATURES="$2"; shift 2 ;;
    --ref) REF="$2"; shift 2 ;;
    --remote) REMOTE="$2"; shift 2 ;;
    --keep) KEEP=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

manifest_root_valid "$ROOT_FLAVOR" >/dev/null || exit 2
FEATURES="$(features_normalize "$FEATURES")" || exit 2
features_validate "$ROOT_FLAVOR" "$FEATURES" || exit 2

manifest_validate || {
  echo "ERROR: patches/features/series is not usable; see the messages above" >&2
  exit 1
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/tapas-check.XXXXXX")"
cleanup() { [ "$KEEP" = 1 ] || rm -rf "$TMP"; }
trap cleanup EXIT

echo "==> cloning $REF"
git clone --depth 1 --branch "$REF" "$REMOTE" "$TMP/common"

TARGET_VER=$(awk '
  /^VERSION = / { v = $3 }
  /^PATCHLEVEL = / { p = $3 }
  /^SUBLEVEL = / { s = $3 }
  END { print v "." p "." s }
' "$TMP/common/Makefile")
echo "==> target: Linux $TARGET_VER ($(git -C "$TMP/common" rev-parse --short HEAD))"
[ "$TARGET_VER" = "$ACK_VERSION" ] || echo "    (the pin is $ACK_VERSION at $ACK_COMMIT)"

GIT="git -C $TMP/common -c user.name=tapas-check -c user.email=check@localhost"

total=0
for p in "$ROOT"/patches/kernel/*.patch; do
  total=$((total + 1))
  name="$(basename "$p")"
  printf '  [%2d] %s\n' "$total" "$name"
  if ! $GIT am --3way --quiet "$p" 2>"$TMP/err"; then
    echo
    echo "CONFLICT in $name"
    sed 's/^/    /' "$TMP/err" | head -n 20
    files="$($GIT diff --name-only --diff-filter=U 2>/dev/null || true)"
    [ -n "$files" ] && { echo "    files needing a resolution:"; echo "$files" | sed 's/^/      /'; }
    echo
    echo "Resolve the files above on top of $REF, regenerate the patch, and"
    echo "update ACK_REF/ACK_COMMIT in configs/sources.env."
    exit 1
  fi
done

echo "==> all $total kernel patches apply cleanly to $REF"

applied=0
for name in $(groups_for "$ROOT_FLAVOR" "$FEATURES"); do
  dir="$ROOT/patches/features/$name"
  [ -d "$dir" ] || { echo "ERROR: group $name has no directory" >&2; exit 1; }
  group=0
  while read -r p; do
    before="$(git -C "$TMP/common" add -A && git -C "$TMP/common" write-tree)"
    if ! $GIT apply --check -v "$p" 2>"$TMP/err"; then
      echo
      echo "CONFLICT in group $name: $(basename "$p")"
      sed 's/^/    /' "$TMP/err" | head -n 20
      echo
      echo "Resolve the patch against $REF, regenerate it, and re-run this check."
      exit 1
    fi
    $GIT apply -p1 --whitespace=nowarn "$p"
    # git apply --check also succeeds when its context is gone and nothing
    # matches, so prove the tree actually moved.
    after="$(git -C "$TMP/common" add -A && git -C "$TMP/common" write-tree)"
    [ "$after" != "$before" ] \
      || { echo "ERROR: group $name: $(basename "$p") applied nothing" >&2; exit 1; }
    applied=$((applied + 1)); group=$((group + 1))
  done < <(find "$dir" -maxdepth 1 -type f -name '*.patch' | LC_ALL=C sort)
  [ "$group" -gt 0 ] || [ -d "$dir/install" ] || [ -f "$dir/fragment" ] \
    || { echo "ERROR: group $name applies nothing" >&2; exit 1; }
  echo "  group $name: ok"
done

echo "==> groups (--root $ROOT_FLAVOR --features ${FEATURES:-none}): $applied patches apply cleanly"
