# kernelsu

KernelSU-Next, the kernel-side root implementation the manager app talks to.

This is the plain upstream tree. When `susfs` is among the selected features
the series applies the `kernelsu-susfs` group instead, which carries the same
driver plus the kernel-side SUSFS glue it needs.

- Upstream: https://github.com/KernelSU-Next/KernelSU-Next
- Branch: `dev`
- Commit: `11c5ff88ed5da6dde1ffef055335352a37c36ae6` (v3.5.0, 2026-12-31)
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

- `drivers/kernelsu/**` — the upstream `kernel/` subtree.
- `drivers/Kconfig` — sources `drivers/kernelsu/Kconfig`.
- `drivers/Makefile` — `obj-$(CONFIG_KSU) += kernelsu/`.

`kernel/include/uapi` is a symlink to the repository's `uapi/` directory
upstream; the patch replaces it with a real directory holding the six
headers, because only `kernel/` is vendored.

## 7.3 adaptation

The vendored tree is upstream v3.5.0 (`11c5ff88`) with the `selinux_hide`
fixes for the 7.3 SELinux API: the four callback hooks are marked
`__nocfi`, the static `context_struct_compute_av()` helper is renamed to
`ksu_context_struct_compute_av()` so it cannot collide with the kernel
symbol lookup, and the unconditional `hook_selinux_status_open()` call is
removed from init. The `include/uapi` headers are the same six files as
upstream `uapi/`.

Rebasing notes for the next bump: reapply those five edits to
`feature/selinux_hide.c` after vendoring the new upstream tree, and keep
upstream's `Kbuild` fallback lines (`KSU_VERSION_FALLBACK := 1` and
`KSU_VERSION_TAG_FALLBACK := v0.0.1`) so `ksuversion.sh` can rewrite them.
Upstream issue #4145 / PR #4148 (`0e3ff7de`) is included in v3.5.0: it
serializes the updated SELinux policy before publishing it so
`/sys/fs/selinux/policy` keeps opening after rule updates; the fork also
carries it.

## Why the plain tree and not the fork

SUSFS patches itself into the driver: `kernelsu-susfs` externs `ksu_cred`,
`susfs_is_current_ksu_domain` and the `ksu_handle_execveat` family, none of
which exist here. A build that does not ask for SUSFS therefore uses this
group, so it carries no SUSFS code at all.

## Version pin

The driver's `Kbuild` reads `KSU_VERSION` from git, which a vendored tree is
not. `scripts/fetch-sources.sh` computes the version once at fetch time from
the pinned commit — `30000 + git rev-list --count` of the merge base with
`FEATURE_KERNELSU_BRANCH` — and rewrites the fallback values in `Kbuild`.
Nothing is hard-coded in the patch; moving the pin in `configs/sources.env`
moves the reported version.

## Manager

The kernel accepts the official KernelSU-Next manager signature
(`0x3e6:79e59011…`).
