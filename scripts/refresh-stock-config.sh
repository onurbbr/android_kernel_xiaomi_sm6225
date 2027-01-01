#!/usr/bin/env bash
# Re-create the stock GKI configuration vendored as
# assets/stock-gki-<major>.<minor>.config.
#
#   scripts/refresh-stock-config.sh [--commit SHA] [--out FILE] [--common DIR]
#
# The artefact is arch/arm64/configs/gki_defconfig from the ACK tree
# (kernel/common) at STOCK_COMMIT, expanded by Kconfig against a pristine
# checkout of that same commit, the way a GKI build lays it out.  This is a
# manual step: the asset is pinned, so a build never downloads it.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# On NixOS the prebuilt AOSP clang only runs inside the FHS sandbox.
. "$ROOT/scripts/nix/wrap.sh"
nix_reexec "$ROOT/scripts/nix/shell.nix" "$ROOT/scripts/refresh-stock-config.sh" "$@"
# shellcheck source=configs/sources.env
. "$ROOT/configs/sources.env"
# shellcheck source=scripts/lib/ackconf.sh
. "$ROOT/scripts/lib/ackconf.sh"

MM="${ACK_VERSION%.*}"
COMMIT="$STOCK_COMMIT"
OUT="$ROOT/assets/stock-gki-${MM}.config"
URL_BASE="https://android.googlesource.com/kernel/common"
# The source cache keeps the pristine ACK checkout; the workspace has the
# local overlay applied and would leak its Kconfig defaults into the config.
COMMON="${COMMON:-${SOURCE_CACHE:-$ROOT/sources}/repos/common}"

usage() {
  cat <<'EOF'
usage: scripts/refresh-stock-config.sh [options]

  --commit SHA    ACK commit to download (default: STOCK_COMMIT)
  --out FILE      where to write the config (default: the vendored asset)
  --common DIR    pristine ACK checkout at COMMIT (default: sources/repos/common)
  -h, --help      this text

The expansion runs with the same AOSP prebuilt clang the build uses, derived
from CLANG_VERSION in the ACK constants (prebuilts/clang-repo/clang-<ver>),
fetching it with scripts/fetch-toolchain.sh when missing.  CLANG_BIN,
CLANG_DIR and PREBUILTS override it.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --commit) COMMIT="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --common) COMMON="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -f "$COMMON/Makefile" ] || {
  echo "ERROR: $COMMON/Makefile is missing;" >&2
  echo "       run scripts/fetch-sources.sh or pass --common DIR" >&2
  exit 1
}
if [ -d "$COMMON/.git" ]; then
  got=$(git -C "$COMMON" rev-parse HEAD 2>/dev/null || true)
  [ "$got" = "$COMMIT" ] || {
    echo "ERROR: $COMMON is at ${got:-unknown}, expected $COMMIT" >&2
    echo "       point --common at a pristine checkout of the pinned commit" >&2
    exit 1
  }
fi

PREBUILTS="${PREBUILTS:-$ROOT/prebuilts}"
CLANG_VERSION=$(ack_const "$COMMON" CLANG_VERSION || true)
if [ -n "$CLANG_VERSION" ]; then
  CLANG_DIR="${CLANG_DIR:-clang-$CLANG_VERSION}"
else
  echo "WARNING: the ACK constants have no CLANG_VERSION; falling back to" >&2
  echo "         $TOOLCHAIN_CLANG_DIR" >&2
  CLANG_DIR="${CLANG_DIR:-$TOOLCHAIN_CLANG_DIR}"
fi
if [ -z "${CLANG_BIN:-}" ] && [ -x "$PREBUILTS/clang-repo/$CLANG_DIR/bin/clang" ]; then
  CLANG_BIN="$PREBUILTS/clang-repo/$CLANG_DIR/bin"
fi
if [ -z "${CLANG_BIN:-}" ]; then
  echo "==> fetching the AOSP prebuilt clang ($CLANG_DIR)"
  CLANG_DIR="$CLANG_DIR" "$ROOT/scripts/fetch-toolchain.sh" --prebuilts "$PREBUILTS" \
    || { echo "ERROR: cannot fetch the prebuilt toolchain" >&2; exit 1; }
  CLANG_BIN="$PREBUILTS/clang-repo/$CLANG_DIR/bin"
fi
[ -x "$CLANG_BIN/clang" ] || {
  echo "ERROR: clang is missing in $CLANG_BIN" >&2
  exit 1
}
clang_version="$("$CLANG_BIN/clang" --version 2>/dev/null || true)"
case "$clang_version" in
  *"$CLANG_DIR"*) ;;
  *) echo "WARNING: $CLANG_BIN/clang does not report $CLANG_DIR (got: ${clang_version%%$'\n'*})" >&2 ;;
esac
echo "==> using $("$CLANG_BIN/clang" --version 2>/dev/null | sed -n '1p')"
export PATH="$CLANG_BIN:$PATH"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/stock-config.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

echo "==> downloading arch/arm64/configs/gki_defconfig at ${COMMIT:0:12}"
curl -fsSL "${URL_BASE}/+/${COMMIT}/arch/arm64/configs/gki_defconfig?format=TEXT" \
  -o "$TMP/gki_defconfig.b64"
base64 -d "$TMP/gki_defconfig.b64" > "$TMP/gki_defconfig"

grep -qx 'CONFIG_LOCALVERSION="-4k"' "$TMP/gki_defconfig" || {
  echo "ERROR: the downloaded file is not the GKI defconfig" >&2
  exit 1
}

mkdir -p "$TMP/out"
echo "==> expanding gki_defconfig through Kconfig"
if ! make -C "$COMMON" O="$TMP/out" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
    HOSTCC="${HOSTCC:-gcc}" HOSTCXX="${HOSTCXX:-g++}" \
    gki_defconfig > "$TMP/kconfig.log" 2>&1; then
  tail -n 60 "$TMP/kconfig.log" >&2
  echo "ERROR: Kconfig failed to expand gki_defconfig" >&2
  exit 1
fi
CONFIG="$TMP/out/.config"
[ -s "$CONFIG" ] || { echo "ERROR: Kconfig produced no .config" >&2; exit 1; }

grep -qx '^# Automatically generated file; DO NOT EDIT\.$' "$CONFIG" || {
  echo "ERROR: the expanded config has no generated header" >&2
  exit 1
}
grep -q '^# Linux/arm64 .* Kernel Configuration$' "$CONFIG" || {
  echo "ERROR: the expanded config has no Linux/arm64 header" >&2
  exit 1
}
grep -qx 'CONFIG_LOCALVERSION="-4k"' "$CONFIG" || {
  echo "ERROR: the expanded config lost CONFIG_LOCALVERSION" >&2
  exit 1
}
grep -qx 'CONFIG_IKCONFIG=y' "$CONFIG" || {
  echo "ERROR: the expanded config does not enable IKCONFIG" >&2
  exit 1
}
if grep -qE '^CONFIG_(KSU|KSU_SUSFS|BBG|NOMOUNT)=' "$CONFIG"; then
  echo "ERROR: the expanded config carries local overlay options; use a pristine tree" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUT")"
cp "$CONFIG" "$OUT"
echo "==> wrote $OUT"
echo "    $(wc -l < "$OUT") lines, $(sed -n '3p' "$OUT")"
