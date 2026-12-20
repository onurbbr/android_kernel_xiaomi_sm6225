# performance

A set of small scheduler, memory and power tunings, ported one patch at a
time from WildKernels/kernel_patches `common/`, commit ea31ce95ddeaaab38862b07ba021cdb412e127e0
(GPL-2.0; the selected patches are unchanged since 70c394f16d82). Each
patch keeps its own subject so it can be dropped on its own.

## Kept

| Patch | Effect |
|---|---|
| prefetch-the-source-in-the-copy-routines | two `prfm` hints in `copy_template.S` |
| shorten-the-urgent-gc-thread-sleep | f2fs urgent GC 500 ms → 50 ms |
| freeze-processes-for-one-second-not-twenty | `freeze_timeout_msecs` 20 s → 1 s, store handler disabled |
| align-clear-page-to-a-16-byte-boundary | `.p2align 4` on `clear_page` |
| require-struct-file-to-be-8-byte-aligned | `aligned(4)` → `aligned(8)`; no layout change on arm64 |
| dcache-halve-the-default-vfs-cache-pressure | `sysctl_vfs_cache_pressure` 100 → 50 |

The freeze-timeout patch changes behaviour, not just a constant: suspend gives
up freezing after one second, and userspace can no longer raise it.

## Dropped, and why

- `add_timeout_wakelocks_globally` and `minimise_wakeup_time` — the device
  series already implements both behind runtime switches
  (`wakelock_untimed_ms`, `alarm_short_hold`), defaulting to the upstream
  behaviour. Applying these on top would make them unconditional and
  override the device policy.

- `optimized_mem_operations` — replaces `memset()`/`memcpy()` in
  `lib/string.c`, but arm64 defines `__HAVE_ARCH_MEMSET`, `__HAVE_ARCH_MEMCPY`
  and `__HAVE_ARCH_MEMMOVE`, so those bodies are compiled out. On this target
  it is dead code.
- `int_sqrt` — marks the function `inline` in the `.c` without a second
  definition, which is a link error when the symbol is exported.
- `optimise_memcmp` — swaps the whole arm64 `memcmp.S` for a 2021 copy of
  optimized-routines. 6.18 already carries a newer revision; applying this
  would be a downgrade.
- `reduce_cache_pressure` — kept, but ported: 6.18 replaced the exported
  `sysctl_vfs_cache_pressure` with a static numerator and denominator, so the
  patch changes the numerator.
- `f2fs_reduce_congestion` — upstream 6.18 already reduced the congestion
  wait to 1 jiffy (`DEFAULT_SCHEDULE_TIMEOUT`); the patch's 6 ms would be a
  regression.
