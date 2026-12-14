# bbg

Baseband Guard refuses writes to the partitions that hold the baseband
firmware and the modem's persistent state, so a malicious script cannot
leave the device unflashable from userspace.

- Upstream: https://github.com/vc-teahouse/Baseband-guard
- Licence: GPL-2.0 (see `LICENSE` in the vendored directory)
- Source of this copy: the tree that was hardware-verified on tapas in the
  previous repository, `common/security/baseband-guard/`, which carried the
  6.18 compatibility work.

## Files touched

- `security/baseband-guard/**` — the module, vendored verbatim.
- `security/Kconfig` — `source "security/baseband-guard/Kconfig"`.
- `security/Makefile` — `obj-$(CONFIG_BBG) += baseband-guard/`.
- `include/linux/lsm_count.h` — one `BBG_ENABLED` slot in `MAX_LSM_COUNT`,
  which is what sizes the LSM hook array.

## Porting notes for 6.18

Upstream calls `blkdev_get_no_open()` without declaring it. The prototype
lived in `include/linux/blkdev.h` until 6.18 moved it into the private
`block/blk.h`, and 6.15 added the `bool autoload` argument. The vendored
`kernel_compat.h` already declares both arities and routes the unguarded
call through a wrapper; no further change was needed for 6.18.39.

`CONFIG_BBG_BLOCK_BOOT` and `CONFIG_BBG_BLOCK_RECOVERY` stay at their
default of `n`: enabling them would break flashing from userspace.
