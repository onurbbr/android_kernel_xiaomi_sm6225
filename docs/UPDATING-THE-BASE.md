# Updating the base

The kernel sources are not in this repository. `scripts/fetch-sources.sh`
clones an Android Common Kernel (ACK) release and applies
`patches/kernel`. ACK publishes one release per quarter on `android.googlesource.com/kernel/common`
(`android18-7.3` = 7.3.3), and keeps a long-term branch that follows the
stable line between them:

| branch | release |
|---|---|
| `android18-7.3-lts` | Linux 7.3.3 (what we build) |
| `android18-7.3` | Linux 7.3.3 |

We build the LTS branch, so a bump moves to the newest merge on it. The pin lives in `configs/sources.env`
(`ACK_REF`, `ACK_COMMIT`, `ACK_VERSION`); a bump moves it and, if needed,
adapts the patch series.

## Before you start

    scripts/check-patches.sh --ref android18-7.3-lts

This clones the candidate ref into a temporary directory and applies the
whole kernel series with `git am --3way`, stopping at the first patch that
conflicts. It prints the patch, the conflicting files, and leaves the
repository untouched. A release that touches no file we changed reports
`all <n> kernel patches apply cleanly to <ref>`, where `<n>` is the
number of files in `patches/kernel`.

## Doing the bump

1. For each patch `check-patches.sh` reports, rebase it onto the new ref:

       git clone --depth 1 --branch <ref> \
         https://android.googlesource.com/kernel/common /tmp/ack
       cd /tmp/ack
       git am /path/to/repo/patches/kernel/00XX-*.patch   # up to the failure
       # resolve the conflict, then:
       git am --continue
       git format-patch -1 -o /tmp/new
       cp /tmp/new/0001-*.patch /path/to/repo/patches/kernel/00XX-<same-name>.patch

   Resolve each conflict the way the surrounding upstream code is written.
   Our patches are small and usually only add a call or a hook; when ACK
   refactored the surrounding block, take ACK's shape and re-add only the
   local line. Do not restore a structure upstream has moved away from.
2. Update `ACK_REF`, `ACK_COMMIT` and `ACK_VERSION` in
   `configs/sources.env`.
3. Run `scripts/check-patches.sh` again until the series is clean.

Vendor patches (`patches/vendor/`) are pinned to their own upstreams and do
not move with ACK.

## The feature series

`patches/features/series` lists the groups, in the order they are applied,
each tagged `always`, `root` or `feature`. A group is a directory
with `NNNN-*.patch` files, an optional `fragment`, and a README that records
its upstream repository, commit and licence.

The same file drives `fetch-sources.sh` (which patches apply), `build.sh`
(which fragments merge, in which order) and `check-patches.sh`, so the three
cannot drift apart.

When a new release breaks a feature:

1. `scripts/check-patches.sh --root kernelsu-next --features all --ref <ref>`
   names the group patch that failed. Feature patches are applied with `git apply`, so the
   failure is reported per file rather than as an `am` stop.
2. Rebase the patch against a tree that already has the kernel series and the
   earlier feature groups applied, regenerate it with
   `git format-patch -1 --relative=tree` so it stays `-p1`-applicable, and
   replace the file under the same name.
3. Apply it with `git apply --check -v` and read the output: a patch whose
   context has moved entirely exits 0 while printing that it was skipped, so
   the exit code alone does not prove it applied.
4. Update the feature's README with what the port changed.

A feature whose upstream has no port for the new release is removed from
`series` rather than shipped as a no-op: a patch that applies but changes
nothing would still be listed, built and reported as present.

## After the bump

The release string is derived at build time, not written into the tree:
`build.sh` reads `KMI_GENERATION` and `BRANCH` from the fetched
the tree's constants file (`build.config.constants`, or `bazel/constants.scl`
where 7.3 keeps it), `SUBLEVEL` from the fetched `Makefile`, and the git
lineage from the workspace repository, so `kernel.release` and the installer
text follow the sources. A fetch builds that repository with a fixed identity
and fixed dates, which is what makes the string reproducible for the same
pins. What still names a release by hand is prose only:

| file | what to change |
|---|---|
| `configs/sources.env` | `ACK_REF`, `ACK_COMMIT`, `ACK_VERSION` |
| `README.md`, `NOTICE` | the release named in the prose |

`configs/tapas.fragment`, `assets/` and the installer template are
independent of the ACK version; they need attention only if a new release
changes a Kconfig symbol or a module's interface. `build.sh` validates every
`CONFIG_...` line of every fragment after `olddefconfig` and fails with the
symbol and the value it actually got, so a symbol that no longer resolves is
reported instead of dropped. `--config-only` runs that check and the release
assertion; it does not compile.

## Then

Build a selection in CI (`Actions -> build`, with `root` and `features`).
A base bump changes thousands of files, so nothing short of a full build and a
boot on the device verifies it. At least one build with `--root none
--features none` and one with `--root kernelsu-next --features all` covers the
two ends. `build.sh --config-only` for each is the cheap check: it proves the
fragments resolve and that the release string is what the tree says, before
anything is compiled.

The workflow runs two jobs, `build-gki` and `build-modules`, because a
ThinLTO link plus fourteen vendor trees does not fit in one runner's time
limit. The first runs `build.sh --stage gki` and uploads the pruned `out/` as
an artifact; the second downloads it and runs `--stage modules`. A failure in
either job shows which half broke, and the artifact between them is what the
second job builds against, so a handoff that loses `vmlinux` or
`Module.symvers` fails immediately instead of silently rebuilding.
