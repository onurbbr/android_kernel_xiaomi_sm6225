#!/usr/bin/env bash
# Report what a local build of this tree needs and what this host is missing.
#
#   scripts/check-host.sh
#
# Prints one line per requirement and exits non-zero if anything is missing.
# Nothing is installed and nothing outside the repository is changed;
# scripts/fetch-toolchain.sh is the one command that fills in the missing
# prebuilt toolchain.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# On NixOS report on the environment the build will actually use.
. "$ROOT/scripts/nix/wrap.sh"
nix_reexec "$ROOT/scripts/nix/shell.nix" "$ROOT/scripts/check-host.sh" "$@"
missing=0

ok()   { printf '  ok       %s\n' "$1"; }
bad()  { printf '  MISSING  %s\n' "$1"; missing=$((missing + 1)); }
note() { printf '  note     %s\n' "$1"; }

PREBUILTS="${PREBUILTS:-$ROOT/prebuilts}"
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

if [ -z "${CLANG_DIR:-}" ]; then
  CLANG_DIR=$(kernel_clang_dir "$ROOT/workspace/common") \
    || CLANG_DIR="$TOOLCHAIN_CLANG_DIR"
fi
KBT_DIR="${KBT_DIR:-linux_musl-x86}"

echo "toolchain (prebuilts/, filled by scripts/fetch-toolchain.sh)"

# The kernel is built with Google's clang for Android, not the host's: the tree
# enables CONFIG_CFI and CONFIG_LTO_CLANG_THIN, so one compiler must produce
# both the kernel and every module or they refuse to load together.
clang_bin="$PREBUILTS/clang-repo/$CLANG_DIR/bin"
if [ -x "$clang_bin/clang" ]; then
  ok "clang $("$clang_bin/clang" --version 2>/dev/null | sed -n '1p')"
  "$clang_bin/clang" --version 2>/dev/null | grep -q "$CLANG_DIR" \
    || bad "clang in $clang_bin does not report $CLANG_DIR"
else
  bad "clang ($clang_bin/clang); run scripts/fetch-toolchain.sh"
fi
for t in ld.lld llvm-ar llvm-strip llvm-nm llvm-objdump llvm-objcopy; do
  [ -x "$clang_bin/$t" ] && ok "$t" || bad "$t (prebuilt)"
done

kbt_bin="$PREBUILTS/kbt/$KBT_DIR/bin"
for t in pahole mkfs.erofs fsck.erofs; do
  [ -x "$kbt_bin/$t" ] && ok "$t" || bad "$t ($kbt_bin)"
done

if [ -x "$PREBUILTS/make43/bin/make" ]; then
  ok "$("$PREBUILTS/make43/bin/make" --version | sed -n '1p')"
else
  bad "GNU Make 4.3 in prebuilts/make43 (4.4 rejects the vendor Kbuild files)"
fi

echo "build tools"

for t in python3 rsync zip unzip zipinfo curl git bc flex bison cpio gcc; do
  command -v "$t" >/dev/null && ok "$t" || bad "$t"
done

echo "host libraries for the kernel's own tools"

# scripts/gendwarfksyms and tools/bpf/resolve_btfids are host programs built
# before the kernel; they need these headers.
for h in dwarf.h libelf.h gelf.h zlib.h openssl/opensslv.h; do
  if printf '#include <%s>\n' "$h" | "${HOSTCC:-gcc}" -x c -fsyntax-only - 2>/dev/null; then
    ok "$h"
  else
    bad "$h (set CPATH to the include directories if it is installed)"
  fi
done

echo "images"

# mkfs.erofs must know --file-contexts, which is what puts the SELinux labels
# into the vendor_dlkm image. erofs-utils only has it when built with
# libselinux; the AOSP prebuilt does, a distribution build often does not.
if [ -x "$kbt_bin/mkfs.erofs" ]; then
  # Capture the help text first: piping it into `grep -q` under pipefail makes
  # grep exit at the match, mkfs.erofs die of SIGPIPE and the pipeline report
  # 141, which would look like "option not supported".
  erofs_help="$("$kbt_bin/mkfs.erofs" --help 2>&1 || true)"
  if printf '%s\n' "$erofs_help" | grep -q -- --file-contexts; then
    ok "mkfs.erofs supports --file-contexts"
  else
    bad "mkfs.erofs without --file-contexts"
  fi
fi

echo "environment variables"
[ -n "${CLANG_BIN:-}" ] && note "CLANG_BIN=$CLANG_BIN" || note "CLANG_BIN unset (prebuilts/clang-repo/$CLANG_DIR/bin)"
[ -n "${KBUILD_TOOLS_BIN:-}" ] && note "KBUILD_TOOLS_BIN=$KBUILD_TOOLS_BIN" || note "KBUILD_TOOLS_BIN unset (prebuilts/kbt/$KBT_DIR/bin)"
[ -n "${MAKE43_BIN:-}" ] && note "MAKE43_BIN=$MAKE43_BIN" || note "MAKE43_BIN unset (prebuilts/make43/bin)"
[ -n "${CPATH:-}" ] && note "CPATH=$CPATH"

echo
if [ "$missing" -eq 0 ]; then
  echo "everything needed for a local build is present:"
  echo "  ./build.sh --root kernelsu-next --features all"
  exit 0
fi
echo "$missing requirement(s) missing; docs/BUILDING-LOCALLY.md says how each one is met."
exit 1
