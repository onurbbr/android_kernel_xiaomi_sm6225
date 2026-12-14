# Building locally

The build works off a desktop or laptop, on any distribution that has the
tools below. Nothing about it assumes GitHub; the workflow runs the same
script. `scripts/check-host.sh` reports what this machine is missing.

```
scripts/check-host.sh
./build.sh --root kernelsu-next --features susfs,bbg
```

`build.sh` fetches the sources itself: the workspace is a cache of the patch
series, and it is refilled when it is missing or was built for another
selection. On a warm source cache that costs a few seconds, and a rebuild of
the same tree skips it entirely. `--fetch-only` stops after the fetch and
`--no-fetch` turns it off for a workspace you manage yourself. `--clean`
resets the working state without deleting the finished artifacts: it removes
`workspace/` and `out/`, restores the cached clones in `sources/repos/` so any
hand edits in the fetched trees are dropped, and leaves `out-release/` and
`prebuilts/` in place. Combine it with `--fetch-only` to clean and refill the
workspace in one run.

The selection is two independent options. `--root` is `kernelsu-next` or
`none` (the default); `--features` is a comma-separated list of the groups in
`patches/features/series`, or `all` / `none` (the default). `--root none
--features ntsync,bbg` is a plain kernel with two extra drivers;
`--features susfs` without a root is refused, because there would be nothing
for it to hide.

`--root kernelsu-next` builds plain KernelSU-Next; add `susfs` to `--features`
and the same root resolves to the fork that carries the kernel-side SUSFS
glue. You never name the tree, only what you want it to do.

Artifacts land in `out-release/`: `AnyKernel3-<release>.zip` and `SHA256SUMS`. The
first script clones the pinned sources into `workspace/` and applies
`patches/`; the second configures, builds, gates and packages. The build uses
FullLTO unless `--lto` asks for another mode (see below).

## The toolchain

The compiler is not a host choice. The kernel is built with Google's clang for
Android, the one AOSP ships for kernel work, and `build.sh` fetches it into
`prebuilts/` on the first run:

    prebuilts/clang-repo/clang-r596125/bin   clang, ld.lld and the LLVM binutils
    prebuilts/kbt/linux_musl-x86/bin          pahole, mkfs.erofs, fsck.erofs
    prebuilts/make43/bin                      GNU Make 4.3

`scripts/fetch-toolchain.sh` does that on its own too, and `--force` re-clones
after the pin changes. It is the same prebuilt the CI workflow uses, and the
script refuses a clang that does not report the pinned directory name.

Use it rather than the host compiler. This tree enables `CONFIG_CFI` and
`CONFIG_LTO_CLANG_THIN`, so the compiler decides the kCFI type hashes that the
kernel and every vendor module must agree on: a kernel built by one clang and
modules built by another do not load together, and the failure shows up on the
device, not at build time. A different clang also differs in which warnings
`-Werror` turns into errors, so "green on my machine" would say nothing about
CI.

`CLANG_BIN`, `KBUILD_TOOLS_BIN` and `MAKE43_BIN` still override the three
directories. The pins (`CLANG_DIR`, `CLANG_BRANCH` and friends) live at the top
of `scripts/fetch-toolchain.sh`; changing one means changing the CI cache key
as well.

## What else has to be installed

- `python3`, `rsync`, `zip`, `unzip`, `bc`, `flex`, `bison`, `cpio`, `curl`,
  `git`, `zstd`, and a host `gcc`/`g++`.

- The kernel's own host tools (`scripts/gendwarfksyms`,
  `tools/bpf/resolve_btfids`) need development headers of **libdw/elfutils,
  libelf, zlib and OpenSSL**. They are compiled with the host compiler before
  the kernel starts, so on a distribution that keeps them outside the default
  include path — NixOS, most notably — export `CPATH` and `LIBRARY_PATH`
  instead of editing the tree.

- Nothing else. `pahole`, `mkfs.erofs`, `fsck.erofs` and GNU Make come from
  `prebuilts/`: the AOSP `mkfs.erofs` is the one built with libselinux, so it
  has the `--file-contexts` option that puts the SELinux labels into the
  vendor_dlkm image, and the prebuilt make is 4.3, which is what the vendor
  Kbuild files parse under.

## The source cache

`fetch-sources.sh` keeps every upstream clone in `sources/repos/` at the top of
the repository and exports a clean copy of the pinned commit into the
workspace. The cache outlives the workspace, so a second workspace, or a rerun
after `rm -rf workspace`, costs a copy rather than a download -- the kernel
tree alone is two gigabytes.

The cache never holds a patched tree: patches are applied to the export, so the
checkout in `sources/` is always exactly what the pin names. `build.sh`'s
workspace guard covers the exported tree, not the cache.

- `--source-cache DIR` keeps the clones somewhere else (CI points it at the
  job's cache directory).
- `--list-cache` prints each cached repository, its commit and its size.
- `--pull` refreshes the cached clones from their remotes before use. Only a
  branch pin (`--ack-ref`) needs it, and it is turned on automatically for
  one; every other pin is an exact commit.
- `sources/` is git-ignored. Deleting it is always safe; the next run clones
  again.

## The two variables that matter

`HOSTCC`/`HOSTCXX` default to `gcc`/`g++` (the kernel maps `HOSTCC=clang`
when `CC=clang`, and a clang that cannot see the host's libc headers breaks
the first host tool). Override only if your clang does see them.

`LOCALVERSION` is exported empty by `build.sh`. That is deliberate: without
it `scripts/setlocalversion` appends `+` to the release string, which then
disagrees with the version inside the packaged `anykernel.sh`. When invoking
`make` by hand instead of through `build.sh`, pass `LOCALVERSION=`.

The release string carries the git lineage a GKI kernel reports, for example
`6.18.67-android17-6-00031-gc5621bfcbe39`: the kernel version, the name of the
kernel, the KMI generation from `build.config.constants`, the number of commits
the workspace carries above the imported release, and the workspace HEAD. The
same pins always produce the same string.

`--release-id NAME` replaces that name, and `--release-parts` says which of the
rest follow it. The parts are `kmi`, `scm` and `sha`; a plain name adds that
part, a `no`-prefixed name leaves it out, and they are always written in the
order `kmi`, `scm`, `sha`:

    --release-id perf                                 6.18.67-perf
    ... --release-parts noscm,nosha                   6.18.67-perf-6
    ... --release-parts nokmi,nosha                   6.18.67-perf-00033
    ... --release-parts nokmi,noscm                   6.18.67-perf-g<csha>
    ... --release-parts nokmi                         6.18.67-perf-00033-g<csha>
    ... --release-parts noscm                         6.18.67-perf-6-g<csha>
    ... --release-parts nosha                         6.18.67-perf-6-00033
    ... (nothing)                                     6.18.67-perf-6-00033-g<csha>

`--release-parts none` drops all three, and `--release-id perf --release-parts
nokmi,noscm,nosha` is the same string as `--release-id perf` alone. The default
is `--release-parts kmi,scm,sha` with the Android release as the name, so
nothing changes unless you ask. Dropping `kmi` is what makes the
string stop looking like a GKI identity to `libvintf.so`, which parses exactly
`x.y.z-androidNN-K` and falls back to the bare version when that does not
match. Android 13-15 aborts on a GKI Android release it does not know ("17"),
and the stock ROM on this device is Android 15 — `--release-id perf` (or
`--localversion -tapas-v1.0`) is the way past it.

Modules are untouched by this: `same_magic()` ignores the release field once a
module carries symbol CRCs, and `kernel/module/version.c` in this tree accepts a
CRC difference as long as the module names the same `major.minor` series, so a
6.18 module still loads on any 6.18 release string.

The build checks the string it produced against the one it expects, so a typo
fails before anything compiles.

## NixOS

Nothing to set up. `build.sh` reads `/etc/os-release`, and on NixOS re-executes
itself inside `scripts/nix/shell.nix`, so the command is the same one as
everywhere else:

    ./build.sh --root kernelsu-next --features susfs,bbg

The reason is the toolchain: Google's prebuilt clang is linked against the
classic FHS layout (`/lib64/ld-linux-*`, the usual `/usr/lib` search path) and
NixOS has neither, so the binary cannot start there. `scripts/nix/shell.nix` is
a `buildFHSEnv` sandbox that provides that layout, and the same shell supplies
the host tools (python3, rsync, zip, bc, flex, bison, cpio, git, curl) and the
libdw, libelf, zlib and OpenSSL headers the kernel's own host programs need.

Nothing in that shell decides which compiler is used: `build.sh` points itself
at `prebuilts/` either way, so a NixOS build and a CI build run the identical
clang. `scripts/check-host.sh` re-enters the same shell, so it reports on the
environment the build will really use.

The entry prints `=== NixOS: entering ... ===` when it does this. Set
`TAPAS_IN_NIX_SHELL=1` to suppress it and run against the host environment,
which is what CI does. Debian and the CI images skip the whole path.

If `<nixpkgs>` is not in `NIX_PATH`, point at a channel explicitly:

    NIX_PATH=nixpkgs=channel:nixos-unstable \
      build.sh --root none --features none

## Memory and LTO

Three modes are selectable with `--lto`:

| mode | what it does | memory |
|---|---|---|
| `full` (default) | one link over the whole kernel | needs ~16 GB; a FullLTO link was OOM-killed here with 8 GB free |
| `thin` | ThinLTO, one module at a time | links with about 8 GB free |
| `none` | no LTO at all | least memory, largest image |

FullLTO is the default. ThinLTO and NoLTO were measured to leave this device
without a working modem and without the wcn3990 Bluetooth stack: they boot, and
then the radio side falls over. Treat those two as the ones to suspect first if
the radio misbehaves on a kernel built with them.

Whatever the mode, give the machine several GB of swap.

## Splitting the build in two

A FullLTO run on GitHub's runners outlives a single job, so `build.sh` can be
stopped after the kernel and run again later for the vendor side:

```sh
build.sh --root kernelsu-next --features all --stage gki      # Image, vmlinux
build.sh --root kernelsu-next --features all --stage modules  # vendor trees + zip
```

`--stage gki` keeps the image, `vmlinux`, `Module.symvers` and the config and
deletes every object, archive and command file from `out/` (a linked tree
shrinks from several GB to under one). `--stage modules` refuses to start
unless those four are present, then skips the kernel build entirely. The
existing `make M=` path does not need the `built-in.a` files, so the vendor
modules and the packaging steps run unchanged. `--stage all` is the default and
does both in one process.

## The manager APK

A kernel with `--root kernelsu-next` needs the manager app that matches it: the
kernel carries a version code and the hash of the certificate it will trust, and
the app checks both when it talks to the driver. `scripts/fetch-manager.sh`
downloads it from the CI run of the commit the kernel vendors:

```sh
scripts/fetch-manager.sh --root kernelsu-next --features bbg
scripts/fetch-manager.sh --root kernelsu-next --features susfs --spoofed
```

The release page is the wrong source. Upstream publishes the release APK from
an older commit, so its version code trails the one the built kernel reports
(for v3.4.2 the release page carries 33355 while the branch is at 33760) and
the manager refuses to install. The script therefore looks for the workflow run
whose `head_sha` is the pinned commit, falls back to the upstream branch tip
when the pin is on a fork, and then refuses the download unless the certificate
hash is one listed in the vendored `KSU_NEXT_MANAGER_LIST` and the version code
in the file name is the one this build computes (`30000 +` the commit count of
the merge base). A mismatch is an error, not a warning.

Downloads are authenticated, so a token is required: `GITHUB_TOKEN`, `GH_TOKEN`
or an existing `gh auth login`. In CI the workflow runs the same script but only
when a `MANAGER_TOKEN` secret exists, because the built-in token cannot read
another repository's artifacts.

## Troubleshooting

- `dwarf.h: No such file or directory`, `libelf.h: No such file or
  directory` — the host headers above. `scripts/check-host.sh` prints which
  ones.
- `prerequisites cannot be defined in recipes` — make 4.4.
- `unrecognized option '--file-contexts'` — `mkfs.erofs` without libselinux.
- `No rule to make target .../sm6225_iosched.o` — the kernel patch series
  did not apply in full; re-run `fetch-sources.sh` rather than building a
  half-patched tree. `build.sh` refuses a workspace whose recorded
  manifest hash does not match the repository.
- `kernel.release is 6.18.67-android17-6+` — something dirtied the source
  tree after `fetch-sources.sh` ran, or `LOCALVERSION=` was not passed to a
  manual `make`. `build.sh` writes nothing into the source tree, so the only
  way to dirty it is to edit it by hand.
- `ERROR: ... is not a git repository` — `COMMON` points at a tree that
  `fetch-sources.sh` did not create; the release string is read from its
  history.
