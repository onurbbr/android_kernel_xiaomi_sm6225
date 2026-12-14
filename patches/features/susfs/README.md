# susfs

SUSFS, the kernel-side hiding layer that keeps the root implementation out of
the interfaces the platform and the app sandbox inspect.

- Project: https://gitlab.com/simonpunk/susfs4ksu
- Upstream branch the port is based on: `gki-android16-6.12`
- Upstream commit: `68f62fae75ada3959f816841a3c64299383521ed`
- 6.18 port vendored from: https://github.com/WildKernels/GKI_KernelSU_SUSFS
  (`.github/actions/susfs/susfs618/kernel_patches/`)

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

31 files: the new `fs/susfs.c`, `include/linux/susfs.h`,
`include/linux/susfs_def.h`, one line in `fs/Makefile`, and hooks in
`fs/`, `mm/`, `kernel/` and `security/selinux/`.

## Porting notes

- The patch is the WildKernels 6.18 port, not a fresh forward-port.
- One hunk re-anchored: `__access_remote_vm()` in `mm/memory.c` calls ACK's
  `ptshare_get_user_page_vma_remote()`, while the upstream patch expects
  `get_user_page_vma_remote()`. The `CONFIG_KSU_SUSFS_SUS_MAP` guard is
  applied around the local call.
- Requires the `dev-susfs` branch of KernelSU-Next (see the `kernelsu`
  feature): the hooks reference `ksu_su_compat_enabled` as a static key and
  the `ksu_handle_*` exports that only that branch provides.
- Two fixes the vendored port is missing on 6.18; both are taken from a tree
  that is known to boot on this device.
  - `ND_FLAGS_LOOKUP_LAST` was `0x2000000`, which 6.18 defines as
    `LOOKUP_NO_MAGICLINKS`. Path lookup ors the flag into `nd->flags` for
    every final component that takes the slow path, so a magic link
    (`/proc/self/fd/N`, `/proc/self/exe`, `/proc/self/ns/*`) resolved as the
    last component came back `-ELOOP`. It is `BIT(15)` now, the last spare
    pathwalk bit.
  - `clone_mnt()` copies `old->mnt.mnt_flags` and keeps
    `VFSMOUNT_MNT_FLAGS_KSU_UNSHARED_MNT`. That bit means "this mount's ID
    was never put in the xarray", so `mnt_free_id()` skips it — but a plain
    clone of an unshared mount does get a real ID, so its slot stayed behind
    and pointed at the freed mount. The bit is cleared before the unshared
    case sets it again.
  - `susfs_is_inode_sus_path()` was defined with one parameter while
    `fs/namei.c` and `fs/readdir.c` call it with two (`idmap`, `inode`). On
    arm64 the callee reads `x0`, so it received the idmap pointer as its
    inode and dereferenced it. `struct mnt_idmap` is 136 bytes and
    `struct inode` keeps `i_mapping` at offset 48 and `i_sb` at 40, so for
    the zeroed `nop_mnt_idmap` the read lands on NULL (the
    "inode->i_mapping is NULL" spam) and for any other idmap on a wild
    `i_sb`, which crashes the boot. The definition
    and its in-file prototype now take `(struct mnt_idmap *idmap, struct
    inode *inode)`; the idmap is not consulted because this port filters on
    the caller's uid.

## android18-7.3-lts port

The same SUSFS logic, with the hook sites refreshed for 7.3:

- `fs/exec.c` and `fs/open.c`: `do_execveat_common()` and
  `do_faccessat()` allocate their arguments through `CLASS()` cleanup, so the
  execve/access hooks are placed inside the existing lifetime instead of
  around `user_path_at()`.
- `fs/namei.c`: `d_alloc_parallel()` takes two arguments and
  `lookup_open()` was rewritten; the SUS path retry runs inside the new
  lookup loop, and `open_last_lookups()` sets `ND_STATE_OPEN_LAST`.
- `fs/namespace.c`: `__lookup_mnt()` now has a mount-cover path; the SUS
  mount lookup hook is placed before both. `CL_COPY_MNT_NS` is set in
  `copy_mnt_ns()` alongside `CL_SLAVE`.
- `fs/readdir.c`: the dir callbacks report errors through `buf->error`; the
  ilookup check stays at the same point in each `fill*()` callback.
- `fs/proc/task_mmu.c`: `show_smaps_rollup()` iterates with `for_each_vma()`;
  the SUS_MAP skip is at the top of the loop. `struct inode::i_ino` is u64
  now, so the kstat logs and `seq_printf` calls use `%llu`.
- `fs/proc/fd.c` and `fs/notify/fdinfo.c`: the kstat spoof printf uses the
  7.3 `%llu` inode format.
- `mm/memory.c`: 7.3 calls `get_user_page_vma_remote()` again, so the
  `ptshare_...` adjustment above is no longer needed.
