# bbg

Baseband Guard refuses writes to the partitions that hold the baseband
firmware and the modem's persistent state, so a malicious script cannot
leave the device unflashable from userspace.

- Upstream: https://github.com/vc-teahouse/Baseband-guard
- Upstream commit: `48d9fdea643bcb41d204541400e9d8656b97a54f` (2026-11-23)
- Licence: GPL-2.0 (see `LICENSE` in the vendored directory)
- The vendored module matches upstream at that commit verbatim; only the
  repository's `.github` CI files are omitted.

## Files touched

- `security/baseband-guard/**` — the module, vendored verbatim.
- `security/Kconfig` — `source "security/baseband-guard/Kconfig"`.
- `security/Makefile` — `obj-$(CONFIG_BBG) += baseband-guard/`.
- `include/linux/lsm_count.h` — one `BBG_ENABLED` slot in `MAX_LSM_COUNT`,
  which is what sizes the LSM hook array.

## Porting notes for 6.18

Upstream calls `blkdev_get_no_open()` without declaring it. The prototype
lived in `include/linux/blkdev.h` until 6.18 moved it into the private
`block/blk.h`, and 6.15 added the `bool autoload` argument. Upstream's
`kernel_compat.h` already declares both arities and routes the unguarded
call through a wrapper; no further change is needed for 6.18.67.

`CONFIG_BBG_BLOCK_BOOT` and `CONFIG_BBG_BLOCK_RECOVERY` stay at their
default of `n`: enabling them would break flashing from userspace.
