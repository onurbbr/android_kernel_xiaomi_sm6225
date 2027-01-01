# Building locally

The build works off a desktop or laptop, on any distribution that has the tools
below, and runs the same script as the GitHub workflow.
`scripts/check-host.sh` reports what this machine is missing.

```sh
scripts/check-host.sh
./build.sh --root kernelsu-next --features susfs
./build.sh --root kernelsu-next --features susfs,bbg,networking,droidspaces,usb-arsenal,ntsync,unicode-fix,performance,misc,nomount
```

`build.sh` fetches the sources itself: the workspace is a cache of the patch
series, and it is refilled when it is missing or was built for another
selection. `--fetch-only` stops after the fetch and `--no-fetch` turns it off
for a workspace you manage yourself. `--clean` removes `workspace/` and `out/`,
restores the cached clones in `sources/repos/`, and leaves `out-release/` and
`prebuilts/` in place.

## Selection

`--root` is `kernelsu-next` (the default) or `none`. `--features` is a
comma-separated list of the groups in `patches/features/series` (`susfs`,
`bbg`, `networking`, `droidspaces`, `usb-arsenal`, `ntsync`, `unicode-fix`,
`performance`, `misc`, `nomount`), or `all` / `none` (the default).
`--features susfs` without a root is refused.

`--root kernelsu-next` builds plain KernelSU-Next; add `susfs` and the root
resolves to the pershoot KernelSU-Next fork that carries the kernel-side SUSFS
glue. You never name the tree, only what you want it to do.

Artifacts land in `out-release/`: `AnyKernel3-<release>.zip` and `SHA256SUMS`.
After packaging, `build.sh` fetches the matching KernelSU-Next manager APK into
`out-release/managers/` when `--root` is not `none` and no `*.apk` exists under
`out-release/` yet; a network or token failure prints a warning and is skipped.

## The toolchain

The kernel is built with Google's clang for Android, not the host's, and
`build.sh` fetches it into `prebuilts/` on the first run:

    prebuilts/clang-repo/clang-r596125/bin   clang, ld.lld and the LLVM binutils
    prebuilts/kbt/linux_musl-x86/bin         pahole, mkfs.erofs, fsck.erofs
    prebuilts/make43/bin                     GNU Make 4.3

The clang directory is read from the fetched tree's `build.config.constants`
(or `bazel/constants.scl` on 7.3), so bumping the ACK base moves the toolchain
with it; `TOOLCHAIN_CLANG_DIR` in `configs/sources.env` is only the fallback.
`scripts/fetch-toolchain.sh` does the fetch on its own too, and `--force`
re-clones after a pin change.

Use the prebuilt rather than the host compiler: this tree enables `CONFIG_CFI`
and an LTO mode, so the compiler decides the kCFI type hashes that kernel and
vendor modules must agree on.

`CLANG_BIN`, `KBUILD_TOOLS_BIN` and `MAKE43_BIN` override the three
directories.

## What else has to be installed

- `python3`, `rsync`, `zip`, `unzip`, `bc`, `flex`, `bison`, `cpio`, `curl`,
  `git`, `zstd`, and a host `gcc`/`g++`.
- Development headers for libdw/elfutils, libelf, zlib and OpenSSL for the
  kernel's own host tools. On NixOS export `CPATH` and `LIBRARY_PATH`.
- `pahole`, `mkfs.erofs`, `fsck.erofs` and GNU Make 4.3 come from `prebuilts/`.

## The source cache

`fetch-sources.sh` keeps every upstream clone in `sources/repos/` and exports a
clean copy of the pinned commit into the workspace. The cache never holds a
patched tree. `--source-cache DIR` relocates it (CI points at the job cache),
`--list-cache` prints what is cached, and `--pull` refreshes branch pins.

## Release string

`LOCALVERSION` is exported empty by `build.sh` so `scripts/setlocalversion` does
not append `+`. The release string carries the git lineage, for example
`7.3.6-android18-0-00028-g5a5b1aac8b27`: kernel version, Android branch name
and KMI generation from the fetched tree's constants, commit count above the
imported release, and workspace HEAD.

`--release-id NAME` and `--release-parts LIST` work as on `main`: the parts are
`kmi`, `scm` and `sha`, always in that order, and a `no`-prefixed name leaves
one out. `--release-parts none` drops all three. The default is
`--release-parts kmi,scm,sha` with the Android release name.

Modules are unaffected by the release suffix: `kernel/module/version.c` in this
series accepts a CRC difference as long as the module names the same
`major.minor` series, so a 7.3 module still loads on any 7.3 release string.

## NixOS

`build.sh` detects NixOS in `/etc/os-release` and re-executes itself inside
`scripts/nix/shell.nix`, a `buildFHSEnv` sandbox that provides the FHS layout
for the prebuilt clang and the host tools/headers. The compiler still comes
from `prebuilts/`. Set `TAPAS_IN_NIX_SHELL=1` to suppress the re-entry, and
point `NIX_PATH=nixpkgs=channel:nixos-unstable` if `<nixpkgs>` is not in
`NIX_PATH`.

## Memory and LTO

| mode | what it does |
|---|---|
| `full` (default) | one link over the whole kernel, needs ~16 GB |
| `thin` | ThinLTO, links with about 8 GB free |
| `none` | no LTO, least memory, largest image |

The first boot gate uses `--lto none` (or `thin`) unless the owner chooses
otherwise; the default stays FullLTO for release builds.

## Splitting the build in two

```sh
build.sh --root kernelsu-next --features susfs,bbg --stage gki      # Image, vmlinux
build.sh --root kernelsu-next --features susfs,bbg --stage modules  # vendor trees + zip
```

`--stage gki` keeps the image, `vmlinux`, `Module.symvers` and the config and
prunes every object; `--stage modules` continues from that handoff. The CI
workflow uses this split.

## The manager APK

`scripts/fetch-manager.sh` downloads the KernelSU-Next manager APK matching the
pinned commit after checking its signing certificate and version code:

```sh
scripts/fetch-manager.sh --root kernelsu-next
```

It needs a GitHub token (`GITHUB_TOKEN`, `GH_TOKEN` or `gh auth login`). CI
runs it only when a `MANAGER_TOKEN` secret exists, and `build.sh` invokes it
automatically after packaging when `out-release/` has no manager APK yet,
skipping with a warning if the download cannot be made.

## Config-only check

`./build.sh --root kernelsu-next --features susfs --config-only` merges the
fragments, runs `olddefconfig`, validates every requested CONFIG symbol and
checks the release string without compiling.

## Troubleshooting

- Missing headers: run `scripts/check-host.sh`.
- `prerequisites cannot be defined in recipes` — make 4.4; use the prebuilt
  4.3.
- `unrecognized option '--file-contexts'` — `mkfs.erofs` without libselinux.
- `kernel.release is 7.3.6-android18-...`: the workspace was dirty after
  `fetch-sources.sh`, or `LOCALVERSION=` was not passed to a manual `make`.
