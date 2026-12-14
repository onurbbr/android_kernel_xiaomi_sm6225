#!/usr/bin/env bash
#
# Fetch the toolchain the kernel is built with.
#
# The kernel is built with Google's clang for Android, not with whatever clang
# the host happens to have. The two are not interchangeable: this tree enables
# CONFIG_CFI and CONFIG_LTO_CLANG_THIN, so the compiler decides the kCFI type
# hashes that the kernel and every vendor module must agree on. A kernel built
# with one clang and modules built with another fail to load with a CFI check
# failure, and -Werror differences make "green locally" say nothing about
# "green in CI".
#
# So both the CI workflow and a local build use the same prebuilt: clang
# r596125 (22.0.2, the version build.config.constants names), plus
# kernel-build-tools for pahole, mkfs.erofs,
# fsck.erofs and llvm-strip. The sources are sparse clones, so only the one
# toolchain directory is transferred.
#
# On NixOS the prebuilt binaries need the classic FHS layout to run; build.sh
# re-executes itself inside scripts/nix/shell.nix for that. Fetching works on
# any host.
#
#   scripts/fetch-toolchain.sh [--force] [--prebuilts DIR]

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PREBUILTS="${PREBUILTS:-$ROOT/prebuilts}"

# On NixOS the prebuilt binaries only run inside the FHS sandbox, so re-enter
# there (build.sh already has, and the marker stops a second entry).
. "$ROOT/scripts/nix/wrap.sh"
nix_reexec "$ROOT/scripts/nix/shell.nix" "$ROOT/scripts/fetch-toolchain.sh" "$@"

# The pins live in configs/sources.env with the source pins, so a toolchain
# bump is one edit and the CI cache key names the same directory.
# shellcheck source=../configs/sources.env
. "$ROOT/configs/sources.env"

# The constants file in the fetched kernel names the compiler AOSP tested this
# release with, and the prebuilts repository publishes it under exactly that
# name. Preferred over the TOOLCHAIN_CLANG_DIR fallback so bumping the base
# moves the toolchain with it. 6.18 keeps build.config.constants as a symlink
# to bazel/constants.scl; 7.3 ships only the latter.
kernel_clang_dir() {
  local tree="$1" ver consts
  if [ -f "$tree/build.config.constants" ]; then
    consts="$tree/build.config.constants"
  elif [ -f "$tree/bazel/constants.scl" ]; then
    consts="$tree/bazel/constants.scl"
  else
    return 1
  fi
  ver=$(awk -F'"' '/^CLANG_VERSION="/ {print $2; exit}' "$consts")
  [ -n "$ver" ] || return 1
  printf 'clang-%s\n' "$ver"
}

CLANG_REPO="${CLANG_REPO:-$TOOLCHAIN_CLANG_REPO}"
CLANG_BRANCH="${CLANG_BRANCH:-$TOOLCHAIN_CLANG_BRANCH}"
if [ -z "${CLANG_DIR:-}" ]; then
  CLANG_DIR=$(kernel_clang_dir "$ROOT/workspace/common") \
    || CLANG_DIR="$TOOLCHAIN_CLANG_DIR"
fi

KBT_REPO="${KBT_REPO:-$TOOLCHAIN_KBT_REPO}"
KBT_BRANCH="${KBT_BRANCH:-$TOOLCHAIN_KBT_BRANCH}"
KBT_DIR="${KBT_DIR:-$TOOLCHAIN_KBT_DIR}"

MAKE_VERSION="${MAKE_VERSION:-$TOOLCHAIN_MAKE_VERSION}"

FORCE=0

usage() {
  cat <<'EOF'
usage: fetch-toolchain.sh [options]

  --force              re-clone even when the toolchain is already present
  --prebuilts DIR      where to put it (default: prebuilts/)

The pins are TOOLCHAIN_* in configs/sources.env. CLANG_REPO, CLANG_BRANCH,
CLANG_DIR, KBT_REPO, KBT_BRANCH, KBT_DIR, MAKE_VERSION and PREBUILTS override
them for a one-off try of a newer AOSP release; the CI cache key names the
clang directory, so a permanent move is an edit to sources.env.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --force) FORCE=1; shift ;;
    --prebuilts) PREBUILTS="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument '$1'" >&2; usage >&2; exit 2 ;;
  esac
done

log() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

mkdir -p "$PREBUILTS"

clang_bin="$PREBUILTS/clang-repo/$CLANG_DIR/bin/clang"
if [ "$FORCE" = 1 ] || [ ! -x "$clang_bin" ]; then
  log "clang: cloning $CLANG_DIR from $CLANG_REPO"
  rm -rf "$PREBUILTS/clang-repo"
  git clone --depth=1 --branch "$CLANG_BRANCH" --filter=blob:none --sparse \
    "$CLANG_REPO" "$PREBUILTS/clang-repo" \
    || die "clang: cannot clone $CLANG_REPO"
  git -C "$PREBUILTS/clang-repo" sparse-checkout set --cone "$CLANG_DIR" \
    || die "clang: $CLANG_DIR is not in $CLANG_BRANCH"
else
  log "clang: $CLANG_DIR already in $PREBUILTS/clang-repo"
fi

[ -x "$clang_bin" ] || die "clang: $clang_bin is missing after the clone"
# The build records the compiler version in the config and the CI job greps for
# this string, so check it here rather than discovering a wrong toolchain after
# a thirty minute compile.
"$clang_bin" --version >/dev/null 2>&1 \
  || die "clang: $clang_bin cannot run here (on NixOS this must run inside scripts/nix/shell.nix)"
# Capture first, then match: piping into `grep -q` under pipefail makes grep
# exit at the match, the tool die of SIGPIPE and the pipeline report 141, which
# would look like a version mismatch.
clang_version="$("$clang_bin" --version 2>/dev/null || true)"
case "$clang_version" in
  *"$CLANG_DIR"*) ;;
  *) die "clang: $clang_bin does not report $CLANG_DIR (got: ${clang_version%%$'\n'*})" ;;
esac

kbt_bin="$PREBUILTS/kbt/$KBT_DIR/bin"
if [ "$FORCE" = 1 ] || [ ! -x "$kbt_bin/pahole" ] || [ ! -x "$kbt_bin/mkfs.erofs" ]; then
  log "kernel-build-tools: cloning $KBT_DIR from $KBT_REPO"
  rm -rf "$PREBUILTS/kbt"
  git clone --depth=1 --branch "$KBT_BRANCH" --filter=blob:none --sparse \
    "$KBT_REPO" "$PREBUILTS/kbt" \
    || die "kernel-build-tools: cannot clone $KBT_REPO"
  git -C "$PREBUILTS/kbt" sparse-checkout set --cone "$KBT_DIR" \
    || die "kernel-build-tools: $KBT_DIR is not in $KBT_BRANCH"
else
  log "kernel-build-tools: $KBT_DIR already in $PREBUILTS/kbt"
fi

for tool in pahole mkfs.erofs fsck.erofs; do
  [ -x "$kbt_bin/$tool" ] || die "kernel-build-tools: $kbt_bin/$tool is missing"
done

# mkfs.erofs must know --file-contexts, which is what puts the vendor_dlkm
# image's SELinux labels in place. erofs-utils only has it when built with
# libselinux; the nixpkgs build does not, the AOSP one does.
erofs_help="$("$kbt_bin/mkfs.erofs" --help 2>&1 || true)"
case "$erofs_help" in
  *--file-contexts*) ;;
  *) die "kernel-build-tools: mkfs.erofs has no --file-contexts (not built with SELinux)" ;;
esac

# GNU Make: the vendor techpack Kbuild files define a rule from inside a
# recipe, which 4.4 rejects and 4.3 and older accept, so the build must not run
# on the channel's make. A host make the Kbuild files parse is linked in; only
# a host with 4.4 or newer needs one built from source.
make43="$PREBUILTS/make43/bin/make"

make_ok() {
  case "$1" in
    4.3|4.2|4.1|4.0|3.*) return 0 ;;
    *) return 1 ;;
  esac
}

host_make_version() {
  local v
  v="$("$1" --version 2>/dev/null || true)"
  printf '%s\n' "${v%%$'\n'*}" | sed -n 's/.*Make \([0-9]*\.[0-9]*\).*/\1/p'
}

if [ "$FORCE" = 1 ] || [ ! -x "$make43" ]; then
  mkdir -p "$PREBUILTS/make43/bin"
  if [ -n "${MAKE43_BIN:-}" ] && [ -x "$MAKE43_BIN/make" ] \
     && make_ok "$(host_make_version "$MAKE43_BIN/make")"; then
    log "make: using MAKE43_BIN=$MAKE43_BIN"
    ln -sf "$MAKE43_BIN/make" "$make43"
  elif make_ok "$(host_make_version make)"; then
    log "make: the host make is $(host_make_version make), linking it"
    ln -sf "$(command -v make)" "$make43"
  else
    log "make: the host make is $(host_make_version make || printf unknown), which the vendor Kbuild files reject; building GNU Make $MAKE_VERSION"
    rm -rf "$PREBUILTS/make-$MAKE_VERSION" "$PREBUILTS/make43"
    curl -sSL "https://ftp.gnu.org/gnu/make/make-$MAKE_VERSION.tar.gz" \
      | tar -xz -C "$PREBUILTS" \
      || die "make: cannot download make-$MAKE_VERSION"
    (
      cd "$PREBUILTS/make-$MAKE_VERSION"
      ./configure --prefix="$PREBUILTS/make43" >/dev/null
      make -j"$(nproc)" >/dev/null
      make install >/dev/null
    ) || die "make: cannot build GNU Make $MAKE_VERSION (its source build needs a working host cc; on NixOS run this through scripts/nix/shell.nix)"
    rm -rf "$PREBUILTS/make-$MAKE_VERSION"
  fi
else
  log "make: $make43 already present"
fi

[ -x "$make43" ] || die "make: $make43 is missing after the build"

log "clang:             $("$clang_bin" --version | head -n 1)"
log "kernel-build-tools: $kbt_bin"
log "make:              $("$make43" --version | head -n 1)"
log "done: $PREBUILTS"
