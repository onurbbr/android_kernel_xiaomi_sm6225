# Current state and verification

Snapshot after the dev branch reorganisation (2027-01-01).
Treat git and device output as authoritative if this file is older.

## Branch

- Repository: `android_kernel_xiaomi_sm6225`, branch `dev`
- History: curated orphan history with the same layout as `main`, no shared
  ancestor with `main` (`git merge-base main dev` exits 1)
- Base: ACK `android18-7.3-lts` pinned at
  `eeb97cbfb69f326d2a90a3de6db6b4c7a95b3bf7` (Linux 7.3.6)
- Default selection: `--root kernelsu-next --features none`
- MVP target selection: `--root kernelsu-next --features susfs`

## What is in the branch

- `patches/kernel/`: 37 SM6225/Khaje patches on Linux 7.3.6. The first 29
  are the boot series (interconnect, clk, remoteproc, mailbox, fastrpc,
  io-channel, thermal, dwc3, wakelock, QRTR, SELinux compatibility, GENI
  serial, ASoC dummy, zram shim, power reset, UFS suspend uevent, spidev IR,
  fscrypt legacy keys, module CRC tolerance, lz4_lg initramfs, arm64 SMCCC
  clobber, modpost KBUILD_MOD_INTREE, shared GPIO proxy disabled, netbpfload
  LTS release); 0030-0037 add main's OOM-reaper signal handling, LZ4 1.10.1,
  loop nice, binder debug off, sync_file names, vendor iommu fault handler,
  dm-bufio budget and PSCI idle guard.
- `patches/vendor/`: soc split into main's 12 patches (the 7.3 import renamed
  k73->tapas, plus PMIC/restart/CX/tsens/thermal/USB GSI/SPI/smp2p/glink/SPS/QCE
  topics), plus 14 techpack patches (renamed
  k73->tapas, including touch-drivers with gt9896 and the FT3519T fix), and
  `patches/xiaomi/{tapas-extra,adsprpc,dataipa-headers}` (adsprpc renamed and
  k73 helpers renamed to tapas)
- `patches/features/`: the full main series: `stock-config` (always),
  `kernelsu` (KernelSU-Next v3.5.0, `11c5ff88`), `kernelsu-susfs` (pershoot
  dev-susfs `ceae9f88`, based on v3.5.0), `susfs` (SUSFS v2.4.0), `bbg`,
  `networking`, `droidspaces`, `usb-arsenal`, `ntsync`, `unicode-fix`,
  `performance`, `misc`, `nomount`
- `configs/tapas.fragment`: merged main's board fragment with the 7.3-only
  options (BTF/CFI, ashmem, UIO, MTD, IR, LED, KRYO, ZRAM, explicit disables);
  the out-of-tree soc drivers (SMEM/SCM/SMP2P/remoteproc/UFS/SDHCI) stay unset
  as on 7.3.
- kprofiles is not carried in the soc drivers or kernel yet; the hooks were
  removed rather than guarded and will be added by a later kprofiles patch
- `assets/`: module lists/softdeps/blocklists, `stock-gki-7.3.config`
  (ACK `arch/arm64/configs/gki_defconfig` expanded through Kconfig at the
  pinned commit with AOSP clang r596125, 8796 lines, generated header),
  `tp-autoconf.h`, `vendor_dlkm_etc`, file contexts refreshed from the 7.3
  tree
- `packaging/anykernel3`: universal AK3 installer ported from the booted 7.3
  template (pre-flash backup, lz4_lg ramdisk conversion, vendor_dlkm image and
  vbmeta handling)
- `.github/workflows/build.yml`: two-stage GKI/modules workflow, defaults
  root `kernelsu-next` and features `none`

## Verification status

Static gates passed on this branch:

- `scripts/check-patches.sh --root none --features none --ref android18-7.3-lts`
  applies the kernel series cleanly on Linux 7.3.6
- `--root kernelsu-next --features none` and
  `--root kernelsu-next --features susfs` apply cleanly
- `--root none --features susfs` is refused by manifest validation
- `./build.sh --config-only` passed for `none/none`, `kernelsu-next/none` and
  `kernelsu-next/susfs` with `kernel.release` of the form
  `7.3.6-android18-0-000NN-g<sha>`; the susfs selection has `CONFIG_KSU=y` and
  `CONFIG_KSU_SUSFS=y`, root-none has no `CONFIG_KSU`
- All commits are signed (`%G?=G`) and clean their whitespace check where
  applicable (patch-body context lines are the known accepted class)

First device boot attempt (owner build `7.3.6-perf-g91f2515e6e4a`,
`kernelsu-next/susfs`, FullLTO) reached Android userspace but stayed at the
boot logo.  Pstore dmesg pulled from recovery showed:

- `gpio_shared_proxy` probing with `gpiod_get_direction` WARN splats, then
  `dsi_panel_gpio_request` failing with `-16` (`-EBUSY`) for `reset_gpio`
  and `fts_ts` probe failing with `-16`; both panel DT nodes reference GPIO
  82 as `qcom,platform-reset-gpio`.  ACK 7.3.6's `GKI_HIDDEN_GPIO_CONFIGS`
  selects `HAVE_SHARED_GPIOS`, so the shared-GPIO scanner claimed that line
  as `"shared"` and blocked the vendor drivers' legacy `gpio_request()`.
  `patches/kernel/0028` drops that select (the proven 7.3 build did not
  enable the framework).
- `NetBpfLoad: Unsupported kernel version (7030006)`, after which init
  rebooted with restart reason `netd1shot-fail`; `patches/kernel/0029`
  reports `6.18.67-perf` to `netbpfload`/`bpfloader` from
  `override_release()`.

The owner then confirmed that build `7.3.6-perf-g91f2515e6e4a` (with the
shared-GPIO and netbpfload fixes, before the main-parity import) **booted
Android** with `--root kernelsu-next --features susfs`.

After the main-parity import the static gates were rerun:
`check-patches.sh --root kernelsu-next --features all` applies all 37 kernel
patches and all feature-group patches cleanly; `./build.sh --config-only
--root kernelsu-next --features all` exited 0 with
`CONFIG_KSU=y`, `CONFIG_KSU_SUSFS=y`, `CONFIG_BBG=y`, `CONFIG_SYSVIPC=y`,
`CONFIG_NTSYNC=y`, `CONFIG_NOMOUNT=y`, `CONFIG_IP_SET=m` and
`CONFIG_MEMCG_V1=y` in place.

**Device boot after the main-parity import is not verified yet.** Rebuild and
flash the current branch:

```sh
./build.sh --root kernelsu-next --features susfs,bbg,networking,droidspaces,usb-arsenal,ntsync,unicode-fix,performance,misc,nomount --lto none --jobs 4
```

Only after that boot is confirmed should the status change and new hardware
claims be added here.

## Known open / pending items

1. Rebuild, flash and verify the main-parity branch (merged fragment, all
   feature groups and kernel patches 0030-0037)
   on the device; capture pstore if it fails. The KernelSU manager crowning
   fix (disable `CONFIG_KSU_THRONE_TRACKER_ALWAYS_THREADED` in the
   `kernelsu-susfs` fragment) is included in the next build: the pershoot
   fork defaulted it to y, which runs the throne tracker in a kthread
   whose mount namespace has no `/data` (`open /data/system/packages.list
   failed: -2`), so the manager APK is never crowned and shows Not installed.
2. kprofiles will be added later as its own patch (common driver plus the soc
   hooks in `panel_event_notifier.c`); no guarded hooks remain in the
   imported trees.
3. Deferred items and excluded structures are recorded with their status in
   `docs/DEFERRED.md`; BBRv3 and the remaining main-only kernel patches that
   do not apply to the 7.3.6 TCP/mm/scheduler APIs remain deferred.
