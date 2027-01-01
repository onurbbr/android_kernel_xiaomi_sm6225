# kernelsu-susfs

KernelSU-Next, the kernel-side root implementation the manager app talks to,
with the kernel-side SUSFS glue built in.

The series applies this group only when `susfs` is among the selected
features. Every other selection uses the plain `kernelsu` group, which is the
same upstream tree without the fork's SUSFS code.

- Upstream: https://github.com/pershoot/KernelSU-Next (a KernelSU-Next fork)
- Branch: `dev-susfs`
- Commit: `ceae9f88365e3e9dd6f9089cc6d437c0360b92d3` (v3.5.0 based, 2026-12-31)
- Vendored path: `kernel/` only, installed as `drivers/kernelsu/`

## Licence

The kernel subtree carries its own `LICENSE`, which is GPL-2.0; the
repository as a whole is GPL-3.0. Only the kernel subtree is redistributed
here, so this feature is GPL-2.0. Copyright the KernelSU and KernelSU-Next
contributors, including the original KernelSU author weishu
(https://github.com/tiann/KernelSU).

## What it does

Hooks the system call path, probes for and patches the kernel's
`sys_call_table` dispatch, and exposes a supercall interface that the manager
app uses for `su`, module mounting, app profiles and signature checks. It
also loads the module-provided metainstaller and the preinit runner.

## What the patch touches

- `drivers/kernelsu/**` — the upstream `kernel/` subtree, with the SUSFS
  integration, the `KSU_SUSFS*` Kconfig options and the Samsung
  KDP/RKP/DEFEX compatibility helpers the fork carries.
- `drivers/Kconfig` — sources `drivers/kernelsu/Kconfig`.
- `drivers/Makefile` — `obj-$(CONFIG_KSU) += kernelsu/`.

`kernel/include/uapi` is a symlink to the fork's `uapi/` directory upstream;
the patch replaces it with a real directory holding the six headers, because
only `kernel/` is vendored.

## Version pin

`Kbuild` derives `KSU_VERSION` and `KSU_VERSION_TAG` from its own git history
and falls back to `1` / `v0.0.1` when the directory is not its own
repository. A vendored tree is never one.

The patch keeps upstream's text untouched. `scripts/fetch-sources.sh` computes
the two values from the pinned commit and writes them into the fallback, so
the manager sees the number a full checkout of the branch would report:

    KSU_VERSION = 30000 + git rev-list --count $(git merge-base <pin> origin/<branch>)
    KSU_VERSION_TAG = git describe --tags --abbrev=0 <same commit>

`FEATURE_KERNELSU_SUSFS_BRANCH` names the branch the count is measured
against (`dev-susfs` for this fork). It matters: KernelSU-Next numbers
releases by commits on that branch, so a commit counted against the wrong
branch reports a different version.

## Porting notes

This is the `dev-susfs` branch rather than upstream `dev`: it carries the
kernel-side SUSFS glue that the `susfs` patch compiles against — the
`ksu_su_compat_enabled` static key, the `ksu_handle_execveat` family with
the `void *argv` signatures SUSFS hooks call, `susfs_is_current_ksu_domain()`,
the non-static `ksu_selinux_hide_enabled` / `ksu_selinux_hide_running` flags,
and the `KSU_SUSFS*` Kconfig options. Upstream `dev` has no in-kernel SUSFS
glue and cannot build the `susfs` patch.

The fork is based on upstream v3.5.0 (`11c5ff88`), the same base as the
plain `kernelsu` group. On top of that base it adds SUSFS v2.4.0 integration
(always-on secure-session/execve hooks, the `kernel/susfs` guard module
sources) and Samsung KDP/RKP/DEFEX late-load compatibility helpers, all
guarded by Kconfig and left disabled where not applicable on this board.

The vendored tree carries the same `selinux_hide` fixes as the plain group
(`__nocfi` on the `my_write_context`, `my_write_access`,
`my_sel_read_sidtab_hash_stats` and `my_sel_open_handle_status` callbacks,
and `context_struct_compute_av` renamed to `ksu_context_struct_compute_av`)
so the 7.3 tree does not hit CFI or bootloop failures.

The fork's `KSU_THRONE_TRACKER_ALWAYS_THREADED` option defaults to `y` and
is disabled in this group's fragment: on Android 15 the always-threaded
tracker runs in kthreadd's mount namespace where `/data` is not mounted,
so the manager APK is never crowned and the app reports Not installed.
Leave that fragment line when bumping the pin.

No BakaSU, Baseband Guard or ColorOS symbols are introduced by this group.

## Manager

The kernel accepts the official KernelSU-Next manager signature
(`0x3e6:79e59011…`), plus the second signature pair the fork carries
(`0x338:f26471a2…`). A manager built from another fork has a different
signing certificate and is rejected unless its hash is added to
`KSU_NEXT_MANAGER_LIST` in `Kbuild`.
