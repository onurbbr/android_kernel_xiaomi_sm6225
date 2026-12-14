# Linux 7.3 for the Xiaomi Redmi Note 12 (SM6225 / khaje)

A kernel tree for the Qualcomm SM6225 platform as it ships on the Redmi Note
12 (`tapas`) and its NFC variant (`topaz`). It is built from the Android
Common Kernel 7.3 LTS branch (Linux 7.3.3), with the Qualcomm
vendor drivers the board needs built as external modules. It follows Google's
quarterly ACK releases: the base is a published ref, not a local merge, and
moves forward by rebasing the patch series onto the next one (see
`docs/UPDATING-THE-BASE.md`).

The repository stores the work, not the sources. Nothing from the kernel or
from Qualcomm is vendored: `./build.sh` clones the pinned revisions, applies the
patch series and builds the result. A clone is a few tens of megabytes.

Every change against the Android Common Kernel is a patch in `patches/kernel`:
one logical change per commit, with the message and signoff a kernel
maintainer would expect. Every optional feature is a patch group under
`patches/features` that the build selects.

## Target device

| Component | Details |
|---|---|
| Device | Xiaomi Redmi Note 12 (`tapas`) and its NFC variant (`topaz`) |
| SoC / platform | Qualcomm SM6225-AD (Snapdragon 685), platform `khaje` |
| Vendor base | the 5.15 vendor userspace the phone ships (HyperOS 2.0, Android 15) |
| Kernel base | Android Common Kernel 7.3 LTS branch (Linux 7.3.3) |
| Root | none by default; KernelSU-Next with `--root kernelsu-next` |
| SELinux | enforcing, whatever the selection |

## Status

This branch has not been run on the phone yet: every hardware row below is
untested. The notes name the drivers a build carries, not a result.

| Subsystem | Status | Notes |
|---|---|---|
| GKI, boot and SELinux | Untested | GKI image with SELinux enforcing |
| Root | Untested | KernelSU-Next driver from the root groups |
| Modem and mobile data | Untested | modem remoteproc and the IPA data path |
| Clocks, pinctrl, interconnect | Untested | gcc/dispcc/gpucc/debugcc, pinctrl-khaje/bengal, bengal NoC |
| Storage | Untested | `ufs-qcom` with the `phy-qcom-ufs-qmp-v4-khaje` PHY, and `sdhci-msm` with `cqhci` for microSD |
| Encryption | Untested | file-based encryption with the stock keymaster 4.1 and gatekeeper HALs and metadata-encrypted wrapped keys |
| Display and GPU | Untested | `msm_drm` and `msm_kgsl` |
| Touch and peripherals | Untested | `focaltech_fts_i2c`, `goodix_ts`, `goodix_fp` or `fpc1020`, `rtc-pm8xxx`, the PMIC vibrator |
| Thermal | Untested | the vendor tsens block built as modules and `/sys/class/thermal/thermal_message` |
| Infrared | Untested | the consumer IR LED on the Geni SPI bus, driven through `spidev` and the vendor SPI controller |
| Power and charging | Untested | PMIC shutdown type, charger and fuel gauge |
| USB, fastbootd and recovery | Untested | USB, fastbootd and the recovery ramdisk |
| Audio and SmartPA | Untested | the `aw87xxx` SmartPA and the bolero/lpass-cdc codecs |
| Camera and video | Untested | `camera.ko`, `msm_video`, `msm-mmrm` and the graphics modules |
| WLAN, BT and FM | Untested | `qca_cld3_wlan`, `wlan_firmware_service`, the bt-kernel stack and FM radio |
| FastRPC | Untested | the 5.15 `adsprpc` and the CDSP compute context |
| Base updates | Untested | tracks the ACK 7.3 LTS branch; currently Linux 7.3.3 |

Every build produces 198 first-stage modules and a `vendor_dlkm` image of 352
modules from the fourteen vendor trees under `workspace/techpacks`.

The consumer IR transmitter is the one board device that needs no feature
group but does need a patch. The device tree puts it on the Geni SPI bus as
`lc,ir-spi`:

    /soc/qcom,qupv3_0_geni_se@4ac0000/spi@4a80000/device@1
        compatible = "lc,ir-spi";
        status = "ok";

`spidev` binds only the devices listed in its own tables, so the kernel series
adds the `lc,ir-spi` entry and the fragment enables `CONFIG_SPI_SPIDEV`; the
node then appears as `/dev/spidev0.1` and the daemon drives the LED register by
register. The controller behind it is the vendor `spi-msm-geni` module rather
than the in-tree one, which matches only `qcom,geni-spi` while this board says
`qcom,spi-geni`, and which keeps the six second transfer timeout the IR LED
needs.

## Root and features

One tree, one board port, and a selection on top:

| board support     | always                                                      |
| ----------------- | ----------------------------------------------------------- |
| `--root`          | `kernelsu-next` or `none` (default `none`)                  |
| `--features`      | comma-separated groups, `all` or `none` (default `none`)    |
| release string    | `7.3.3-android18-0-<count>-g<csha>`, whatever the selection |
| `/proc/config.gz` | stock GKI config, whatever the selection                    |

The two choices are independent. `--root kernelsu-next --features susfs,bbg`
is KernelSU with hiding and the baseband guard; `--root none --features
ntsync,bbg` is a plain kernel with those two drivers. SUSFS hides a root
implementation, so `--features susfs` with `--root none` is refused rather than
built into something that does nothing.

`--root kernelsu-next` alone is plain KernelSU-Next, taken from the project's
own `dev` branch. The SUSFS fork is only used when `susfs` is selected, because
SUSFS patches itself into the driver: without it there is nothing to hide, and
the fork's extra code would be an unused attack surface. Both trees report the
same version and accept the same manager APK.

```sh
./build.sh --root kernelsu-next --features susfs,droidspaces,bbg,ntsync
./build.sh --root none --features ntsync,bbg
```

Every selection presents the stock GKI identity: `CONFIG_LOCALVERSION` is
derived from the tree's constants file (`build.config.constants`, or
`bazel/constants.scl` where 7.3 keeps it), the localversion suffix is off, and
`/proc/config.gz` is the configuration Google publishes, so the kernel never
advertises its local overlay to the platform.

`--localversion STR` replaces that suffix, and the workflow exposes it as the
`localversion` input. Android 13-15's `libvintf.so` stops at a GKI release
string it does not know, so a stock ROM may need `--localversion -tapas-v1.0`
to boot; the default stays the AOSP identity.

`--release-id NAME` and `--release-parts LIST` are the finer-grained way to
name a kernel and say what follows the name. The parts are `kmi`, `scm` and
`sha`, always emitted in that order; a plain name adds a part, a `no`-prefixed
name leaves it out, and the default is all three:

    --release-id perf --release-parts nokmi,noscm,nosha   7.3.3-perf
    --release-id perf --release-parts noscm,nosha         7.3.3-perf-0
    --release-id perf --release-parts nokmi,nosha         7.3.3-perf-00035
    --release-id perf --release-parts nokmi,noscm         7.3.3-perf-g<csha>
    --release-id perf --release-parts nokmi               7.3.3-perf-00035-g<csha>
    --release-id perf --release-parts nosha               7.3.3-perf-0-00035
    --release-id perf                                     7.3.3-perf-0-00035-g<csha>

A string without the `-androidNN-K` shape is no longer a GKI identity, which
is what a stock Android 13-15 `libvintf.so` needs. Module loading is
unaffected: a module still loads on any release string of the same
`major.minor` series.

The zip is named after the release alone, `AnyKernel3-<release>.zip`, so one
selection cannot be told from another by its file name. The installer carries
the answer instead: its banner names the root implementation and lists the
groups the build was made with, and the same text is in `banner` inside the
zip.

The groups are listed in `patches/features/series`, each tagged `always`, `root`
or `feature`; a group directory holds its patches, an optional config fragment
and a README with its upstream, commit, licence and what the patches change.

| feature | what it adds | licence |
|---|---|---|
| stock-config | the stock `/proc/config.gz`, in every build | GPL-2.0 |
| kernelsu | KernelSU-Next kernel driver (plain upstream) | GPL-2.0 (kernel subtree) |
| kernelsu-susfs | the same driver with the SUSFS glue, used when susfs is selected | GPL-2.0 (kernel subtree) |
| susfs | SUSFS path, mount and uname hiding | GPL-3.0 |
| bbg | Baseband Guard: baseband and modem partitions read-only | GPL-2.0 |
| networking | ipset and the SMB client | GPL-2.0 |
| droidspaces | SysV IPC in the task_struct padding, containers | GPL-3.0 |
| usb-arsenal | DVD support in the USB mass storage gadget | GPL-3.0 |
| ntsync | the in-tree NT synchronisation driver | GPL-2.0 |
| unicode-fix | do not advance the cursor on an empty decomposition | GPL-2.0 |
| performance | six low-risk scheduler, memory and power tunings | GPL-2.0 |
| misc | overlayfs, tmpfs ACLs, nftables, kallsyms for all symbols | GPL-2.0 |
| nomount | path redirection without a mount | GPL-2.0 (driver) |

## Layout

```
patches/kernel        the kernel series; applied with `git am`
patches/vendor/soc    local state of the OnePlus SM8850 driver subset
patches/vendor/techpacks  one patch per Qualcomm khaje vendor module tree
patches/features      per-feature patch groups, `series` selects the order
patches/xiaomi        board extras (fingerprint, vibrator, NFC, ...) and adsprpc
build.sh              fetch, patch, configure, build, gate and package
configs               source pins and the gki_defconfig overlay for this board
assets                module load lists, symbol filters, tp-autoconf.h
scripts/fetch-sources.sh   clone the pins, apply the patches into workspace/
scripts/fetch-toolchain.sh the prebuilt clang, kernel-build-tools and make
scripts/check-patches.sh   dry-run a selection against any ACK ref
scripts/fetch-manager.sh   the manager APK that matches the built kernel
scripts/check-host.sh      report what this machine is missing
scripts/lib                selection manifest and the shared source cache
scripts/python             stage1 / vendor_dlkm assemblers, module checker
scripts/nix                the NixOS shell the build re-enters
packaging             AnyKernel3 template
docs                  design notes, porting background and the update procedure
workspace             created by fetch-sources.sh; not tracked
```

## Building

The compiler is not something you install: `build.sh` fetches Google's clang
`r596125` (22.0.2), the LLVM binutils, kernel-build-tools (`pahole`,
`mkfs.erofs`, `fsck.erofs`) and GNU Make 4.3 into `prebuilts/` on the first
run, the same prebuilt CI uses (`scripts/fetch-toolchain.sh`). That is not a
convenience: this tree enables `CONFIG_CFI` and an LTO mode, so the
compiler fixes the kCFI type hashes that the kernel and every vendor module
must agree on, and a kernel built by one clang refuses to load modules built by
another. The host needs `python3`, `rsync`, `zip`, `bc`, `flex`, `bison`,
`cpio`, `curl`, `git`, a host `gcc`, and the libdw/libelf/zlib/OpenSSL headers
the kernel's own host tools link against.

```sh
./build.sh --root none --features none              # FullLTO, out/ and out-release/
./build.sh --root kernelsu-next --features susfs,bbg
./build.sh --root kernelsu-next --features all --jobs 8   # limit parallelism

./build.sh --root kernelsu-next --features bbg --fetch-only  # just the sources
./build.sh --root kernelsu-next --features bbg --no-fetch    # never touch the network
```

Make 4.3 comes from `prebuilts/make43`: the vendor Kbuild files do not parse
under 4.4. The headers for libdw/libelf/zlib/OpenSSL are the one thing the host
still has to provide, because the kernel builds a few of its own host tools with
the host compiler before anything else.

A rooted kernel needs the manager app that matches it. Upstream publishes that
APK as an artifact of the exact commit the kernel vendors, which is not the
same as the release page - the release lags the branch and reports an older
version code than the kernel. `scripts/fetch-manager.sh` finds the run for the
pinned commit, downloads the artifact and refuses it unless the signing
certificate and the version code are the ones the built kernel accepts:

```sh
scripts/fetch-manager.sh --root kernelsu-next --features susfs,bbg
# -> out-release/managers/KernelSU-Next-v3.4.2-33760.apk
```

It needs a GitHub token (`GITHUB_TOKEN`, `GH_TOKEN` or `gh auth token`), since
artifact downloads are authenticated. CI runs it too, but only when a
`MANAGER_TOKEN` secret is set: the workflow's built-in token cannot read
another repository's artifacts.

On NixOS none of that has to be provided by hand: `build.sh` sees the system
in `/etc/os-release` and re-enters itself inside `scripts/nix/shell.nix`, a
`buildFHSEnv` sandbox. It is there because the prebuilt clang is linked against
the classic FHS layout, which NixOS does not have; the same shell supplies the
host tools and headers. The compiler still comes from `prebuilts/`, so a NixOS
and a CI build run the identical clang.

`docs/BUILDING-LOCALLY.md` covers the exact requirements, the toolchain
directories (`MAKE43_BIN`, `CLANG_BIN`, `KBUILD_TOOLS_BIN`) and the LTO choice;
`scripts/check-host.sh` tells you which of them this machine is missing. Builds
use FullLTO by default; `--lto` selects another mode.

`fetch-sources.sh` clones the pinned ACK ref and the vendor repositories into
`workspace/`, applies `patches/kernel` with `git am`, the feature series with
`git apply`, and the vendor patches with `git apply`, then copies the board
extras. It writes the selection and a hash of everything it baked into the
workspace -- the four source pins, the chosen root and features, and the
device, vendor and feature patch trees -- to `workspace/.selection`, and only
after every step succeeded.
`build.sh` refuses a workspace whose hash no longer matches, and a run that
dies half way leaves no marker at all, so neither a stale nor a partial tree
can be built by accident.

The upstream clones live outside the workspace, in `sources/repos/`, and every
workspace shares them: a second workspace, or a rerun after `rm -rf workspace`,
reuses the cached checkouts instead of downloading the trees again. The cache
only ever holds upstream content -- patches are applied to the exported copy --
so it is safe to keep, and `--source-cache DIR` puts it somewhere else.
`--list-cache` prints what is cached. `--ack-ref` builds a different release
for one run; the release string is taken from the tree that was fetched.

`build.sh` configures `arch/arm64/configs/gki_defconfig`, merges
`configs/tapas.fragment` and each feature fragment on top, installs the
stock configuration for `/proc/config.gz`, builds the kernel image and modules,
builds `workspace/soc`, `workspace/xiaomi` and the fourteen vendor
trees under `workspace/techpacks/vendor/qcom/opensource` against it, runs the module gates (no
`incompatible-function-pointer-types` errors, no CFI trap instructions, exact
vermagic), then assembles the first-stage module tarball, the `vendor_dlkm`
EROFS image and `out-release/AnyKernel3-<release>.zip`.

`CLANG_BIN`, `KBUILD_TOOLS_BIN` and `MAKE43_BIN` override where the build looks
for the prebuilt toolchain; the default is `prebuilts/`, which
`scripts/fetch-toolchain.sh` fills.

A FullLTO run takes longer than a CI runner allows in one job, so `build.sh`
can stop after the kernel and the in-tree modules with `--stage gki`, leaving a
pruned handoff in `out/` (the image, `vmlinux`, `Module.symvers` and the
config; every object file is removed), and pick it up again with `--stage
modules` to build the vendor trees and package the zip. The default `--stage
all` does both in one process. `.github/workflows/build.yml` uses the split:
`build-gki` uploads the packed handoff as an artifact and `build-modules`
downloads it, so neither job exceeds the runner's limit.

Every build uses the Android Clang that CI uses, and the resulting AnyKernel3
zip installs the image, the first-stage modules and the `vendor_dlkm` image in
one pass. The status table above lists the hardware the tree targets; none of
it has been tested on the phone on this branch yet.

## Licensing

The kernel and the vendor trees are GPL-2.0 (see `LICENSE`). The sources
themselves are fetched at build time from their upstreams; the patches are
derivative works under the licence of the tree they modify.

Some groups carry material that is not GPL-2.0: the SUSFS
port, the DroidSpaces kernel patch and the USB-Arsenal patch are GPL-3.0, and
the userspace side of NoMount is GPL-3.0 (only its GPL-2.0 driver is here).
`LICENSE` does not relicense those;
`NOTICE` lists each component with its real licence and copyright holders.
Every feature is a separate patch group, so a build without it leaves no trace
of it in the kernel.

The AnyKernel3 template in `packaging/` bundles third-party binaries under
their own licences; see `NOTICE`.
