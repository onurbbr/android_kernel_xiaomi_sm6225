# Updating the base

The kernel sources are not in this repository. `scripts/fetch-sources.sh`
clones an Android Common Kernel (ACK) release and applies `patches/kernel`.

This branch tracks the `android18-7.3-lts` branch on
`android.googlesource.com/kernel/common`. The pin lives in
`configs/sources.env` (`ACK_REF`, `ACK_COMMIT`, `ACK_VERSION`); at the time of
writing it is `eeb97cbfb69f326d2a90a3de6db6b4c7a95b3bf7` (Linux 7.3.6).

The version and Android identity are derived from the fetched tree:
`VERSION`, `PATCHLEVEL` and `SUBLEVEL` from `Makefile`, and `BRANCH` /
`KMI_GENERATION` from `build.config.constants` (or `bazel/constants.scl` on
7.3), via `scripts/lib/ackconf.sh`.

## Before you start

    scripts/check-patches.sh --root kernelsu-next --features susfs --ref android18-7.3-lts

This clones the candidate ref into a temporary directory and applies the whole
kernel series with `git am --3way`, stopping at the first conflict. It prints
the patch and conflicting files and leaves the repository untouched. It then
checks that the selected feature groups apply with `git apply`.

## Doing the bump

1. Resolve the current `android18-7.3-lts` head and its Linux version:

       git ls-remote https://android.googlesource.com/kernel/common refs/heads/android18-7.3-lts
       curl -sL 'https://android.googlesource.com/kernel/common/+/refs/heads/android18-7.3-lts/Makefile?format=TEXT' | base64 -d | sed -n '1,5p'

2. For each patch that conflicts, rebase it in a scratch clone of the new ref,
   keeping the same logical split under `patches/kernel/NNNN-*.patch`.
3. Update `ACK_REF`, `ACK_COMMIT` and `ACK_VERSION` in `configs/sources.env`.
4. Run `scripts/check-patches.sh` for `--root none --features none`,
   `--root kernelsu-next --features none` and
   `--root kernelsu-next --features susfs` until clean.
5. Run `./build.sh ... --config-only` for the same selections; update
   `configs/tapas.fragment` if a symbol disappeared or changed.
6. Build and boot on the device (owner) before claiming the bump works.

Vendor patches (`patches/vendor/`) are pinned to their own upstreams and do not
move with ACK; if a new ACK breaks a vendor module build, update the matching
patch under `patches/vendor/`.

## The feature series

`patches/features/series` lists the groups, in the order they are applied,
each tagged `always`, `root` or `feature`. A group directory has `NNNN-*.patch`
files, an optional `fragment` and a README recording upstream, commit and
licence. The same file drives `fetch-sources.sh`, `build.sh` and
`check-patches.sh`.

On this branch the series is intentionally minimal: `root kernelsu`,
`root kernelsu-susfs` and `feature susfs`.

After a bump, the release string follows the tree automatically; prose only
needs updating where it names the release (`README.md`, `NOTICE`,
`docs/CURRENT-STATE.md`).
