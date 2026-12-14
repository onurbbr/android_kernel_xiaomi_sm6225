#!/usr/bin/env bash
# Re-download the stock GKI configuration vendored as
# assets/stock-gki-6.18.config.
#
#   scripts/refresh-stock-config.sh [--commit SHA] [--out FILE] [--common DIR]
#
# The artefact is an arm64 Image published with the GKI prebuilts; its
# embedded configuration is what /proc/config.gz presents after the build.
# This is a manual step: the asset is pinned, so a build never downloads it.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=config/sources.env
. "$ROOT/configs/sources.env"

COMMIT="$STOCK_COMMIT"
OUT="$ROOT/assets/stock-gki-6.18.config"
COMMON="${COMMON:-$ROOT/workspace/common}"
URL_BASE="https://android.googlesource.com/kernel/prebuilts/6.18/arm64"

usage() {
  cat <<'EOF'
usage: scripts/refresh-stock-config.sh [options]

  --commit SHA    prebuilts commit to download (default: STOCK_COMMIT)
  --out FILE      where to write the config (default: the vendored asset)
  --common DIR    ACK tree holding scripts/extract-ikconfig
  -h, --help      this text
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

[ -x "$COMMON/scripts/extract-ikconfig" ] || {
  echo "ERROR: $COMMON/scripts/extract-ikconfig is missing;" >&2
  echo "       run scripts/fetch-sources.sh first or pass --common" >&2
  exit 1
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/stock-config.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

echo "==> downloading kernel-6.18-gz at ${COMMIT:0:12}"
curl -fsSL "${URL_BASE}/+/${COMMIT}/kernel-6.18-gz?format=TEXT" -o "$TMP/img.b64"
base64 -d "$TMP/img.b64" | gunzip -c > "$TMP/Image"

echo "==> extracting the embedded configuration"
"$COMMON/scripts/extract-ikconfig" "$TMP/Image" > "$TMP/kconfig"

grep -qx 'CONFIG_IKCONFIG=y' "$TMP/kconfig" || {
  echo "ERROR: the extracted file is not a kernel configuration" >&2
  exit 1
}

mkdir -p "$(dirname "$OUT")"
cp "$TMP/kconfig" "$OUT"
echo "==> wrote $OUT"
echo "    $(wc -l < "$OUT") lines, $(sed -n '3p' "$OUT")"
