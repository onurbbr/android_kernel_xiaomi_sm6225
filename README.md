# Linux 6.18 for the Xiaomi Redmi Note 12 (SM6225 / khaje)

A kernel tree for the Qualcomm SM6225 platform as it ships on the Redmi Note
12 (`tapas`) and its NFC variant (`topaz`). It is built from the Android
Common Kernel 6.18 LTS branch (Linux 6.18.67), with the Qualcomm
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
| Kernel base | Android Common Kernel 6.18 LTS branch (Linux 6.18.67) |
| Root | none by default; KernelSU-Next with `--root kernelsu-next` |
| SELinux | enforcing, whatever the selection |

## Status

Every row below has been exercised on the phone with a build from this tree:
the kernel boots to the Android userspace, SELinux is enforcing, and each
subsystem was used rather than merely linked in.

| Subsystem | Status | Notes |
|---|---|---|
| GKI, boot and SELinux | Working | boots to Android with SELinux enforcing |
| Root | Working | KernelSU-Next reports working |
| Modem and mobile data | Working | calls, SMS and mobile data work |
| Clocks, pinctrl, interconnect | Working | gcc/dispcc/gpucc/debugcc, pinctrl-khaje/bengal, bengal NoC |
| Storage | Working | `ufs-qcom` with the `phy-qcom-ufs-qmp-v4-khaje` PHY, and `sdhci-msm` with `cqhci` for microSD |
| Encryption | Working | file-based encryption: encrypted `/data` decrypts, with the stock keymaster 4.1 and gatekeeper HALs and metadata-encrypted wrapped keys; `qseecom_dlkm`, `smcinvoke_dlkm`, `tz_log_dlkm`, `qce50_dlkm`, `qcedev-mod_dlkm`, `qcrypto-msm_dlkm` and the SPS BAM driver (`sps_drv`) are built and loaded |
| DRM / Widevine | Working | Widevine L1 (DRM Info reports L1) through the smcinvoke/qseecom stack, `/dev/qce` with `CONFIG_QCE_OPTIMIZED_BAM` off for the SM6225 Crypto 5 BAM |
| Display and GPU | Working | `msm_drm` and `msm_kgsl`; the panel comes up, AOD and double-tap-to-wake work |
| Touch and peripherals | Working | `ft3519t_i2c`, `goodix_ts` (GT9896), `goodix_fp` or `fpc1020`, `rtc-pm8xxx`, the PMIC vibrator |
| NFC | Working | `stm_nfc_i2c` (ST21NFC) with the topaz DT `st,irq-gpio`, `st,reset-gpio` and `st,clkreq-gpio` properties |
| Thermal | Working | the vendor tsens block built as modules: 25 zones, CPU, GPU and `mapss` temperatures, and `/sys/class/thermal/thermal_message` for the ROM |
| Infrared | Working | the consumer IR LED on the Geni SPI bus, driven through `spidev` and the vendor SPI controller |
| Power and charging | Working | PMIC shutdown type, charger and fuel gauge; power off stays off |
| USB, fastbootd and recovery | Working | USB and fastbootd enumerate the device; recovery boots |
| USB tethering | Working | RNDIS through `usb_f_gsi` over the IPA data path (`ipa_clientsm`, `ipam`), with the kCFI-matched xdci connect adapter in `dataipa` |
| Audio and SmartPA | Working | playback and capture through the `aw87xxx`, `sipa_dlkm` (SIA81xx) and `fs1815_dlkm` (FourSemi FS1815) SmartPA drivers and the bolero/lpass-cdc codecs; SIPA and FS1815 are powered from the wcd937x AUX DAPM path |
| Camera and video | Working | `camera.ko`, `msm_video`, `msm-mmrm` and the graphics modules |
| WLAN, BT and FM | Working | `qca_cld3_wlan`, `wlan_firmware_service`, the bt-kernel stack and FM radio |
| FastRPC | Working | the 5.15 `adsprpc` and the CDSP compute context |
| Base updates | Working | tracks the ACK 6.18 LTS branch; currently Linux 6.18.67 |

Every build produces the first-stage modules and a `vendor_dlkm` image from
the fourteen vendor trees under `workspace/techpacks`.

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
| release string    | `6.18.67-android17-6-<count>-g<csha>`, whatever the selection |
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
derived from `build.config.constants`, the localversion suffix is off, and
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

    --release-id perf --release-parts nokmi,noscm,nosha   6.18.67-perf
    --release-id perf --release-parts noscm,nosha         6.18.67-perf-6
    --release-id perf --release-parts nokmi,nosha         6.18.67-perf-00033
    --release-id perf --release-parts nokmi,noscm         6.18.67-perf-g<csha>
    --release-id perf --release-parts nokmi               6.18.67-perf-00033-g<csha>
    --release-id perf --release-parts nosha               6.18.67-perf-6-00033
    --release-id perf                                     6.18.67-perf-6-00033-g<csha>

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
./build.sh --clean                                           # reset trees and out/, keep out-release/
```

`--clean` drops the fetched `workspace/` and the build output in `out/`,
restores the cached clones under `sources/repos/` to their pinned commits so
hand edits in the trees disappear, and leaves `out-release/` and `prebuilts/`
alone. Add `--fetch-only` to clean and refill the workspace in one run.

Make 4.3 comes from `prebuilts/make43`: the vendor Kbuild files do not parse
under 4.4. The headers for libdw/libelf/zlib/OpenSSL are the one thing the host
still has to provide, because the kernel builds a few of its own host tools with
the host compiler before anything else.

A rooted kernel needs the manager app that matches it. Upstream publishes the
APK both as a release asset and as an artifact of the exact commit the kernel
vendors; the release page can lag the branch and report a different version
code. `scripts/fetch-manager.sh` first prefers a release asset whose version
code matches the pinned kernel, falls back to the CI run for the pinned
commit, and refuses whatever it downloads unless the signing certificate and
the version code are the ones the built kernel accepts:

```sh
scripts/fetch-manager.sh --root kernelsu-next --features susfs,bbg
# -> out-release/managers/KernelSU-Next-v3.5.0-33808.apk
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
one pass. The status table above records what has been used on the phone, not
what the tree is expected to do.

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
