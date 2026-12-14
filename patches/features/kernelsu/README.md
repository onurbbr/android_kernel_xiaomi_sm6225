# kernelsu

KernelSU-Next, the kernel-side root implementation the manager app talks to.

This is the plain upstream tree. When `susfs` is among the selected features
the series applied the `kernelsu-susfs` group instead, which carries the same
driver plus the kernel-side SUSFS glue it needs.

- Upstream: https://github.com/KernelSU-Next/KernelSU-Next
- Branch: `dev`
- Commit: `b810f4c6e78bbde8fba7a5f5d2d9c609634092ab` (2026-12-06)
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

On android18-7.3-lts the driver compiles unchanged; the `drivers/Kconfig`
integration hunk moved because 7.3 sources `drivers/resctrl/Kconfig` after
`drivers/cdx/Kconfig`, so the source line sits between the two.

## Why the plain tree and not the fork

SUSFS patches itself into the driver: `kernelsu-susfs` externs `ksu_cred`,
`susfs_is_current_ksu_domain` and the `ksu_handle_execveat` family, none of
which exist here. A build that does not ask for SUSFS therefore uses this
group, so it carries no SUSFS code at all.

## Version pin

The driver's `Kbuild` reads `KSU_VERSION` from git, which a vendored tree is
not. `build/fetch-sources.sh` computes the version once at fetch time from
the pinned commit — `30000 + git rev-list --count` of the merge base with
`FEATURE_KERNELSU_BRANCH` — and rewrites the fallback values in `Kbuild`.
Nothing is hard-coded in the patch, and moving the pin in
`build/config/sources.env` moves the reported version.

Because both root groups were pinned at the same commit (`b810f4c6` is also
the merge base of the SUSFS fork), they report the same version code and
accept the same manager APK.

## Manager

The kernel accepts the official KernelSU-Next manager signature
(`0x3e6:79e59011…`). A manager built from a fork has a different signing
certificate and is rejected unless its hash is added to
`KSU_NEXT_MANAGER_LIST` in `Kbuild`.
