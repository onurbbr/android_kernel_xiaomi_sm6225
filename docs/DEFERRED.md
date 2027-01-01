# Deferred and excluded work

Status register for decisions, structures and features that are not part of
the minimal Linux 7.3 `dev` branch.  Each entry names where it came
from (the `android_kernel_xiaomi_sm6225_7.3` `7.3.11-legacy` tree or its
former 6.18 `main` branch), why it is out, and what would bring it back.

Status values:

- **deferred** — wanted later, not in the first boot gate; a new feature
  group or kernel patch set is needed.
- **excluded** — intentionally dropped for this branch (per the minimal-boot
  plan); only an explicit request revives it.
- **pending** — blocked on upstream or an owner action.
- **fixed** — a former gap that is now in the branch (kept here for history).

## Deferred kernel changes from the 7.3 tree

| Area | Source in `7.3.11-legacy` | Status | Why / how to add |
|---|---|---|---|
| BakaSU root implementation | `BakaSU/` tree, `ci/scripts/build_all_ci.sh` variants | excluded | The branch uses KernelSU-Next only; add a separate root group if ever needed. |
| Main kernel patches 0006-0009/0011/0013-0016/0020/0030-0031/0033-0039 | 6.18 `main` | fixed | Imported as `patches/kernel/0030-0037` (the OOM reaper, LZ4 1.10.1, loop, binder, sync_file, iommu, dm-bufio and PSCI idle changes applied cleanly). |
| Main kernel patches 0006 avg_idle, 0007 zram rmap (its vm.reap_killed_mb sysctl is included in 0030), 0010 zram tiered, 0012 erofs worker, 0018 initramfs order, 0030 sched/memory tunings, 0032 bluetooth link-key helper, 0033 net gso, 0034 serial double map | 6.18 `main` | deferred | These conflict with Linux 7.3.6 scheduler/mm/TCP/erofs/serial internals and need individual ports; see `patches/kernel/` and main for the originals. |
| ColorOS compatibility | `ec1136e4c`, `3eb5a196a`, `common/drivers/misc/oplus_cos_compat.c` | excluded | Not needed for AOSP/crDroid boot; would be its own feature group. |
| Legacy Android 11 `/dev/ion` bridge | `b66f87f26` | excluded | Targets Android 11 vendors; current device runs Android 15. |
| Baseband Guard (BBG) | `0006` rebase patch, `security/baseband-guard` | fixed | Imported main's `bbg` feature group and patch. |
| NoMount | `0d0a52ed7`, `fs/nomount/*`, `0006` | fixed | Imported main's `nomount` feature group. |
| Droidspaces | 6.18 `main` feature group | fixed | Imported main's `droidspaces` feature group. |
| USB Arsenal | 6.18 `main` feature group | fixed | Imported main's `usb-arsenal` feature group. |
| Networking extras | 6.18 `main` feature group (`ip_set` etc.) | fixed | Imported main's `networking` feature group. |
| NTSync | 6.18 `main` feature group | fixed | Imported main's `ntsync` feature group. |
| Unicode fix | 6.18 `main` feature group | fixed | Imported main's `unicode-fix` feature group (patch rebased on 7.3.6). |
| Performance / misc groups | 6.18 `main` feature groups | fixed | Imported both from main; performance patch 0007 rebased on 7.3.6. |
| Boeffla wakelock blocker | `09f3a26dd` | deferred | Power tuning, not boot. |
| kprofiles | `4915f4585` | deferred | Userspace-driven modes; to be added later as its own patch: the common driver/header/Kconfig plus the soc hooks in `panel_event_notifier.c`. The previous guarded-hook patch was removed and the hooks are not in the imported soc trees. |
| `HZ_500` option | `12bda705f` | deferred | Scheduler tick tuning; default HZ is fine for bring-up. |
| MGLRU / EEVDF / slub series | commits `3d7225b3f`..`dfb85e387` | deferred | Memory/scheduler performance series, not boot-critical. |
| schedutilmium | `0004` rebase patch, `sched/cpufreq_sugov_ext*` | deferred | Needs 7.3 scheduler port; default schedutil is used. |
| BBRv3 | 6.18 `main` kernel patch 0039 | deferred | The main patch is written against 6.18 TCP rate/congestion-control internals (tcp_rate.c is in tcp_input/tcp_output on 7.3.6 and the congestion ops differ), so it was not applied; the merged fragment keeps the gki_defconfig BBRv1 default. CAKE stays off. |
| ZRAM tiered compression | `e8d133eb7` zram hunks, 6.18 patch 0010 | deferred | Only the `max_comp_streams` shim is included. |
| dcache / f2fs GC tunings | `e8d133eb7` `fs/dcache.c`, `fs/f2fs/gc.h` | deferred | Performance only. |
| netbpfload release string | `70723ffe0` | fixed | The first boot log showed `NetBpfLoad: Unsupported kernel version (7030006)` and init rebooted with `netd1shot-fail`; `patches/kernel/0029` now reports `6.18.67-perf` to `netbpfload`/`bpfloader` from `override_release()`. |
| `firmware_class.path` multi-path override | `0a3b3f5b2` | deferred | Post-boot firmware lookup convenience; add as a kernel patch if logs show missing firmware. |
| nl80211 wificond `nla_nest_start_noflag` restore | `6d7734451` | deferred | Wi-Fi post-boot compatibility; add when Wi-Fi testing needs it. |
| ACK 7.3.6 shared GPIO proxy on arm64 GKI | `init/Kconfig.gki` `HAVE_SHARED_GPIOS` select | fixed | Disabled by `patches/kernel/0028`: the shared-GPIO scanner claimed the panel reset GPIO referenced by both panel nodes as `"shared"`, so the vendor display/touch legacy `gpio_request()` calls failed with `-EBUSY`. The proven 7.3 build did not enable it. |
| `ac8e8fd20` bootconfig trailing-NUL tolerance | upstream commit | fixed (not needed) | Linux 7.3.6 `xbc_parse_tree` already stops at the first NUL and has no "Unexpected data after null character" check. |
| `a4032f4e9` unrelated allwinner DTS removal / k618 comment renames | 7.3 tree | excluded | Housekeeping only; nothing in this branch references those names. |

## Deferred or missing build features

| Item | Status | Detail / next step |
|---|---|---|
| `stock-config` group and `assets/stock-gki-7.3.config` | fixed | Now an `always` group in `patches/features/series`; the asset is the ACK `arch/arm64/configs/gki_defconfig` at the pinned commit (`eeb97cbf...`) expanded through Kconfig with the AOSP clang r596125 prebuilt into a full generated `.config` (8796 lines, `# Linux/arm64 7.3.6 Kernel Configuration`, `CONFIG_CLANG_VERSION=220002`), recreated by `scripts/refresh-stock-config.sh`. `kernel/Makefile` embeds it as `/proc/config.gz`; `build.sh` verifies the embedded config matches the asset. |
| Stale `STOCK_COMMIT` pin | fixed | Reset to `eeb97cbfb69f326d2a90a3de6db6b4c7a95b3bf7` (the ACK commit the `gki_defconfig` comes from). |
| Touch-gesture / recovery touch changes | deferred | Recovery-specific module load list is carried in `assets/stage1_modules.load.recovery`; touch gesture work notes live in the top-level `docs/TOUCH-GESTURE-STOCK-MODULES.md`. |
| Dataipa global include parity | deferred | The 7.3 CI build passes `dataipa-headers/include`/`uapi` and `$SOC/include` globally and builds dataipa from a different root. The 7.3.6 kernel config has `IPA_OFFLOAD=n`, so this is latent; align if dataipa builds fail. |
| Optional techpack pruning | deferred | All 14 techpack trees are kept; pruning unused drivers is a later size/build-time task. |
| Adaptive testing variants (`cos-all`, `aosp-all`, `bakasu`, etc.) | excluded | The workflow has a single selection (`root`, `features`, `ack_ref`, `localversion`); variants belonged to the 7.3 BakaSU/ColorOS matrix. |
| Release naming customization | excluded | `RELEASE_ID`/`RELEASE_PARTS` defaults stay stock-derived; `LOCALVERSION` input still allows a one-off suffix. |
| OrangeFox recovery rebuild | pending | The OrangeFox device tree is not present in this workspace; a new kernel zip needs its `scripts/import-kernel.sh` step before flashing recovery. |

## Packaging and documentation loose ends

| Item | Status | Detail |
|---|---|---|
| `packaging/anykernel3/tools/restore-update-binary` banner | deferred | The binary still prints CronoxRemix auto-backup header/banner strings; functionality is generic Tapas backup, only branding text remains. |
| `docs/BUILDING-LOCALLY.md` manager fetch example | fixed | The invalid `--features` flag was removed; `build.sh` now runs `fetch-manager.sh` automatically after packaging when no manager APK exists in `out-release/` and skips on network/token failure. |
| `scripts/lib/manifest.sh` deferred group names | deferred | `feature_display_name` still lists `bbg`, `networking`, `droidspaces`, `usb-arsenal`, `ntsync`, `unicode-fix`, `performance`, `misc`, `nomount`; harmless until a group is added. |
| `QCOM_Q6V5_PAS` / `QCOM_SOCINFO` / `QCOM_STATS` disable lines | deferred | Dropped from `configs/tapas.fragment` thinking the symbols did not exist at 7.3.6; they do exist but their dependencies are unmet. Restore the explicit disables if config warnings appear. |
| Device boot verification | pending | Build `7.3.6-perf-g91f2515e6e4a` booted Android after the shared-GPIO and netbpfload fixes (per owner report), and build `7.3.6-perf-g142c0f20737b` also boots Android (owner report). The KernelSU manager crowning fix (`CONFIG_KSU_THRONE_TRACKER_ALWAYS_THREADED=n`) needs a rebuild/flash and manager/susfs evidence. Record `uname -a`, `/proc/version`, manager version/status and `dmesg` in `docs/CURRENT-STATE.md`. Only observed evidence belongs there. |
| Remote push of `dev` | fixed | The branch history was rewritten and pushed to `origin/dev`. |
