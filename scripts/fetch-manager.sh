#!/usr/bin/env bash
# Fetch the manager APK that matches the kernel this repository builds.
#
#   scripts/fetch-manager.sh [--root kernelsu-next|none] [--out DIR]
#                          [--spoofed] [--source-cache DIR]
#
# The kernel embeds a version code and a signing-certificate hash; the manager
# app checks both. A GitHub release asset whose version code matches the
# pinned kernel is preferred; otherwise the script falls back to the GitHub
# Actions artifact of the commit the kernel vendors (or the branch tip when a
# fork-only commit has no CI of its own). An APK from a different commit
# reports a different version and is rejected.
#
# Everything is verified before the file is kept: the certificate hash must be
# one the vendored Kbuild accepts, and the version code in the file name must
# be the one this build reports. A mismatch is a hard error, not a warning:
# shipping an APK the kernel refuses is worse than shipping none.
#
# A token is required, because artifact downloads are authenticated. Sources,
# in order: $GITHUB_TOKEN, $GH_TOKEN, `gh auth token`. The token needs access
# to the upstream repository - in CI the built-in token only reaches this
# repository, so pass a personal access token in $GITHUB_TOKEN.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=config/sources.env
. "$ROOT/configs/sources.env"
# shellcheck source=lib/manifest.sh
. "$ROOT/scripts/lib/manifest.sh"
# shellcheck source=lib/sourcecache.sh
. "$ROOT/scripts/lib/sourcecache.sh"

ROOT_FLAVOR="none"
OUT_DIR="$ROOT/out-release/managers"
SPOOFED=0

usage() {
  cat <<'EOF'
usage: scripts/fetch-manager.sh [options]

  --root NAME        root implementation: kernelsu-next or none (default: none)
  --out DIR          where to keep the APK (default: out-release/managers)
  --spoofed          also fetch the build that hides the app's name/version
  --source-cache DIR the repository cache fetch-sources.sh uses (default:
                     ./sources); only read here, to count commits for the
                     version code
  -h, --help         this text
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT_FLAVOR="$2"; shift 2 ;;
    --out) OUT_DIR="$2"; shift 2 ;;
    --spoofed) SPOOFED=1; shift ;;
    --source-cache) SOURCE_CACHE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

log()  { echo "==> $*" >&2; }
info() { echo "    $*" >&2; }
warn() { echo "    warning: $*" >&2; }
die()  { echo "ERROR: $*" >&2; exit 1; }

manifest_root_valid "$ROOT_FLAVOR" >/dev/null || exit 2

# Both KernelSU-Next trees share their merge base, so they report the same
# version code and accept the same manager. The features therefore do not
# change which APK matches; the plain root group is the right lookup either way.
GROUP="$(manifest_root_group "$ROOT_FLAVOR")"
if [ -z "$GROUP" ]; then
  log "no root implementation selected; there is no manager to fetch"
  exit 0
fi

case "$GROUP" in
  kernelsu)       P="FEATURE_KERNELSU" ;;
  kernelsu-susfs) P="FEATURE_KERNELSU_SUSFS" ;;
  *) die "unknown root group '$GROUP'" ;;
esac
eval "REMOTE=\${${P}_REMOTE:?}"
eval "COMMIT=\${${P}_COMMIT:?}"
eval "BRANCH=\${${P}_BRANCH:-dev}"

# The manager CI lives in the upstream repository, not in the fork. The fork's
# merges keep the version code, so the upstream run for the merge base is the
# one that publishes an APK this kernel accepts.
UPSTREAM_REMOTE="$FEATURE_KERNELSU_REMOTE"

log "manager for --root $ROOT_FLAVOR"
info "kernel tree: $GROUP at ${COMMIT:0:12}"

# ----------------------------------------------------------------- tasks ---

# The certificate hashes the vendored Kbuild accepts, straight from the patch
# that will be applied: the built kernel carries exactly these values.
expected_hashes() {
  local patch
  patch="$(find "$ROOT/patches/features/$GROUP" -maxdepth 1 -name '*.patch' | LC_ALL=C sort | head -n 1)"
  [ -n "$patch" ] || return 0
  # `+KSU_NEXT_MANAGER_LIST := 0x3e6:hash,0x338:hash` and the single
  # `+KSU_NEXT_MANAGER_HASH := hash` default.
  grep -ho '^+KSU_NEXT_MANAGER_LIST := .*' "$patch" 2>/dev/null \
    | sed 's/^+KSU_NEXT_MANAGER_LIST := //' | tr ',' '\n' | sed 's/^0x[0-9a-f]*://' || true
  grep -ho '^+KSU_NEXT_MANAGER_HASH := [0-9a-f]*' "$patch" 2>/dev/null \
    | sed 's/^+KSU_NEXT_MANAGER_HASH := //' || true
}

# The version code the kernel reports: 30000 + the commit count of the merge
# base with the upstream branch, the same arithmetic as fetch-sources.sh.
expected_code() {
  local repo base
  repo="$(source_repo_path "${GROUP/kernelsu/ksun}")"
  [ -d "$repo/.git" ] || return 0
  git -C "$repo" cat-file -e "$COMMIT^{commit}" 2>/dev/null || return 0
  base="$(git -C "$repo" merge-base "$COMMIT" "refs/remotes/origin/$BRANCH" 2>/dev/null)" || base="$COMMIT"
  [ -n "$base" ] || return 0
  echo $((30000 + $(git -C "$repo" rev-list --count "$base")))
}

# sha256 of the APK's signing certificate, read out of the v2 signature block.
# Packages signed v3+ also carry a v2 block, so this works for both.
apk_cert_sha256() {
  python3 - "$1" <<'PY'
import hashlib, struct, sys

data = open(sys.argv[1], "rb").read()
eocd = data.rfind(b"PK\x05\x06")
if eocd < 0:
    sys.exit("not a zip")
cd = struct.unpack_from("<I", data, eocd + 16)[0]
if data[cd - 16:cd] != b"APK Sig Block 42":
    sys.exit("no APK signing block")
size = struct.unpack_from("<Q", data, cd - 24)[0]
pos, end = cd - 8 - size + 8, cd - 24
while pos < end:
    ln = struct.unpack_from("<Q", data, pos)[0]
    pos += 8
    ident = struct.unpack_from("<I", data, pos)[0]
    pos += 4
    val = data[pos:pos + ln - 4]
    pos += ln - 4
    if ident != 0x7109871A:          # v2 signature scheme
        continue
    # The value is a length-prefixed sequence of length-prefixed signers; the
    # first one is enough. Each signer is signed data, signatures, public key,
    # and the certificate is the second element inside the signed data.
    off = 4
    slen = struct.unpack_from("<I", val, off)[0]
    off += 4
    signer = val[off:off + slen]
    sdlen = struct.unpack_from("<I", signer, 0)[0]
    signed = signer[4:4 + sdlen]
    r = 4 + struct.unpack_from("<I", signed, 0)[0]   # skip the digests
    clen = struct.unpack_from("<I", signed, r)[0]
    r += 4
    certs = signed[r:r + clen]
    n = struct.unpack_from("<I", certs, 0)[0]
    print(hashlib.sha256(certs[4:4 + n]).hexdigest())
    sys.exit(0)
sys.exit("no v2 signature block")
PY
}

# --------------------------------------------------------------- github ---

TOKEN="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
if [ -z "$TOKEN" ] && command -v gh >/dev/null 2>&1; then
  TOKEN="$(gh auth token 2>/dev/null || true)"
fi
if [ -z "$TOKEN" ]; then
  die "no GitHub token (set GITHUB_TOKEN or GH_TOKEN, or log in with gh);
     artifact downloads are authenticated"
fi

gh_get() { # <url> [output file]
  local url="$1" out="${2:-}"
  # The APK artifacts are ~17 MB and a slow runner can take minutes; the
  # max-time bounds a stalled connection, not a slow one.
  local -a args=(--fail --silent --show-error --location --retry 3 --retry-delay 3
                 --max-time 600 -H "Accept: application/vnd.github+json"
                 -H "Authorization: Bearer $TOKEN")
  if [ -n "$out" ]; then
    curl "${args[@]}" -o "$out" "$url"
  else
    curl "${args[@]}" "$url"
  fi
}

gh_get_asset() { # <url> <output file>
  local url="$1" out="$2"
  local -a args=(--fail --silent --show-error --location --retry 3 --retry-delay 3
                 --max-time 600 -H "Accept: application/octet-stream"
                 -H "Authorization: Bearer $TOKEN")
  curl "${args[@]}" -o "$out" "$url"
}

owner_repo() { printf '%s' "$1" | sed -e 's#^https://github.com/##' -e 's#\.git$##'; }

run_for_sha() { # <slug> <workflow> <sha>
  local slug="$1" wf="$2" sha="$3"
  [ -n "$sha" ] || return 0
  gh_get "https://api.github.com/repos/$slug/actions/workflows/$wf/runs?head_sha=$sha&status=success" \
    | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["workflow_runs"][0]["id"])
except Exception: print("")'
}

run_for_branch() { # <slug> <workflow> <branch>
  local slug="$1" wf="$2" branch="$3"
  gh_get "https://api.github.com/repos/$slug/actions/workflows/$wf/runs?branch=$branch&status=success&per_page=1" \
    | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["workflow_runs"][0]["id"])
except Exception: print("")'
}

branch_tip() { # <repo url> <branch>
  git ls-remote "$1" "refs/heads/$2" 2>/dev/null | cut -f1
}

# ------------------------------------------------------------------ main ---

SLUG="$(owner_repo "$UPSTREAM_REMOTE")"
WORKFLOW="build-manager-ci.yml"
WANT="manager"
[ "$SPOOFED" = 1 ] && WANT="manager,manager-spoofed"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/tapas-manager.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

EXPECT_HASHES="$(expected_hashes || true)"
EXPECT_CODE="$(expected_code || true)"
mkdir -p "$OUT_DIR"
KEPT=0

# Prefer the GitHub release asset when its version code matches this kernel.
# The manager CI workflow is not run for every tag commit (v3.5.0 only had a
# release run), and its latest artifact can lag the pinned tag by a version.
if [ -n "$EXPECT_CODE" ]; then
  if gh_get "https://api.github.com/repos/$SLUG/releases?per_page=30" > "$WORK/releases.json" 2>/dev/null; then
    mapfile -t REL_ASSETS < <(RELEASES="$WORK/releases.json" WANT_SPOOFED="$SPOOFED" EXPECT_CODE="$EXPECT_CODE" python3 - <<'PY'
import json, os, re
want_spoofed = os.environ.get("WANT_SPOOFED") == "1"
want_code = os.environ.get("EXPECT_CODE", "")
for rel in json.load(open(os.environ["RELEASES"])):
    for a in rel.get("assets", []):
        name = a.get("name", "")
        if "KernelSU_Next_" not in name or not name.lower().endswith(".apk"):
            continue
        low = name.lower()
        if any(x in low for x in ("debug", "riscv64", "armeabi", "x86")):
            continue
        spoofed = "spoofed" in low
        if spoofed and not want_spoofed:
            continue
        m = re.search(r"_([0-9]{4,})[-.]", name)
        code = m.group(1) if m else ""
        if want_code and code != want_code:
            continue
        print(a["id"], rel.get("tag_name", ""), name, int(spoofed))
PY
)
    REL_FOUND_NORMAL=0
    REL_FOUND_SPOOFED=0
    for rel in "${REL_ASSETS[@]}"; do
      read -r AID RTAG ANAME ASPOOFED <<< "$rel"
      info "downloading release asset $RTAG/$ANAME ($AID)"
      if ! gh_get_asset "https://api.github.com/repos/$SLUG/releases/assets/$AID" "$WORK/rel-$AID.apk"; then
        warn "cannot download release asset $ANAME"
        continue
      fi
      cert="$(apk_cert_sha256 "$WORK/rel-$AID.apk")" || {
        warn "$ANAME: cannot read the signing certificate"
        continue
      }
      if [ -n "$EXPECT_HASHES" ] && ! printf '%s\n' "$EXPECT_HASHES" | grep -qix "$cert"; then
        warn "$ANAME: certificate $cert is not one the kernel accepts"
        continue
      fi
      code="$(printf '%s' "$ANAME" | sed -n 's/.*_\([0-9]\{4,\}\)[^0-9].*/\1/p')"
      short="$(printf '%s' "$ANAME" | sed -n 's/.*KernelSU_Next_\(v[^-_]*\).*/\1/p')"
      [ -n "$short" ] || short="unknown"
      if [ "$ASPOOFED" = 1 ]; then
        out="KernelSU-Next-${short}-${code:-x}-spoofed.apk"
        REL_FOUND_SPOOFED=1
      else
        out="KernelSU-Next-${short}-${code:-x}.apk"
        REL_FOUND_NORMAL=1
      fi
      cp -f "$WORK/rel-$AID.apk" "$OUT_DIR/$out"
      info "kept $out (version ${code:-?}, certificate ${cert:0:12})"
      KEPT=$((KEPT + 1))
    done
    if [ "$REL_FOUND_NORMAL" = 1 ] && { [ "$SPOOFED" = 0 ] || [ "$REL_FOUND_SPOOFED" = 1 ]; }; then
      log "managers in $OUT_DIR"
      ls -1 "$OUT_DIR"/*.apk | sed 's#^#    #' >&2
      exit 0
    fi
  fi
fi

RUN="$(run_for_sha "$SLUG" "$WORKFLOW" "$COMMIT")"
if [ -z "$RUN" ] && [ "$COMMIT" != "$(branch_tip "$UPSTREAM_REMOTE" dev || true)" ]; then
  # A fork-only commit has no CI of its own; the merge base does, and the
  # version code is the same because both were pinned at that merge base.
  TIP="$(branch_tip "$UPSTREAM_REMOTE" dev || true)"
  if [ -n "$TIP" ]; then
    info "${COMMIT:0:12} has no manager CI; trying the upstream dev tip ${TIP:0:12}"
    RUN="$(run_for_sha "$SLUG" "$WORKFLOW" "$TIP")"
  fi
fi
if [ -z "$RUN" ]; then
  warn "no successful manager build for ${COMMIT:0:12}; using the latest on $BRANCH"
  RUN="$(run_for_branch "$SLUG" "$WORKFLOW" "$BRANCH")"
fi
[ -n "$RUN" ] || die "no manager build found for $SLUG ($WORKFLOW)"

log "run $RUN ($SLUG)"

# The run publishes more than the API's default 30 artifacts (lkm, ksud, manager, mappings), so ask for a full page.
gh_get "https://api.github.com/repos/$SLUG/actions/runs/$RUN/artifacts?per_page=100" > "$WORK/artifacts.json"

mapfile -t ARTS < <(WANT="$WANT" python3 - "$WORK/artifacts.json" <<'PY'
import json, os, sys
want = [w for w in os.environ.get("WANT", "").split(",") if w]
for a in json.load(open(sys.argv[1])).get("artifacts", []):
    if not a.get("expired") and (not want or a.get("name") in want):
        print(a["id"], a["name"])
PY
)
[ "${#ARTS[@]}" -gt 0 ] || die "run $RUN published no artifact named $WANT"

for art in "${ARTS[@]}"; do
  read -r AID ANAME <<< "$art"
  info "downloading $ANAME ($AID)"
  gh_get "https://api.github.com/repos/$SLUG/actions/artifacts/$AID/zip" "$WORK/$AID.zip" \
    || die "cannot download artifact $ANAME"
  unzip -t -q "$WORK/$AID.zip" >/dev/null 2>&1 \
    || die "artifact $ANAME is not a complete zip (the download was cut short)"
  mkdir -p "$WORK/$AID"
  unzip -q -o "$WORK/$AID.zip" -d "$WORK/$AID" || die "artifact $ANAME is not a zip"

  found=0
  while IFS= read -r apk; do
    name="$(basename "$apk")"
    case "$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" in
      *debug*|*riscv64*|*armeabi*|*x86*) continue ;;
    esac
    found=1

    # The version code is the last _<digits>- segment of the file name.
    code="$(printf '%s' "$name" | sed -n 's/.*_\([0-9]\{4,\}\)[-.].*/\1/p')"
    if [ -n "$EXPECT_CODE" ] && [ -n "$code" ] && [ "$code" != "$EXPECT_CODE" ]; then
      die "$name reports version $code, this kernel reports $EXPECT_CODE
     the run is from a different commit than the one pinned in sources.env"
    fi

    cert="$(apk_cert_sha256 "$apk")" || die "$name: cannot read the signing certificate"
    if [ -n "$EXPECT_HASHES" ]; then
      printf '%s\n' "$EXPECT_HASHES" | grep -qix "$cert" \
        || die "$name: certificate $cert is not one the kernel accepts
     expected one of: $(printf '%s' "$EXPECT_HASHES" | tr '\n' ' ')"
    else
      warn "$name: the vendored Kbuild lists no manager hash; not checked"
    fi

    # A stable name that says which app and version it is, so the artifact is
    # recognisable without unzipping the original.
    short="$(printf '%s' "$name" | sed -n 's/.*KernelSU_Next_\(v[^-]*\).*/\1/p')"
    [ -n "$short" ] || short="unknown"
    case "$ANAME" in
      *poofed*) out="KernelSU-Next-${short}-${code:-x}-spoofed.apk" ;;
      *)        out="KernelSU-Next-${short}-${code:-x}.apk" ;;
    esac
    cp -f "$apk" "$OUT_DIR/$out"
    info "kept $out (version ${code:-?}, certificate ${cert:0:12})"
    KEPT=$((KEPT + 1))
  done < <(find "$WORK/$AID" -name '*.apk' -type f | LC_ALL=C sort)

  [ "$found" = 1 ] || warn "artifact $ANAME contained no usable APK"
done

[ "$KEPT" -gt 0 ] || die "no manager APK was kept"
log "managers in $OUT_DIR"
ls -1 "$OUT_DIR"/*.apk | sed 's#^#    #' >&2
