#!/usr/bin/env bash
# Build the SM6225 (khaje) GKI kernel, its vendor modules and the AnyKernel3 zip.
#
# Layout this script expects (all relative to the repository root):
#   workspace/common    Linux 7.3 ACK tree, patched (scripts/fetch-sources.sh)
#   workspace/soc       vendor driver tree (SM8850 donor, built as modules)
#   workspace/techpacks Qualcomm khaje vendor module trees (13 builds)
#   workspace/xiaomi    board extras (tapas-extra), the adsprpc bridge and IPA headers
#   configs             source pins and the gki_defconfig -> tapas.fragment overlay
#   assets              module load lists, symvers filters, tp-autoconf.h
#   scripts/python      stage1/vendor_dlkm assemblers and the module checker
#   packaging/anykernel3  AK3 template, filled in at the end
#
# Everything can be overridden from the environment; see the variables below.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=configs/sources.env
. "$ROOT/configs/sources.env"
# shellcheck source=scripts/lib/manifest.sh
. "$ROOT/scripts/lib/manifest.sh"
# shellcheck source=scripts/lib/sourcecache.sh
. "$ROOT/scripts/lib/sourcecache.sh"
# shellcheck source=scripts/lib/ksuversion.sh
. "$ROOT/scripts/lib/ksuversion.sh"
# shellcheck source=scripts/lib/ackconf.sh
. "$ROOT/scripts/lib/ackconf.sh"

COMMON="${COMMON:-$ROOT/workspace/common}"
SOC="${SOC:-$ROOT/workspace/soc}"
# The vendor trees keep the vendor/qcom/opensource nesting: their sources
# resolve trace headers against that depth.
TP="${TP:-$ROOT/workspace/techpacks/vendor/qcom/opensource}"
XIAOMI="${XIAOMI:-$ROOT/workspace/xiaomi}"
ASSETS="${ASSETS:-$ROOT/assets}"
SCRIPTS="${SCRIPTS:-$ROOT/scripts/python}"
AK3_TPL="${AK3_TPL:-$ROOT/packaging/anykernel3}"
OUT="${OUT:-$ROOT/out}"
OUT_DIR="${OUT_DIR:-$ROOT/out-release}"

# LTO mode. FullLTO is the default; ThinLTO links in less memory and NoLTO
# skips the link entirely, both useful when the machine is small or the run is
# about something other than the image. ThinLTO and NoLTO were once measured to
# leave this board without a working modem and without the wcn3990 Bluetooth
# stack, so treat them as the ones to check first if the radio misbehaves.
LTO_MODE="${LTO_MODE:-full}"
# Two independent choices describe a build. --root picks the root
# implementation, --features the optional groups; neither is implied by the
# other, so `--root none` is a plain kernel and `--root kernelsu-next` without
# --features is plain KernelSU-Next; the SUSFS fork is only used when susfs is
# selected (scripts/lib/manifest.sh, manifest_root_group). On this dev branch the
# default root is kernelsu-next for the first boot milestone; pass
# --root none for a rootless image.
ROOT_FLAVOR="${ROOT_FLAVOR:-kernelsu-next}"
FEATURES="${FEATURES:-none}"
# Empty means "derive the stock GKI string from the tree". A value replaces it
# verbatim, which is how Android 13-15 userspace is kept from rejecting an
# android18 release it does not know (see docs/BUILDING-LOCALLY.md).
LV_OVERRIDE="${LV_OVERRIDE:-}"
# The release is <ack version>-<id>-<parts>. The id names what the kernel is;
# the default is the Android release the tree declares, and anything else says
# "this is not a GKI release string", which is what a stock userspace needs
# when it would otherwise check the KMI it was built against. The parts pick
# which of the KMI generation, the patch count and the git sha follow it.
RELEASE_ID="${RELEASE_ID:-}"
RELEASE_PARTS="${RELEASE_PARTS:-kmi,scm,sha}"
RELEASE_ID_SET=0
RELEASE_PARTS_SET=0
# The CI runner stops a job well before the linker finishes a FullLTO build
# of the whole kernel plus fourteen vendor trees, so the build can be split:
# `gki` leaves a handoff directory, `modules` continues from it.
STAGE="${STAGE:-all}"
JOBS="${JOBS:-$(nproc)}"
# Use every core: the compiler runs under nice/ionice (see run_nice), which
# keeps the CI agent responsive without giving up a core. Lower this on a
# workstation you are working on at the same time.
BUILD_JOBS="${BUILD_JOBS:-$JOBS}"
# The kernel defaults HOSTCC to clang when CC=clang, which needs the host's
# libc headers on the include path. Build the host tools with gcc instead.
HOSTCC="${HOSTCC:-gcc}"
HOSTCXX="${HOSTCXX:-g++}"

# scripts/setlocalversion appends "+" when its LOCALVERSION make variable is
# unset and the tree is not at an annotated tag, and a shallow clone of the
# ACK branch has no tags at all. The release string is meant to be the stock
# one, so the variable is exported empty: set means "do not append".
export LOCALVERSION=
KBUILD_BUILD_USER="${KBUILD_BUILD_USER:-build}"
KBUILD_BUILD_HOST="${KBUILD_BUILD_HOST:-localhost}"

# Optional prebuilt toolchains. When unset the ones from PATH are used.
CLANG_BIN="${CLANG_BIN:-}"
KBUILD_TOOLS_BIN="${KBUILD_TOOLS_BIN:-}"
MAKE43_BIN="${MAKE43_BIN:-}"
FETCH=1
FETCH_ONLY=0
CLEAN=0

usage() {
  cat <<'EOF'
usage: build.sh [options]

  --root NAME            root implementation: kernelsu-next or none (default:
                         kernelsu-next)
  --features LIST        comma-separated feature groups, or `all` / `none`
                         (the default): susfs. susfs needs a root.
  --lto MODE             full (default), thin or none; see docs/BUILDING-LOCALLY.md
  --jobs N               parallel jobs (default: nproc - 1)
  --out DIR              object/output directory (default: out/)
  --localversion STR     replace the whole release suffix (the identity and
                         the git lineage) with STR
  --release-id NAME      name the kernel after the version instead of the
                         Android release, e.g. perf (default: androidNN)
  --release-parts LIST   what follows the name: kmi, scm and sha, or the
                         same names with a "no" prefix to leave one out
                         (default: kmi,scm,sha; `none` drops them all). kmi
                         is the KMI generation, scm the patch count, sha the
                         git commit
  --stage NAME           all (default), gki or modules: split the build in two
                         so each half fits a CI job (gki leaves a handoff
                         directory holding vmlinux, Image and Module.symvers)
  --config-only          stop after the configuration is written
  --no-fetch             do not fetch the sources, even when the workspace is
                         missing or was built for another selection
  --fetch-only           fetch the sources and stop
  --clean                reset the fetched trees and the build output: remove
                         workspace/ and out/, restore the cached clones in
                         sources/repos/ so any hand edits in the trees are
                         dropped, and leave out-release/ and prebuilts/ alone.
                         Add --fetch-only to clean and refill in one run.
  -h, --help             this text

Environment: CLANG_BIN, KBUILD_TOOLS_BIN, MAKE43_BIN point at prebuilt
toolchains; COMMON/SOC/TP/XIAOMI/ASSETS/SCRIPTS/AK3_TPL/OUT/OUT_DIR relocate
the inputs and outputs; SOURCE_CACHE relocates the shared upstream clones.

The toolchain (Google's clang and kernel-build-tools) is fetched into
prebuilts/ on first use; scripts/fetch-toolchain.sh does that on its own too.

Before building, build.sh checks the workspace against the pins in
configs/sources.env for the requested root and features and refreshes anything
out of date (selection, patch series or derived KernelSU-Next version). On a
warm source cache that is a few seconds; --no-fetch turns the fetch off.
EOF
}

# NixOS hands out make 4.4 and keeps its headers off the default search path,
# so the build runs inside scripts/nix/shell.nix there and unchanged everywhere
# else. The --help path stays out of it so it answers straight away.
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac
. "$ROOT/scripts/nix/wrap.sh"
nix_reexec "$ROOT/scripts/nix/shell.nix" "$ROOT/build.sh" "$@"

while [ $# -gt 0 ]; do
  case "$1" in
    --lto) LTO_MODE="$2"; shift 2 ;;
    --jobs) BUILD_JOBS="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --root) ROOT_FLAVOR="$2"; shift 2 ;;
    --features) FEATURES="$2"; shift 2 ;;
    --localversion) LV_OVERRIDE="$2"; shift 2 ;;
    --release-id) RELEASE_ID="$2"; RELEASE_ID_SET=1; shift 2 ;;
    --release-parts) RELEASE_PARTS="$2"; RELEASE_PARTS_SET=1; shift 2 ;;
    --stage) STAGE="$2"; shift 2 ;;
    --config-only) CONFIG_ONLY=1; shift ;;
    --no-fetch) FETCH=0; shift ;;
    --fetch-only) FETCH_ONLY=1; shift ;;
    --clean) CLEAN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# The stage1 and vendor_dlkm assemblers stage their module trees and symbol
# filter under fixed names in /tmp (scripts/python/stage1.py and
# vendor_dlkm.py). Remove leftovers from an earlier build before this one
# starts, and again before the zip is assembled, so stale modules can never
# leak into the package.
BUILD_TMP_PATHS=(
  "/tmp/ci_stage1_work"
  "/tmp/ci_vdlkm_work"
  "/tmp/ci_vdlkm_gki.symvers"
)
clean_build_tmp() {
  local p
  for p in "${BUILD_TMP_PATHS[@]}"; do
    [ -e "$p" ] || continue
    rm -rf -- "$p"
    echo "  removed stale build temp $p"
  done
}
clean_build_tmp

manifest_root_valid "$ROOT_FLAVOR" >/dev/null || exit 2
FEATURES="$(features_normalize "$FEATURES")" || exit 2
features_validate "$ROOT_FLAVOR" "$FEATURES" || exit 2
# A short name for the artifact and the log lines.
SELECTION="$(selection_label "$ROOT_FLAVOR" "$FEATURES")"
# stock-config is optional in the series; the minimal 7.3 series carries it
# and embeds assets/stock-gki-<major>.<minor>.config (the expanded ACK
# gki_defconfig)
# in /proc/config.gz instead of the local overlay.
STOCK_GROUP=0
case " $(groups_for "$ROOT_FLAVOR" "$FEATURES" | tr '\n' ' ') " in
  *" stock-config "*) STOCK_GROUP=1 ;;
esac

case "$LTO_MODE" in
  thin) LTO_SUFFIX="ThinLTO" ;;
  full) LTO_SUFFIX="FullLTO" ;;
  none) LTO_SUFFIX="NoLTO" ;;
  *) echo "ERROR: --lto must be full, thin or none (got '$LTO_MODE')" >&2; exit 2 ;;
esac

case "$STAGE" in
  all|gki|modules) ;;
  *) echo "ERROR: --stage must be all, gki or modules (got '$STAGE')" >&2; exit 2 ;;
esac

# The build runs on Google's clang for Android, the same one CI uses, taken
# from prebuilts/. A toolchain from PATH is not used implicitly: this tree
# enables CONFIG_CFI and an LTO mode, so the compiler decides the
# kCFI type hashes that the kernel and every vendor module must agree on, and a
# kernel and modules built by different compilers will not load together
# (scripts/fetch-toolchain.sh holds the details).

# Fetching is part of the build: the workspace is only ever a cache of the
# patch series, and a stale one is worse than none. The fetch is skipped when
# the marker already names this selection, so a rebuild of the same tree does
# not touch the network.
WORKSPACE_DIR="$(dirname "$COMMON")"

# --clean throws away the fetched trees and the build output without touching
# the packaged zips in out-release/. The source cache is restored rather than
# deleted so the next fetch copies the pinned commits back in seconds; a cache
# entry that is not a usable git clone is dropped instead of restored.
clean_trees() {
  local ws="$WORKSPACE_DIR" cache_root repo name

  case "$ws" in
    ""|"/"|".")
      echo "ERROR: refusing to clean '$ws'; point the build at a real workspace" >&2
      exit 1 ;;
  esac
  case "$OUT" in
    ""|"/"|".")
      echo "ERROR: refusing to clean '$OUT'; pass --out a build directory" >&2
      exit 1 ;;
  esac

  echo "=== cleaning the fetched trees and the build output ==="
  if [ -e "$ws" ]; then
    echo "  removing workspace $ws"
    rm -rf "$ws"
  else
    echo "  workspace $ws is already gone"
  fi
  if [ -e "$OUT" ]; then
    echo "  removing build output $OUT"
    rm -rf "$OUT"
  else
    echo "  build output $OUT is already gone"
  fi
  clean_build_tmp
  cache_root="$(source_cache_root)"
  if [ -d "$cache_root/repos" ]; then
    for repo in "$cache_root"/repos/*/; do
      [ -d "$repo/.git" ] || continue
      name="$(basename "$repo")"
      if ! cache_usable "$repo"; then
        cache_discard "$repo" "$name"
        continue
      fi
      # The cache only holds upstream content, but an entry can still be
      # edited by hand while debugging. Put it back on the commit it was
      # checked out at and drop untracked files so the next export is clean.
      git -C "$repo" reset -q --hard HEAD
      git -C "$repo" clean -fdxq
      echo "  restored cached $name at $(cache_commit "$repo" | cut -c1-12)"
    done
  fi
  echo "  kept $OUT_DIR (out-release) and ${PREBUILTS:-$ROOT/prebuilts} (the toolchain)"
  echo "  the next build fetches the trees again from the restored cache"
}

if [ "$CLEAN" = 1 ]; then
  clean_trees
  if [ "$FETCH_ONLY" != 1 ]; then
    exit 0
  fi
fi

# Pre-build source check. Every pin in configs/sources.env that affects the
# requested root and features is part of the selection marker hash, and the
# KernelSU-Next version baked into the fetched driver is checked against the
# version computed from the current pin. A stale workspace is refreshed
# before the build instead of being built silently.
check_workspace_sources() {
  local ws="$1" root="$2" feats="$3"
  local rg actual dir prefix repo repo_url commit branch

  state_read_ok "$ws" "$root" "$feats" || return 1

  rg="$(manifest_root_group "$root" "$feats")" || return 2
  [ -n "$rg" ] || return 0

  dir="$ws/common/drivers/kernelsu"
  if [ ! -f "$dir/Kbuild" ]; then
    echo "sources: $dir/Kbuild is missing from the workspace" >&2
    return 1
  fi
  actual="$(sed -n 's/^KSU_VERSION_FALLBACK := //p' "$dir/Kbuild" | head -n1)"

  # The version is derived from the pinned commit and the cache's branch ref.
  # Without a populated cache there is no history to compute it from; the
  # selection marker already proved that the pins themselves match, so leave
  # the decision to fetch-sources if it has to run.
  case "$rg" in
    kernelsu)       prefix=FEATURE_KERNELSU ;;
    kernelsu-susfs) prefix=FEATURE_KERNELSU_SUSFS ;;
    *) return 0 ;;
  esac
  eval "repo_url=\${${prefix}_REMOTE:-}"
  eval "commit=\${${prefix}_COMMIT:-}"
  eval "branch=\${${prefix}_BRANCH:-dev}"
  repo="$(source_repo_path "${rg/kernelsu/ksun}")"
  [ -d "$repo/.git" ] || return 0

  if ! ksu_pin_setup "$rg" >/dev/null; then
    echo "sources: could not verify the KernelSU-Next pin, keeping the workspace as is" >&2
    return 0
  fi
  if ! ksu_pin_compute >/dev/null; then
    echo "sources: could not compute the KernelSU-Next version, keeping the workspace as is" >&2
    return 0
  fi

  if [ "$actual" != "$KSU_PIN_VERSION" ]; then
    echo "sources: workspace reports KernelSU-Next version '${actual:-unset}', configs/sources.env pin ${commit:0:12} yields $KSU_PIN_VERSION" >&2
    return 1
  fi
  return 0
}

echo "=== Source check: configs/sources.env ==="
need_fetch=0
if [ "$FETCH_ONLY" = 1 ]; then
  need_fetch=1
elif [ ! -f "$WORKSPACE_DIR/.selection" ]; then
  echo "==> workspace has no fetched sources yet"
  need_fetch=1
elif check_workspace_sources "$WORKSPACE_DIR" "$ROOT_FLAVOR" "$FEATURES"; then
  echo "==> sources match configs/sources.env (--root $ROOT_FLAVOR --features ${FEATURES:-none}, $(manifest_hash "$ROOT_FLAVOR" "$FEATURES" | cut -c1-12))"
else
  if [ "$FETCH" = 1 ] || [ "$FETCH_ONLY" = 1 ]; then
    echo "==> workspace is out of date with configs/sources.env; refreshing"
  else
    echo "==> workspace is out of date with configs/sources.env"
  fi
  need_fetch=1
fi

if [ "$need_fetch" = 1 ] && [ "$FETCH" = 1 ]; then
  echo "=== Phase 0: fetch the sources ==="
  "$ROOT/scripts/fetch-sources.sh" --root "$ROOT_FLAVOR" --features "${FEATURES:-none}" \
    --workspace "$WORKSPACE_DIR" || exit 1
fi
if [ "$FETCH_ONLY" = 1 ]; then
  exit 0
fi

[ -f "$COMMON/Makefile" ] || {
  echo "ERROR: $COMMON is missing; run scripts/fetch-sources.sh first" >&2
  exit 1
}

if [ "$need_fetch" = 1 ]; then
  check_workspace_sources "$WORKSPACE_DIR" "$ROOT_FLAVOR" "$FEATURES" || {
    echo "ERROR: the workspace still does not match configs/sources.env; rerun" >&2
    echo "       scripts/fetch-sources.sh --root $ROOT_FLAVOR --features ${FEATURES:-none}" >&2
    exit 1
  }
  echo "==> sources updated to match configs/sources.env ($(manifest_hash "$ROOT_FLAVOR" "$FEATURES" | cut -c1-12))"
fi

PREBUILTS="${PREBUILTS:-$ROOT/prebuilts}"
# The tree names the compiler it was tested with: build.config.constants (or
# bazel/constants.scl on 7.3 and newer) carries CLANG_VERSION, and Google
# publishes it as clang-<that version>. Read it from the fetched tree so a bump
# of the ACK base moves the toolchain with it instead of leaving a stale pin here.
CLANG_VERSION=$(ack_const "$COMMON" CLANG_VERSION || true)
if [ -n "$CLANG_VERSION" ]; then
  CLANG_DIR="${CLANG_DIR:-clang-$CLANG_VERSION}"
else
  echo "WARNING: the ACK constants have no CLANG_VERSION; falling back to" >&2
  echo "         $TOOLCHAIN_CLANG_DIR" >&2
  CLANG_DIR="${CLANG_DIR:-$TOOLCHAIN_CLANG_DIR}"
fi
KBT_DIR="${KBT_DIR:-linux_musl-x86}"

if [ -z "$CLANG_BIN" ] && [ -x "$PREBUILTS/clang-repo/$CLANG_DIR/bin/clang" ]; then
  CLANG_BIN="$PREBUILTS/clang-repo/$CLANG_DIR/bin"
fi
if [ -z "$KBUILD_TOOLS_BIN" ] && [ -x "$PREBUILTS/kbt/$KBT_DIR/bin/mkfs.erofs" ]; then
  KBUILD_TOOLS_BIN="$PREBUILTS/kbt/$KBT_DIR/bin"
fi
if [ -z "$MAKE43_BIN" ] && [ -x "$PREBUILTS/make43/bin/make" ]; then
  MAKE43_BIN="$PREBUILTS/make43/bin"
fi

if [ -z "$CLANG_BIN" ] || [ -z "$KBUILD_TOOLS_BIN" ] || [ -z "$MAKE43_BIN" ]; then
  echo "=== Toolchain: fetching the prebuilt into $PREBUILTS ==="
  CLANG_DIR="$CLANG_DIR" "$ROOT/scripts/fetch-toolchain.sh" || exit 1
  [ -n "$CLANG_BIN" ] || CLANG_BIN="$PREBUILTS/clang-repo/$CLANG_DIR/bin"
  [ -n "$KBUILD_TOOLS_BIN" ] || KBUILD_TOOLS_BIN="$PREBUILTS/kbt/$KBT_DIR/bin"
  [ -n "$MAKE43_BIN" ] || MAKE43_BIN="$PREBUILTS/make43/bin"
fi

export PATH="${MAKE43_BIN:+$MAKE43_BIN:}${CLANG_BIN:+$CLANG_BIN:}${KBUILD_TOOLS_BIN:+$KBUILD_TOOLS_BIN:}$PATH"

# One of the vendor Kbuild files defines a rule from inside a recipe, which
# GNU Make 4.4 rejects ("prerequisites cannot be defined in recipes") while
# 4.3 accepts it. The vendor sources are used as published, so the build is
# pinned to 4.3 instead of pretending the newer make works.
MAKE_VER=$(make --version | sed -n '1s/.*Make \([0-9]*\.[0-9]*\).*/\1/p')
case "$MAKE_VER" in
  4.3|4.2|4.1|4.0|3.*) ;;
  *) echo "ERROR: GNU Make 4.3 is required (found ${MAKE_VER:-unknown});" >&2
     echo "       the vendor techpack Kbuild files do not parse under 4.4." >&2
     echo "       Set MAKE43_BIN to a directory holding make 4.3, or build one:" >&2
     echo "       curl -sSL https://ftp.gnu.org/gnu/make/make-4.3.tar.gz | tar xz &&" >&2
     echo "       (cd make-4.3 && ./configure --prefix=\$HOME/make43 && make && make install)" >&2
     exit 1 ;;
esac

print_stats() {
  echo "--- $1 ---"
  free -h
  df -h "$ROOT" 2>/dev/null | tail -n 1
}

run_nice() {
  if command -v ionice >/dev/null 2>&1; then
    nice -n 10 ionice -c 2 -n 7 "$@"
  else
    nice -n 10 "$@"
  fi
}

echo "=== Toolchain ==="
command -v clang ld.lld make python3 depmod >/dev/null
# Do not pipe these into `head`: under `set -o pipefail` head exits after its
# last line, the tool is killed by SIGPIPE and reports "write error: stdout",
# so the pipeline would fail even though the version printed fine. sed reads
# its whole input, so it is safe to pipe into.
make_version="$(make --version 2>/dev/null || true)"
printf '%s\n' "${make_version%%$'\n'*}"
clang_version="$(clang --version 2>/dev/null || true)"
printf '%s\n' "$clang_version" | sed -n '1,2p'
case "$clang_version" in
  *"$CLANG_DIR"*) ;;
  *) echo "WARNING: clang does not report $CLANG_DIR; CI builds with it, and a" >&2
     echo "         different clang produces a different kernel (CONFIG_CFI)." >&2 ;;
esac
ldlld_version="$(ld.lld --version 2>/dev/null || true)"
printf '%s\n' "${ldlld_version%%$'\n'*}"

# The LTO link spawns one thread per core by default and overcommits memory on
# a 16 GB runner; two threads per link kept the old CI builds alive.
REAL_LD_LLD="$(command -v ld.lld)"
WRAP_BIN="$OUT/wrap-bin"
mkdir -p "$WRAP_BIN"
cat > "$WRAP_BIN/ld.lld" <<EOF
#!/usr/bin/env bash
exec "$REAL_LD_LLD" --threads="\${LLD_THREADS:-2}" "\$@"
EOF
chmod +x "$WRAP_BIN/ld.lld"
export PATH="$WRAP_BIN:$PATH"

# The device runs a stock GKI kernel string, so the release is derived from
# the tree rather than made up here. The branch name and the KMI generation
# come from build.config.constants (bazel/constants.scl on 7.3+), the version
# from the fetched Makefile, so an --ack-ref override presents the release it
# actually built.
KMI=$(ack_const "$COMMON" KMI_GENERATION || true)
[ -n "$KMI" ] || { echo "ERROR: the ACK constants have no KMI_GENERATION" >&2; exit 1; }
ANDROID_BRANCH=$(ack_const "$COMMON" BRANCH || true)
ANDROID_VER="${ANDROID_BRANCH%%-*}"
[ -n "$ANDROID_VER" ] || { echo "ERROR: the ACK constants have no BRANCH" >&2; exit 1; }
VERSION=$(awk '/^VERSION = / {print $3; exit}' "$COMMON/Makefile")
PATCHLEVEL=$(awk '/^PATCHLEVEL = / {print $3; exit}' "$COMMON/Makefile")
SUBLEVEL=$(awk '/^SUBLEVEL = / {print $3; exit}' "$COMMON/Makefile")
[ -n "$VERSION" ] && [ -n "$PATCHLEVEL" ] && [ -n "$SUBLEVEL" ] \
  || { echo "ERROR: cannot read VERSION/PATCHLEVEL/SUBLEVEL from $COMMON/Makefile" >&2; exit 1; }
ACK_VERSION="${VERSION}.${PATCHLEVEL}.${SUBLEVEL}"
# A GKI release string carries the git lineage after the identity, e.g.
# 7.3.6-android18-0-00031-g1a2b3c4d5e6f. The kernel's own
# setlocalversion cannot produce it here: the workspace repository is built
# from the fetched tree plus the patch series, so it has no annotated tag to
# count from. The two numbers are read from that repository instead, which is
# the tree the image is actually built from.
[ -n "$RELEASE_ID" ] || RELEASE_ID="$ANDROID_VER"
# --release-parts names which parts follow the id. A plain name adds that part
# to an empty set; a name prefixed with "no" removes it from the full set, so
# "nokmi,nosha" and "scm" ask for the same string. The parts are emitted in the
# canonical order kmi, scm, sha whatever order they were given in, because two
# runs that ask for the same set must produce the same release.
rp_kmi=0 rp_scm=0 rp_sha=0
if [ -n "$RELEASE_PARTS" ] && [ "$RELEASE_PARTS" != "none" ]; then
  rp_exclude=0
  for part in $(printf '%s' "$RELEASE_PARTS" | tr ',' ' '); do
    case "$part" in
      no*) rp_exclude=1 ;;
    esac
  done
  if [ "$rp_exclude" = 1 ]; then
    rp_kmi=1 rp_scm=1 rp_sha=1
  fi
  for part in $(printf '%s' "$RELEASE_PARTS" | tr ',' ' '); do
    case "$part" in
      kmi) rp_kmi=1 ;;
      scm) rp_scm=1 ;;
      sha) rp_sha=1 ;;
      nokmi) rp_kmi=0 ;;
      noscm) rp_scm=0 ;;
      nosha) rp_sha=0 ;;
      *) echo "ERROR: --release-parts takes kmi, scm, sha and their no-prefixed" >&2
         echo "       forms (got '$part')" >&2
         exit 2 ;;
    esac
  done
fi

if [ -n "$LV_OVERRIDE" ]; then
  if [ "$RELEASE_ID_SET" = 1 ] || [ "$RELEASE_PARTS_SET" = 1 ]; then
    echo "ERROR: --localversion replaces the whole suffix; do not mix it with" >&2
    echo "       --release-id or --release-parts" >&2
    exit 2
  fi
  CONFIG_LOCALVERSION="$LV_OVERRIDE"
else
  git -C "$COMMON" rev-parse --git-dir >/dev/null 2>&1 || {
    echo "ERROR: $COMMON is not a git repository; run scripts/fetch-sources.sh" >&2
    exit 1
  }
  wtip=$(git -C "$COMMON" rev-parse --short=12 HEAD)
  wtip_count=$(git -C "$COMMON" rev-list --count HEAD)
  # The first commit is the imported release itself, so the commits above it
  # are the change the image carries.
  patch_count=$((wtip_count - 1))
  CONFIG_LOCALVERSION="-${RELEASE_ID}"
  # Note the explicit if-statements: `[ x = 1 ] && cmd` would return 1 on the
  # false branch and set -e would end the script.
  if [ "$rp_kmi" = 1 ]; then
    CONFIG_LOCALVERSION="$CONFIG_LOCALVERSION-${KMI}"
  fi
  if [ "$rp_scm" = 1 ]; then
    CONFIG_LOCALVERSION="$CONFIG_LOCALVERSION-$(printf '%05d' "$patch_count")"
  fi
  if [ "$rp_sha" = 1 ]; then
    CONFIG_LOCALVERSION="$CONFIG_LOCALVERSION-g${wtip}"
  fi
fi
EXPECT_KREL="${ACK_VERSION}${CONFIG_LOCALVERSION}"

# A release string change means the vermagic changes, and every module has to be
# linked again. make does not see that dependency: it treats an object as
# current when its sources are older, so a tree that already held gc0ededa315de
# kept 49 modules at the old vermagic while the kernel moved to g2323d62f6350,
# and the mismatch only surfaced in the packaging gate at the end. The marker
# records which release the directory was configured for; a different one means
# the objects cannot be reused.
mkdir -p "$OUT" "$OUT_DIR"
if [ "$STAGE" != "modules" ]; then
  out_krel=""
  if [ -f "$OUT/.krel" ]; then
    out_krel=$(cat "$OUT/.krel" 2>/dev/null || true)
  elif [ -f "$OUT/.config" ]; then
    # A directory from before the marker existed: the configuration says which
    # release its objects were built for.
    out_krel="${ACK_VERSION}$(awk -F'"' '/^CONFIG_LOCALVERSION=/ {print $2; exit}' "$OUT/.config")"
  fi
  if [ -n "$out_krel" ] && [ "$out_krel" != "$EXPECT_KREL" ]; then
    case "$OUT" in
      /|.|"") echo "ERROR: refusing to clean '$OUT'; pass --out a build directory" >&2; exit 1 ;;
    esac
    echo "=== the output directory holds '$out_krel', cleaning it for '$EXPECT_KREL' ==="
    rm -rf "$OUT"
    mkdir -p "$OUT"
  fi
fi
printf '%s\n' "$EXPECT_KREL" > "$OUT/.krel"

PAYLOAD="$OUT/payload_mods"
TPMODS="$OUT/tpmods"

# kbuild signs modules only during modules_install, which this build never runs.
# It does generate the key pair in $OUT/certs and embed that certificate through
# CONFIG_SYSTEM_TRUSTED_KEYS, so signing the copies here is enough for the kernel
# to verify them instead of tainting itself with E.
SIGN_FILE="$OUT/scripts/sign-file"
SIGN_KEY="$OUT/certs/signing_key.pem"
SIGN_CERT="$OUT/certs/signing_key.x509"
LOGDIR="$OUT/logs"
rm -rf "$PAYLOAD" "$TPMODS" "$LOGDIR"
mkdir -p "$PAYLOAD" "$TPMODS" "$LOGDIR"

echo "=== Phase 1: configure ($SELECTION, $LTO_SUFFIX, LOCALVERSION=$CONFIG_LOCALVERSION) ==="
if [ "$STAGE" = "modules" ]; then
  # Stage 2 inherits the kernel Stage 1 linked. Reconfiguring here would
  # rewrite .config to what this run happens to ask for while the objects and
  # the linked image stay the ones Stage 1 produced, and the zip would then be
  # named after a configuration it does not contain. So validate the handoff
  # instead of regenerating it.
  [ -f "$OUT/.config" ] || { echo "ERROR: --stage modules needs $OUT/.config from --stage gki" >&2; exit 1; }
  handoff_lto=$(awk -F'[= ]' '
      /^CONFIG_LTO_NONE=y/ {print "none"; exit}
      /^CONFIG_LTO_CLANG_FULL=y/ {print "full"; exit}
      /^CONFIG_LTO_CLANG_THIN=y/ {print "thin"; exit}
    ' "$OUT/.config")
  [ -n "$handoff_lto" ] \
    || { echo "ERROR: the Stage 1 handoff in $OUT carries no LTO setting" >&2; exit 1; }
  [ "$handoff_lto" = "$LTO_MODE" ] \
    || { echo "ERROR: the Stage 1 handoff in $OUT was built with --lto $handoff_lto, this run asks for $LTO_MODE" >&2; exit 1; }
  handoff_lv=$(awk -F'"' '/^CONFIG_LOCALVERSION=/ {print $2; exit}' "$OUT/.config")
  [ "$handoff_lv" = "$CONFIG_LOCALVERSION" ] \
    || { echo "ERROR: the Stage 1 handoff carries LOCALVERSION='$handoff_lv', this run asks for '$CONFIG_LOCALVERSION'" >&2; exit 1; }
  echo "reusing the Stage 1 configuration ($LTO_SUFFIX, LOCALVERSION=$handoff_lv)"
  FRAGMENTS=""
else
make -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX" gki_defconfig
"$COMMON/scripts/kconfig/merge_config.sh" -m -O "$OUT" "$OUT/.config" "$ROOT/configs/tapas.fragment"
FRAGMENTS="$ROOT/configs/tapas.fragment"
for name in $(groups_for "$ROOT_FLAVOR" "$FEATURES"); do
  frag="$ROOT/patches/features/$name/fragment"
  [ -f "$frag" ] || continue
  "$COMMON/scripts/kconfig/merge_config.sh" -m -O "$OUT" "$OUT/.config" "$frag"
  FRAGMENTS="$FRAGMENTS $frag"
done

case "$LTO_MODE" in
  thin) lto_cfg="--disable LTO_NONE --disable LTO_CLANG_FULL --enable LTO_CLANG_THIN" ;;
  full) lto_cfg="--disable LTO_NONE --disable LTO_CLANG_THIN --enable LTO_CLANG_FULL" ;;
  none) lto_cfg="--disable LTO_CLANG_FULL --disable LTO_CLANG_THIN --enable LTO_NONE" ;;
esac
# shellcheck disable=SC2086
"$COMMON/scripts/config" --file "$OUT/.config" $lto_cfg
"$COMMON/scripts/config" --file "$OUT/.config" \
  --set-str LOCALVERSION "$CONFIG_LOCALVERSION" \
  --disable LOCALVERSION_AUTO
make -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX" olddefconfig
fi

# Install the stock configuration the Kbuild patch embeds in /proc/config.gz.
# The asset is the full Kconfig output from the ACK gki_defconfig; only its
# header line follows the release being built.
if [ "$STOCK_GROUP" = 1 ]; then
  STOCK_SRC="$ASSETS/stock-gki-${VERSION}.${PATCHLEVEL}.config"
  # The rule reads it from the output directory, so nothing is written into the
  # source tree: the release string names the tree's HEAD and a file dropped in
  # there at build time would move that commit on every build.
  STOCK_DST="$OUT/stock_defconfig"
  [ -f "$STOCK_SRC" ] || { echo "ERROR: $STOCK_SRC is missing" >&2; exit 1; }
  grep -qE '^# Linux/arm64 .* Kernel Configuration$' "$STOCK_SRC" \
    || { echo "ERROR: $STOCK_SRC is not an expanded kernel config" >&2; exit 1; }
  sed "3s|^# Linux/arm64 .* Kernel Configuration$|# Linux/arm64 ${ACK_VERSION} Kernel Configuration|" \
    "$STOCK_SRC" > "$STOCK_DST"
  grep -qx 'CONFIG_LOCALVERSION="-4k"' "$STOCK_DST" \
    || { echo "ERROR: $STOCK_DST does not look like the stock config" >&2; exit 1; }
  grep -q '$(objtree)/stock_defconfig FORCE' "$COMMON/kernel/Makefile" \
    || { echo "ERROR: kernel/Makefile does not embed stock_defconfig (feature stock-config)" >&2; exit 1; }
else
  echo "stock-config: not in the series; skipping stock_defconfig"
fi

# Every symbol a fragment asks for must exist and must have won, or the whole
# group silently shrinks. olddefconfig is the last word, so check afterwards.
check_fragments() {
  local frag line sym want got bad=0
  for frag in $FRAGMENTS; do
    while IFS= read -r line; do
      case "$line" in
        '# CONFIG_'*' is not set')
          sym="${line#\# }"; sym="${sym%% is not set}"
          grep -qx "$line" "$OUT/.config" \
            || { echo "ERROR: $frag asks '$sym' off but it is on" >&2; bad=1; } ;;
        CONFIG_*=*)
          sym="${line%%=*}"
          # A symbol without a prompt cannot be set directly; nothing to check.
          grep -qxF "$line" "$OUT/.config" \
            || { got=$(grep -m1 "^$sym=" "$OUT/.config" || echo "absent"); \
                 echo "ERROR: $frag asks '$line' but the config has '$got'" >&2; bad=1; } ;;
      esac
    done < "$frag"
  done
  return "$bad"
}
check_fragments

grep -qx 'CONFIG_ARM64_4K_PAGES=y' "$OUT/.config" \
  || { echo "ERROR: CONFIG_ARM64_4K_PAGES is not set" >&2; exit 1; }
! grep -qx 'CONFIG_ARM64_16K_PAGES=y' "$OUT/.config" \
  || { echo "ERROR: CONFIG_ARM64_16K_PAGES is set" >&2; exit 1; }

check_selection_config() {
  local pairs neg s group sym groups
  # <group>:<symbol>: a selected group must have its symbol on. That is the
  # direction that catches a fragment which stopped being applied. `root`
  # stands for whichever root group this selection resolved to, since there
  # are two trees behind --root kernelsu-next.
  pairs="root:CONFIG_KSU susfs:CONFIG_KSU_SUSFS bbg:CONFIG_BBG ntsync:CONFIG_NTSYNC networking:CONFIG_IP_SET networking:CONFIG_CIFS droidspaces:CONFIG_SYSVIPC usb-arsenal:CONFIG_USB_F_MASS_STORAGE misc:CONFIG_NF_TABLES nomount:CONFIG_NOMOUNT"
  # The other direction: a symbol that belongs to a group nobody selected
  # must not be there. Only symbols this tree introduces are listed;
  # CONFIG_USB_F_MASS_STORAGE is left out because gki_defconfig's
  # CONFIG_USB_CONFIGFS_MASS_STORAGE selects it on every build.
  neg="root:CONFIG_KSU susfs:CONFIG_KSU_SUSFS bbg:CONFIG_BBG ntsync:CONFIG_NTSYNC networking:CONFIG_IP_SET networking:CONFIG_CIFS droidspaces:CONFIG_SYSVIPC misc:CONFIG_NF_TABLES nomount:CONFIG_NOMOUNT"
  # Read the group list once. Piping it into `grep -q` would be wrong twice
  # over: under `set -o pipefail` a match makes grep exit, the writer dies of
  # SIGPIPE and the pipeline reports 141, so a group that IS selected would
  # look absent.
  groups=" $(groups_for "$ROOT_FLAVOR" "$FEATURES" | tr '\n' ' ') "
  for s in $pairs; do
    group="${s%%:*}"
    sym="${s##*:}"
    if [ "$group" = root ]; then
      group="$(manifest_root_group "$ROOT_FLAVOR" "$FEATURES")"
    fi
    # --root none resolves to no group at all, and an empty name must not be
    # matched against the padded list: the padding itself contains "  ".
    [ -n "$group" ] || continue
    case "$groups" in
      *" $group "*)
        grep -q "^$sym=" "$OUT/.config" \
          || { echo "ERROR: $group is selected but $sym is not set" >&2; exit 1; } ;;
    esac
  done
  for s in $neg; do
    group="${s%%:*}"
    sym="${s##*:}"
    if [ "$group" = root ]; then
      if [ "$ROOT_FLAVOR" = none ]; then
        if grep -q "^$sym=" "$OUT/.config"; then
          echo "ERROR: --root none but $sym is set" >&2
          exit 1
        fi
        continue
      fi
      group="$(manifest_root_group "$ROOT_FLAVOR" "$FEATURES")"
    fi
    # --root none resolves to no group at all, and an empty name must not be
    # matched against the padded list: the padding itself contains "  ".
    [ -n "$group" ] || continue
    case "$groups" in
      *" $group "*) ;;
      *)
        if grep -q "^$sym=" "$OUT/.config"; then
          echo "ERROR: $group was not selected but $sym is set" >&2
          exit 1
        fi ;;
    esac
  done
}
check_selection_config

# make kernelrelease works on the configuration alone, so identity drift is
# caught before a thirty-minute compile instead of after it. syncconfig writes
# include/config/auto.conf, which is what kernelrelease actually reads.
make -s -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX" syncconfig
GOT_KREL=$(make -s -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX" kernelrelease)
echo "kernel.release=$GOT_KREL"
[ "$GOT_KREL" = "$EXPECT_KREL" ] \
  || { echo "ERROR: kernel.release is $GOT_KREL, expected $EXPECT_KREL" >&2; exit 1; }

if [ "${CONFIG_ONLY:-0}" = 1 ]; then
  echo "configuration written to $OUT/.config"
  exit 0
fi

echo "=== Phase 2: GKI Image and in-tree modules ==="
if [ "$STAGE" = "modules" ]; then
  # The previous stage built these and pruned everything else. Rebuilding the
  # tree here would cost the same forty minutes again, so check the handoff
  # instead and go straight to the vendor trees.
  for f in vmlinux arch/arm64/boot/Image Module.symvers; do
    [ -f "$OUT/$f" ] || {
      echo "ERROR: --stage modules needs $OUT/$f from --stage gki" >&2
      exit 1
    }
  done
  echo "using the Stage 1 handoff in $OUT"
  # The handoff carries the host tools Stage 1 built, but a tree configured
  # for a different LTO mode selects different ones (ThinLTO uses genksyms,
  # an LTO_NONE build does not), so make sure they are all there before the
  # vendor trees need them. This only builds scripts/ and the generated
  # headers; the kernel output is untouched.
  run_nice make -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
    HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX" -j"$BUILD_JOBS" prepare
else
  print_stats "phase 2 start"
  # One parallel pass. The old shape ran `all` and then `Image modules` again
  # with -j1, which serialised the tail of a forty-minute build for no gain:
  # `all` already contains both targets. If the parallel pass fails, retry
  # serially so the error names the single target that broke.
  if ! run_nice make -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
      HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX" \
      KBUILD_BUILD_USER="$KBUILD_BUILD_USER" KBUILD_BUILD_HOST="$KBUILD_BUILD_HOST" \
      -j"$BUILD_JOBS" Image modules; then
    echo "ERROR: the parallel build failed; retrying serially to locate it" >&2
    run_nice make -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
      HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX" \
      KBUILD_BUILD_USER="$KBUILD_BUILD_USER" KBUILD_BUILD_HOST="$KBUILD_BUILD_HOST" \
      -j1 Image modules
  fi
  print_stats "phase 2 end"
fi

KREL=$(cat "$OUT/include/config/kernel.release")
[ "$KREL" = "$EXPECT_KREL" ] || { echo "ERROR: kernel.release is $KREL, expected $EXPECT_KREL" >&2; exit 1; }

if [ "$STOCK_GROUP" = 1 ]; then
  # /proc/config.gz must show the stock configuration, not the local overlay.
  IKCONF="$OUT/logs/vmlinux.config"
  "$COMMON/scripts/extract-ikconfig" "$OUT/vmlinux" > "$IKCONF" 2>/dev/null || true
  [ -s "$IKCONF" ] || { echo "ERROR: vmlinux carries no IKCONFIG blob" >&2; exit 1; }
  cmp -s "$STOCK_DST" "$IKCONF" \
    || { echo "ERROR: /proc/config.gz would not match $STOCK_SRC" >&2; exit 1; }
  if grep -qE '^(CONFIG_KSU|CONFIG_KSU_SUSFS|CONFIG_BBG|CONFIG_NOMOUNT)=' "$IKCONF"; then
    echo "ERROR: /proc/config.gz would expose the local overlay" >&2; exit 1
  fi
else
  echo "stock-config: not in the series; skipping the /proc/config.gz stock check"
fi

# And the image itself must (or must not) carry the root implementation.
NM=$(command -v llvm-nm || command -v nm)
"$NM" "$OUT/vmlinux" > "$OUT/logs/vmlinux.nm"
if [ "$ROOT_FLAVOR" = "none" ]; then
  ! grep -qE ' (ksu_|susfs_)' "$OUT/logs/vmlinux.nm" \
    || { echo "ERROR: --root none but vmlinux carries root symbols" >&2; exit 1; }
else
  # Count the exported surface instead of naming one hook: the plain tree and
  # the SUSFS fork do not define the same functions (ksu_handle_execveat exists
  # only in the fork, the plain tree has ksu_handle_execveat_sucompat), and a
  # gate that names a single one rejects a correct kernel. Vanilla carries none
  # of these, so the threshold only has to be far above zero.
  ksu_syms=$(grep -cE ' [TtDdBb] (__)?ksu_' "$OUT/logs/vmlinux.nm" || true)
  [ "${ksu_syms:-0}" -ge 20 ] \
    || { echo "ERROR: $ROOT_FLAVOR vmlinux has $ksu_syms KernelSU symbols, expected the driver to be linked in" >&2; exit 1; }
fi

if [ "$STAGE" = "gki" ]; then
  echo "=== Stage 1 handoff: prune what Stage 2 does not need ==="
  # The handoff artifact is uploaded and downloaded again, so carry the link
  # products and the metadata a `make M=` build reads, not the object tree.
  rm -f "$OUT/vmlinux.o" "$OUT/vmlinux.unstripped" "$OUT"/.tmp_vmlinux*
  find "$OUT" -mindepth 2 -type f \
    ! -path "$OUT/scripts/*" ! -path "$OUT/tools/*" ! -path "$OUT/logs/*" \
    ! -path "$OUT/include/*" \
    \( -name '*.o' -o -name '*.a' -o -name '.*.cmd' -o -name '*.mod' \
       -o -name '*.mod.c' -o -name '*.symversions' -o -name '*.d' \) \
    -delete
  for f in vmlinux arch/arm64/boot/Image Module.symvers .config; do
    [ -f "$OUT/$f" ] || {
      echo "ERROR: the Stage 1 handoff is missing $f" >&2
      exit 1
    }
  done
  echo "=== done: stage gki ($KREL, handoff in $OUT) ==="
  exit 0
fi

# The 7.3 vendor modules are built as external modules but carry the
# intree marker the proven 7.3 build gives them; modpost honors this
# through the KBUILD_MOD_INTREE patch in the kernel series.
export KBUILD_MOD_INTREE=1

echo "=== Phase 3: soc, tapas-extra, adsprpc ==="
print_stats "phase 3 start"
run_nice make -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 -j"$BUILD_JOBS" M="$SOC" \
  KBUILD_BUILD_USER="$KBUILD_BUILD_USER" KBUILD_BUILD_HOST="$KBUILD_BUILD_HOST" \
  NOSTDINC_FLAGS="-nostdinc -I$SOC/include -I$SOC/include/uapi -I$SOC/arch/arm64/include" \
  KCFLAGS="-Wno-error -Werror=incompatible-function-pointer-types -include $SOC/gen/autoconf_vendor.h -I$COMMON -Wno-missing-prototypes -Wno-missing-declarations" \
  modules 2>&1 | tee "$LOGDIR/soc.log"
find "$SOC" -name '*.ko' -exec cp -f {} "$PAYLOAD/" \;
find "$SOC" -type f \( -name '*.o' -o -name '*.a' -o -name '.*.cmd' -o -name '*.mod' -o -name '*.mod.c' \) -delete

for entry in "tapas-extra|" "adsprpc|-include $ASSETS/tp-autoconf.h"; do
  IFS='|' read -r name extra_cflags <<<"$entry"
  run_nice make -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 -j"$BUILD_JOBS" M="$XIAOMI/$name" \
    SOC="$SOC" KBUILD_BUILD_USER="$KBUILD_BUILD_USER" KBUILD_BUILD_HOST="$KBUILD_BUILD_HOST" \
    KBUILD_EXTRA_SYMBOLS="$SOC/Module.symvers" \
    KCFLAGS="-Werror=incompatible-function-pointer-types $extra_cflags" modules 2>&1 | tee "$LOGDIR/$name.log"
  find "$XIAOMI/$name" -name '*.ko' -exec cp -f {} "$PAYLOAD/" \;
  find "$XIAOMI/$name" -type f \( -name '*.o' -o -name '*.a' -o -name '.*.cmd' -o -name '*.mod' -o -name '*.mod.c' \) -delete
done
print_stats "phase 3 end"

echo "=== Phase 4: the 14 techpacks ==="
TPCONF="$ASSETS/tp-autoconf.h"
MMINC="$TP/synx-kernel/msm/synx $TP/synx-kernel/include $TP/synx-kernel/include/uapi $TP/synx-kernel/include/uapi/synx/media $TP/mm-drivers/hw_fence/include $TP/mm-drivers/hfi_core/inc $TP/mm-drivers/msm_ext_display/include $TP/mm-drivers/sync_fence/include $TP/securemsm-kernel/hdcp $TP/securemsm-kernel/include $TP/securemsm-kernel/include/linux $TP/dsp-kernel/include"
RMINC="%D/include %D/include/uapi/linux $TP/datarmnet/core $TP/datarmnet-ext/mem $TP/datarmnet-ext/mem/include $TP/datarmnet-ext/mem/include/uapi/linux $TP/dataipa/drivers/platform/msm/include $TP/dataipa/drivers/platform/msm/include/uapi"
# Features the SM6225 kernel does not provide; the vendor headers turn them on
# unless they are undef'd here.
TP_UFLAGS="-UCONFIG_QCOM_DCVS -UCONFIG_QCOM_DCVS_MODULE -UCONFIG_QCOM_CX_IPEAK -UCONFIG_QCOM_CX_IPEAK_MODULE -UCONFIG_QSEECOM_PROXY -UCONFIG_QSEECOM_PROXY_MODULE -UCONFIG_QCOM_VA_MINIDUMP -UCONFIG_QCOM_VA_MINIDUMP_MODULE -UCONFIG_QCOM_LLCC -UCONFIG_QCOM_LLCC_MODULE -UCONFIG_QCOM_COMMAND_DB -UCONFIG_QCOM_COMMAND_DB_MODULE -UCONFIG_MSM_PERFORMANCE -UCONFIG_MSM_PERFORMANCE_MODULE -UCONFIG_QCOM_PANEL_EVENT_NOTIFIER -UOPLUS_FEATURE_DISPLAY -UCONFIG_OPLUS_FEATURE_DISPLAY -UOPLUS_ARCH_EXTENDS -UCONFIG_OPLUS_ARCH_EXTENDS -UOPLUS_FEATURE_CAMERA_COMMON -UCONFIG_OPLUS_FEATURE_CAMERA_COMMON -UCONFIG_SPECTRA_OPLUS -Werror=incompatible-function-pointer-types"

SYMS="$SOC/Module.symvers"
addsym() { case " $SYMS " in *" $1 "*) ;; *) SYMS="$SYMS $1" ;; esac; }

REPOS=(
  "touch|touch-drivers|TOUCH_ROOT=%D CONFIG_ARCH_KHAJE=y CONFIG_MSM_TOUCH=m|$TP/touch-drivers/include|-DCONFIG_ARCH_KHAJE=1 -DCONFIG_MSM_TOUCH=1"
  "securemsm|securemsm-kernel|SSG_MODULE_ROOT=%D CONFIG_DISABLE_TEST_MODULES=y CONFIG_ARCH_KHAJE=y|$TP/securemsm-kernel/include $TP/securemsm-kernel/include/linux|-DCONFIG_ARCH_KHAJE=1"
  "rmnet_core|datarmnet/core|RMNET_CORE_ROOT=%D CONFIG_ARCH_KHAJE=y|$RMINC|-DCONFIG_ARCH_KHAJE=1"
  "rmnet_wlan|datarmnet-ext/wlan|RMNET_CORE_INC_DIR=$TP/datarmnet/core CONFIG_ARCH_KHAJE=y|$RMINC|-DCONFIG_ARCH_KHAJE=1"
  "dataipa|dataipa|DATAIPA_ROOT=%D CONFIG_ARCH_KHAJE=y CONFIG_IPA3=m CONFIG_GSI=m CONFIG_IPA_CLIENTS_MANAGER=m CONFIG_RMNET_IPA3=y CONFIG_RNDIS_IPA=m|%D $TP/dataipa/drivers/platform/msm/include|-DCONFIG_ARCH_KHAJE=1 -DCONFIG_IPA3_MODULE=1 -DCONFIG_GSI_MODULE=1 -DCONFIG_IPA_CLIENTS_MANAGER_MODULE=1 -DCONFIG_RNDIS_IPA_MODULE=1 -DCONFIG_RMNET_IPA3=1 -DCONFIG_IPA_WDI_UNIFIED_API=1|$XIAOMI/dataipa-headers/include $XIAOMI/dataipa-headers/include/uapi"
  "mmrm|mmrm-driver|MMRM_ROOT=%D CONFIG_MSM_MMRM=m CONFIG_ARCH_KHAJE=y|$MMINC|-DCONFIG_ARCH_KHAJE=1"
  "display|display-drivers|DISPLAY_ROOT=%D CONFIG_DRM_MSM=m CONFIG_ARCH_KHAJE=y CONFIG_DRM_OPLUS=n CONFIG_DRM_OPLUS_NOTIFY=n|$TP/securemsm-kernel/include $TP/securemsm-kernel/include/linux $TP/mm-drivers/msm_ext_display/include|-DCONFIG_ARCH_KHAJE=1 -DCONFIG_DRM_MSM=1"
  "graphics|graphics-kernel|KGSL_PATH=%D CONFIG_ARCH_KHAJE=y CONFIG_QCOM_KGSL=m CONFIG_ARM_SMMU=m|$MMINC|-DCONFIG_ARCH_KHAJE=1 -DCONFIG_QCOM_KGSL=1 -DCONFIG_ARM_SMMU=1"
  "camera|camera-kernel|CAMERA_KERNEL_ROOT=%D KERNEL_ROOT=$COMMON MODNAME=camera CONFIG_ARCH_KHAJE=y CONFIG_ARCH_BENGAL=y|$TP/securemsm-kernel/include $TP/securemsm-kernel/include/linux|-DCONFIG_ARCH_KHAJE=1 -DCONFIG_ARCH_BENGAL=1"
  "video|video-driver|VIDEO_ROOT=%D CONFIG_ARCH_KHAJE=y|$TP/securemsm-kernel/include $TP/securemsm-kernel/include/linux|-DCONFIG_ARCH_KHAJE=1"
  "audio|audio-kernel|AUDIO_ROOT=%D MODNAME=audio_dlkm CONFIG_ARCH_KHAJE=y|$MMINC|-DCONFIG_ARCH_KHAJE=1"
  "wlan_platform|wlan/platform|WLAN_PLATFORM_ROOT=%D CONFIG_ARCH_KHAJE=y CONFIG_CNSS_UTILS=m CONFIG_CNSS_GENL=m CONFIG_WCNSS_MEM_PRE_ALLOC=m CONFIG_CNSS_QMI_SVC=m CONFIG_CNSS_OUT_OF_TREE=y CONFIG_ICNSS2=m CONFIG_ICNSS2_QMI=y|$RMINC|-DCONFIG_ARCH_KHAJE=1"
  "bt|bt-kernel|BT_ROOT=%D CONFIG_ARCH_KHAJE=y CONFIG_MSM_BT_POWER=m CONFIG_BTFM_SLIM=m CONFIG_I2C_RTC6226_QCA=m|$MMINC|-DCONFIG_ARCH_KHAJE=1"
  "wlan|wlan/qcacld-3.0|WLAN_ROOT=%D WLAN_COMMON_ROOT=../qca-wifi-host-cmn MODNAME=wlan DEVNAME=wlan WLAN_CTRL_NAME=wlan WLAN_PROFILE=wlan CONFIG_ARCH_KHAJE=y CONFIG_CNSS_OUT_OF_TREE=y CONFIG_ICNSS2=m CONFIG_QCA_CLD_WLAN=m|$RMINC|-DCONFIG_ARCH_KHAJE=1"
)

for entry in "${REPOS[@]}"; do
  IFS='|' read -r name dir vars incs defs preincs <<<"$entry"
  D="$TP/$dir"
  P=$(dirname "$D")
  vars=${vars//%D/$D}; vars=${vars//%P/$P}
  incs=${incs//%D/$D}; incs=${incs//%P/$P}
  EI=""
  for i in $incs; do EI="$EI -I$i"; done
  # A tree that ships its own copy of a header the soc donor also carries
  # needs that copy first: the donor is the SM8850 tree, one IPA generation
  # newer, and its structures do not match this vendor tree.
  PEI=""
  preincs=${preincs//%D/$D}; preincs=${preincs//%P/$P}
  for i in $preincs; do PEI="$PEI -I$i"; done
  TP_JOBS="$BUILD_JOBS"
  TP_LLD_THREADS="${LLD_THREADS:-2}"
  if [ "$name" = "wlan" ]; then
    # qcacld links its many objects into one large module; a single lld
    # thread keeps that link inside the memory the runner has, while the
    # compile jobs themselves may run in parallel.
    TP_LLD_THREADS=1
  fi
  print_stats "phase 4: $name (j=$TP_JOBS)"
  if ! LLD_THREADS="$TP_LLD_THREADS" run_nice make -C "$COMMON" O="$OUT" ARCH=arm64 LLVM=1 LLVM_IAS=1 M="$D" -j"$TP_JOBS" modules \
    KERNEL_SRC="$COMMON" KERNEL_ROOT="$COMMON" \
    KBUILD_BUILD_USER="$KBUILD_BUILD_USER" KBUILD_BUILD_HOST="$KBUILD_BUILD_HOST" \
    CONFIG_ARCH_KHAJE=y KBUILD_EXTRA_SYMBOLS="$SYMS" \
    NOSTDINC_FLAGS="-nostdinc $PEI -I$SOC/include -I$SOC/include/uapi$EI" \
    KCFLAGS="-Wno-error -include $TPCONF $TP_UFLAGS $defs" $vars > "$LOGDIR/$name.log" 2>&1; then
    echo "ERROR: techpack '$name' failed; tail of $LOGDIR/$name.log:" >&2
    tail -n 120 "$LOGDIR/$name.log" >&2 || true
    exit 1
  fi
  [ -f "$D/Module.symvers" ] && cp "$D/Module.symvers" "$LOGDIR/$name.symvers" && addsym "$LOGDIR/$name.symvers"
  find "$D" -name '*.ko' -exec cp -f {} "$TPMODS/" \;
  if [ "$name" = "wlan" ] && [ -f "$TPMODS/wlan.ko" ]; then
    mv -f "$TPMODS/wlan.ko" "$TPMODS/qca_cld3_wlan.ko"
  fi
  echo "  $name: $(find "$D" -name '*.ko' | wc -l) modules"
  find "$D" -type f \( -name '*.o' -o -name '*.a' -o -name '.*.cmd' -o -name '*.mod' -o -name '*.mod.c' \) -delete
done

echo "=== Phase 5: module gates ==="
grep -rnE "incompatible-function-pointer-types|ERROR: modpost" "$LOGDIR"/*.log && exit 1 || true
for k in "$PAYLOAD"/*.ko "$TPMODS"/*.ko; do
  # A brk #0x55 in a module is the CFI trap: the call would only fail at
  # runtime on the device.
  if llvm-objdump -d "$k" 2>/dev/null | grep -E "brk\s+#0x55" > "$OUT/logs/.brk" && [ -s "$OUT/logs/.brk" ]; then
    echo "FAIL: brk #0x55 in $k" >&2; exit 1
  fi
  intree=$(modinfo -F intree "$k")
  [ "$intree" = "Y" ] || { echo "FAIL: intree marker missing in $k" >&2; exit 1; }
  vm=$(modinfo -F vermagic "$k")
  case "$vm" in
    "$KREL"\ *) ;;
    *) echo "FAIL: vermagic of $k is '$vm', expected '$KREL ...'" >&2; exit 1 ;;
  esac
done

echo "=== Phase 6: stage1, vendor_dlkm and the AnyKernel3 zip ==="
if ! grep -qx "CONFIG_MODULE_SIG=y" "$OUT/.config"; then
  echo "ERROR: module signing is off in $OUT/.config; the kernel would taint E" >&2
  exit 1
fi
for f in "$SIGN_FILE" "$SIGN_KEY" "$SIGN_CERT"; do
  [ -e "$f" ] || { echo "ERROR: $f is missing; the kernel build did not produce it" >&2; exit 1; }
done
STAGE1_TAR="$OUT/stage1_modules.tar.gz"
VDLKM_IMG="$OUT/vdlkm_tapas.img"

# The hash comes from the configuration Phase 1 wrote, so read it here and not
# before the tree is configured.
SIGN_HASH=$(sed -n 's/^CONFIG_MODULE_SIG_HASH="\{0,1\}\([a-z0-9]*\)"\{0,1\}$/\1/p' "$OUT/.config" | head -n1)
SIGN_HASH=${SIGN_HASH:-sha1}

clean_build_tmp
python3 "$SCRIPTS/stage1.py" \
  --kout "$OUT" --soc "$SOC" --payload "$PAYLOAD" --tpmods "$TPMODS" \
  --qcom-mods "$TP" --vendor-dir "$XIAOMI" \
  --assets "$ASSETS" --strip "$(command -v llvm-strip)" \
  --check-modules "$SCRIPTS/check_modules.py" \
  --sign-file "$SIGN_FILE" --sign-key "$SIGN_KEY" --sign-cert "$SIGN_CERT" \
  --sign-hash "$SIGN_HASH" \
  --out-tar "$STAGE1_TAR"

python3 "$SCRIPTS/vendor_dlkm.py" \
  --kout "$OUT" --soc "$SOC" --payload "$PAYLOAD" --tpmods "$TPMODS" \
  --qcom-mods "$TP" --vendor-dir "$XIAOMI" \
  --assets "$ASSETS" --strip "$(command -v llvm-strip)" \
  --check-modules "$SCRIPTS/check_modules.py" \
  --mkfs-erofs "$(command -v mkfs.erofs)" --fsck-erofs "$(command -v fsck.erofs)" \
  --sign-file "$SIGN_FILE" --sign-key "$SIGN_KEY" --sign-cert "$SIGN_CERT" \
  --sign-hash "$SIGN_HASH" \
  --out-img "$VDLKM_IMG"

AK3_WORK="$OUT/ak3"
rm -rf "$AK3_WORK"
cp -a "$AK3_TPL" "$AK3_WORK"
rm -rf "$AK3_WORK/boot-files"
cp -f "$OUT/arch/arm64/boot/Image" "$AK3_WORK/Image"
cp -f "$STAGE1_TAR" "$AK3_WORK/stage1_modules.tar.gz"
cp -f "$VDLKM_IMG" "$AK3_WORK/vdlkm_tapas.img"

ZIP_NAME="AnyKernel3-${KREL}.zip"
# The template carries no built-in version: every string that names one is
# rewritten here, so a bump cannot leave a stale release in the installer.
sed -i "s/^kernel\.string=.*/kernel.string=${KREL} (${LTO_SUFFIX}) by onurbbr/" "$AK3_WORK/anykernel.sh"
# The zip name is the release alone, so the banner is where the installer
# names the root implementation and the groups this build carries.
{
  echo "========================================"
  echo "  ${KREL} Universal AK3"
  echo "  LTO      : ${LTO_SUFFIX}"
  echo "  Devices  : tapas / topaz (SM6225)"
  echo "  Android  : 13 - 18+ (Stage1 + DLKM)"
  echo "  Root     : $(root_display_name "$ROOT_FLAVOR")"
  if [ -n "$FEATURES" ]; then
    echo "  Features :"
    for _feat in $FEATURES; do
      echo "    - $(feature_display_name "$_feat")"
    done
  else
    echo "  Features : none"
  fi
  echo "========================================"
} > "$AK3_WORK/banner"

rm -f "$OUT_DIR/$ZIP_NAME"
(cd "$AK3_WORK" && zip -r9 "$OUT_DIR/$ZIP_NAME" . -x '*.git*')
# One checksum per zip in the directory, regenerated so a second variant
# does not overwrite the first one's line.
(cd "$OUT_DIR" && sha256sum ./*.zip > SHA256SUMS && cat SHA256SUMS)

# The KernelSU-Next manager APK is not built here; fetch the one published
# for the pinned commit when the output directory has none yet.  A missing
# token or network problem must not fail a finished kernel build.
if [ "$ROOT_FLAVOR" != "none" ]; then
  existing_apk="$(find "$OUT_DIR" -type f -name '*.apk' -print -quit 2>/dev/null || true)"
  if [ -z "$existing_apk" ]; then
    echo "=== Manager APK ==="
    if ! "$ROOT/scripts/fetch-manager.sh" --root "$ROOT_FLAVOR" --out "$OUT_DIR/managers"; then
      echo "WARNING: could not download the manager APK (network/token problem); skipping" >&2
    fi
  fi
fi

echo "=== done: $OUT_DIR/$ZIP_NAME ==="
