# Linux 7.3 for the Xiaomi Redmi Note 12 (SM6225 / khaje)

A kernel tree for the Qualcomm SM6225 platform as it ships on the Redmi Note
12 (`tapas`) and its NFC variant (`topaz`). This is the `dev` branch: the
curated Linux 7.3 tree laid out like `main`, tracking Google's Android Common
Kernel `android18-7.3-lts` branch (Linux 7.3.6) with the Qualcomm vendor
drivers the board needs built as external modules.

The branch carries the complete feature-group set from `main`, main's merged
board fragment, the tapas naming, the split soc patch series and the main
kernel patches that apply to Linux 7.3.6. BakaSU, ColorOS, the legacy
`/dev/ion` bridge, kprofiles, the MGLRU/sched series and BBRv3 remain deferred
(see `docs/DEFERRED.md`).

The repository stores the work, not the sources. `./build.sh` fetches the
pinned revisions, applies the patch series and builds the result.

## Target device and base

| Component | Details |
|---|---|
| Device | Xiaomi Redmi Note 12 (`tapas`) and its NFC variant (`topaz`) |
| SoC / platform | Qualcomm SM6225-AD (Snapdragon 685), platform `khaje` |
| Kernel base | Android Common Kernel `android18-7.3-lts` (pinned Linux 7.3.6) |
| Default root | KernelSU-Next (`--root kernelsu-next`) |
| Features | `susfs`, `bbg`, `networking`, `droidspaces`, `usb-arsenal`, `ntsync`, `unicode-fix`, `performance`, `misc`, `nomount`; default none |
| SELinux | enforcing, whatever the selection |

The pin lives in `configs/sources.env`; a base bump moves `ACK_REF`,
`ACK_COMMIT` and `ACK_VERSION` (see `docs/UPDATING-THE-BASE.md`).

## Status

The device booted Android (`kernelsu-next` + `susfs`) after the shared-GPIO
and netbpfload fixes. The branch has since grown with the main feature
groups, merged fragment and additional main kernel patches; those additions
have passed the static checks and need the owner's next rebuild/flash before
they are called device-verified. See `docs/CURRENT-STATE.md` for the exact
verification state.

## Selection

The two choices are independent:

| option | values | default |
|---|---|---|
| `--root` | `kernelsu-next` or `none` | `kernelsu-next` |
| `--features` | comma-separated groups, `all` or `none` | `none` |
| release string | `7.3.6-android18-0-<count>-g<csha>` | derived from the tree |

`--root kernelsu-next` builds plain KernelSU-Next. Adding `susfs` resolves the
root to the SUSFS fork of KernelSU-Next that carries the kernel-side glue;
`--root none --features susfs` is refused because there would be nothing to
hide.

```sh
./build.sh --root kernelsu-next --features susfs
./build.sh --root kernelsu-next --features susfs,bbg,networking,droidspaces,usb-arsenal,ntsync,unicode-fix,performance,misc,nomount
./build.sh --root kernelsu-next --features none
./build.sh --root none --features none
```

`--localversion STR`, `--release-id NAME` and `--release-parts LIST` work as on
`main`; see `docs/BUILDING-LOCALLY.md`.

### Feature groups

`patches/features/series` carries the same groups as `main`:

| group | what it adds | licence |
|---|---|---|
| stock-config | embeds the expanded stock GKI config in `/proc/config.gz` | GPL-2.0-only |
| kernelsu | KernelSU-Next kernel driver (upstream `dev`) | GPL-2.0 (kernel subtree) |
| kernelsu-susfs | the pershoot KernelSU-Next fork with SUSFS glue | GPL-2.0 (kernel subtree) |
| susfs | SUSFS v2.4.0 path, mount and uname hiding | GPL-3.0 |
| bbg | Baseband Guard LSM | GPL-2.0 |
| networking | ipset, CIFS and firewall configuration | GPL-2.0 |
| droidspaces | SysV IPC ABI padding and container configuration | GPL-3.0 |
| usb-arsenal | USB mass-storage DVD emulation and config | GPL-3.0 |
| ntsync | NT synchronization primitive configuration | GPL-2.0 |
| unicode-fix | ext4/unicode empty-decomposition fix | GPL-2.0 |
| performance | small copy, GC, freeze and dcache tunings | GPL-2.0 |
| misc | overlayfs, tmpfs, nftables and related config | GPL-2.0 |
| nomount | path redirection without a mount | GPL-2.0 |

`stock-config` is an `always` group. Its asset is the ACK
`arch/arm64/configs/gki_defconfig` at the pinned commit, expanded through
Kconfig into a full `.config`; `build.sh` installs it as `stock_defconfig`
and the patched `kernel/Makefile` embeds it so `/proc/config.gz` presents
the stock configuration rather than this build's overlay.

Still deferred (see `docs/DEFERRED.md`): BakaSU, ColorOS compatibility,
legacy A11 `/dev/ion`, kprofiles (added later as its own patch), Boeffla
wakelock blocker, HZ_500, MGLRU/EEVDF/slub series, schedutilmium, BBRv3, ZRAM
tiered compression, the remaining performance kernel patches and the vendor
driver hooks for kprofiles.

## Layout

```
patches/kernel        the 7.3 kernel series; applied with `git am`
patches/vendor/soc    local state of the OnePlus SM8850 driver subset
patches/vendor/techpacks  one patch per Qualcomm khaje vendor module tree
patches/features      root/feature patch groups, `series` selects the order
patches/xiaomi        board extras (fingerprint, vibrator, NFC, ...) and adsprpc
build.sh              fetch, patch, configure, build, gate and package
configs               source pins and the gki_defconfig overlay for this board
assets                module load lists, symbol filters, tp-autoconf.h
scripts/fetch-sources.sh   clone the pins, apply the patches into workspace/
scripts/fetch-toolchain.sh the prebuilt clang, kernel-build-tools and make
scripts/check-patches.sh   dry-run a selection against any ACK ref
scripts/fetch-manager.sh   the manager APK that matches the built kernel
scripts/check-host.sh      report what this machine is missing
scripts/lib                selection manifest, ACK constants and source cache
scripts/python             stage1 / vendor_dlkm assemblers, module checker
scripts/nix                the NixOS shell the build re-enters
packaging             AnyKernel3 template
docs                  build and update notes, current state
workspace             created by fetch-sources.sh; not tracked
```

## Building

The compiler is fetched automatically: `build.sh` reads the clang version from
`build.config.constants` (or `bazel/constants.scl` on 7.3) and fetches Google's
prebuilt clang, kernel-build-tools (`pahole`, `mkfs.erofs`, `fsck.erofs`) and
GNU Make 4.3 into `prebuilts/` (`scripts/fetch-toolchain.sh`). The same prebuilt
is used by CI.

```sh
./build.sh --root kernelsu-next --features susfs --lto none --jobs 4
./build.sh --root kernelsu-next --features susfs,bbg,networking,droidspaces,usb-arsenal,ntsync,unicode-fix,performance,misc,nomount --lto none --jobs 4
./build.sh --root kernelsu-next --features susfs --config-only
./build.sh --clean
```

The build configures `arch/arm64/configs/gki_defconfig`, merges
`configs/tapas.fragment` and each feature fragment, builds the kernel image
and modules, builds `workspace/soc` (12 split patches), `workspace/xiaomi` (including `adsprpc`) and the vendor trees
under `workspace/techpacks/vendor/qcom/opensource`, runs the module gates,
then assembles the first-stage module tarball, the `vendor_dlkm` EROFS image
and `out-release/AnyKernel3-<release>.zip`.  When a root is selected and
`out-release/` has no manager APK yet, the finished build tries to download the
matching KernelSU-Next manager APK into `out-release/managers/` and skips with
a warning if the network or GitHub token is unavailable.

`docs/BUILDING-LOCALLY.md` covers toolchain directories, LTO choice, the source
cache, the manager APK and the two-stage build; `scripts/check-host.sh` reports
what the machine is missing.

The owner runs every full build and every flash; agents only do static checks,
patch work and `--config-only` verification unless asked otherwise.

## AnyKernel3 installer

The installer in `packaging/anykernel3` is the universal layout booted on the
7.3 tree: it flashes the kernel image to `boot`, swaps the stage 1 modules
inside `vendor_boot` (converting an `lz4_lg` ramdisk to `lz4_legacy` when
needed), writes `vdlkm_tapas.img` to `vendor_dlkm` (direct mapper or super
extents), disables AVB on `vbmeta`/`vbmeta_system`, and saves a flashable
backup of the previous partitions to internal storage before flashing.

## Licensing

The kernel and the vendor trees are GPL-2.0 (see `LICENSE`). Some feature
groups carry GPL-3.0 material (SUSFS); `NOTICE` lists each component with its
real licence and copyright holders. Every feature is a separate patch group, so
a build without it leaves no trace of it in the kernel. The AnyKernel3 template
bundles third-party binaries under their own licences; see `NOTICE`.
