# susfs

SUSFS, the kernel-side hiding layer that keeps the root implementation out of
the interfaces the platform and the app sandbox inspect.

- Project: https://gitlab.com/simonpunk/susfs4ksu (SUSFS v2.4.0)
- 7.3 integration vendored from:
  https://github.com/SanketRohilla/android_kernel_xiaomi_sm6225_7.3
  at `7.3.11-legacy` (`ee7bf783b274d1b91364a21566ab70bdf6d31cab`), commits
  `9c5c5d4ca`, `56a67dae0`, `4ab7678b7`, `0b1ae197c`, with the post-execve
  fix from `437468476`

## Licence

GPL-3.0. Copyright simonpunk, the susfs4ksu contributors, and the authors of
the 7.3 integration.

## What it does

Adds `fs/susfs.c` plus the hooks in path lookup, `readdir`, `stat`, mount
handling, `/proc` reporting, SELinux AVC and mmap that let the manager hide
user-defined paths, mount IDs, kstat values, the uname string, the kernel
cmdline, redirected opens and mmapped files, and strips the ksu/susfs symbols
from `/proc/kallsyms` at build time.

## What the patch touches

33 files: the new `fs/susfs.c`, `include/linux/susfs.h`,
`include/linux/susfs_def.h`, hooks in `fs/`, `mm/`, `kernel/`, `block/`,
`drivers/input/` and `security/selinux/`, and the compile-time symbol filters
in `scripts/kallsyms.c` and `scripts/link-vmlinux.sh`.

## Porting notes

- The patch is the SUSFS v2.4.0 kernel side from the 7.3.11-legacy tree,
  re-based onto the pinned `android18-7.3-lts` (7.3.6) tree. The `%llu`
  format fix for 64-bit `inode->i_ino` logs is included and the v2.4.0
  prototypes are declared in `include/linux/susfs.h` for
  `-Wmissing-prototypes`.
- The post-execve hook accidentally added by `9c5c5d4ca` in
  `kernel_execve()` is removed, as in `437468476`.
- The 7.3.11 commits also carried NoMount v2.4.1, the `KBUILD_MOD_INTREE`
  modpost override, BakaSU-specific guards and the netbpfload release
  string hack; none of those are part of this group.
- The hooks require the `kernelsu-susfs` group (`dev-susfs` branch of
  KernelSU-Next): `ksu_su_compat_enabled` as a static key, the
  `ksu_handle_execveat` family with `void *argv` signatures,
  `susfs_is_current_ksu_domain()`, and non-static
  `ksu_selinux_hide_enabled` / `ksu_selinux_hide_running`.
