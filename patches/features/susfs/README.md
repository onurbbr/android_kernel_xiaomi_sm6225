# susfs

SUSFS, the kernel-side hiding layer that keeps the root implementation out of
the interfaces the platform and the app sandbox inspect.

- Project: https://gitlab.com/simonpunk/susfs4ksu (SUSFS v2.4.0)
- Upstream branch the port is based on: `gki-android16-6.12`
- Upstream commit: `89d77f3575e626ee6ad9f820de5b8ee24ca87951`
- 6.18 port vendored from: https://github.com/WildKernels/GKI_KernelSU_SUSFS
  at `124cf3ddc4c02a4bd28381921f3709ea6cd1021b`, which applies the 6.12 patch
  plus its 6.18 fix patches; its `next` flavour also carries pershoot's
  three `fs/susfs.c` picks (`c295ff24`, `08cbf196`, `2e6b9936`) for
  KernelSU-Next.

No upstream branch exists for android17-6.18 — susfs4ksu's newest is
gki-android16-6.12 — so the port is a third-party one and is vendored rather
than fetched.

## Licence

GPL-3.0. Copyright simonpunk, the susfs4ksu contributors, and the authors of
the 6.18 port.

## What it does

Adds `fs/susfs.c` plus the hooks in path lookup, `readdir`, `stat`, mount
handling, `/proc` reporting, SELinux AVC and mmap that let the manager hide
user-defined paths, mount IDs, kstat values, the uname string, the kernel
cmdline, redirected opens and mmapped files, and strips the ksu/susfs symbols
from `/proc/kallsyms` at build time.

## What the patch touches

29 files: the new `fs/susfs.c`, `include/linux/susfs.h`,
`include/linux/susfs_def.h`, hooks in `fs/`, `mm/`, `kernel/` and
`security/selinux/`, and the compile-time symbol filters in
`scripts/kallsyms.c` and `scripts/link-vmlinux.sh`.

## Porting notes

- The patch is assembled the way the WildKernels 6.18 port builds it: the
  simonpunk `gki-android16-6.12` base patch (with pershoot's `fs/susfs.c`
  picks applied) plus the port's per-file 6.18 fix patches, not a fresh
  forward-port.
- `__access_remote_vm()` in `mm/memory.c` calls ACK's
  `ptshare_get_user_page_vma_remote()`, while the base patch expects
  `get_user_page_vma_remote()`; the port's reject fix re-anchors the
  `CONFIG_KSU_SUSFS_SUS_MAP` guard around the local call.
- Requires the `dev-susfs` branch of KernelSU-Next (see the `kernelsu`
  feature): the hooks reference `ksu_su_compat_enabled` as a static key and
  the `ksu_handle_*` exports that only that branch provides.
- 6.18 updates carried by the port:
  - Symbol hiding moved from a runtime `/proc/kallsyms` filter to a
    compile-time symbol table in `scripts/kallsyms.c`, enabled through
    `scripts/link-vmlinux.sh`.
  - The fake mount-id allocators use a private `sus_mnt_id_ida` and the 6.18
    `struct mount` layout, and `mnt_free_id()` frees fake ids from that ida.
  - `ND_FLAGS_LOOKUP_LAST` is `0x800` (a spare pathwalk bit on 6.18), so it
    no longer collides with `LOOKUP_NO_MAGICLINKS` (`BIT(25)`).
  - `susfs_is_inode_sus_path()` takes the inode only and both callers in
    `fs/namei.c` and `fs/readdir.c` were updated to match.
  - Missing prototypes in `fs/susfs.c`, `fs/namespace.c`, `fs/statfs.c` and
    `security/selinux/ss/services.c`, and the SELinux per-cred
    `cred_security_struct` split, are fixed by the port's fix patches.
- One local fix remains on top of the port: `clone_mnt()` clears
  `VFSMOUNT_MNT_FLAGS_KSU_UNSHARED_MNT` before the unshared case sets it
  again. `MNT_INTERNAL_FLAGS` does not cover that bit, so a clone of an
  unshared mount would inherit it and never free its id.
