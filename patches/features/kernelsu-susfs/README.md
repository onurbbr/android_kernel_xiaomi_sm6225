# kernelsu-susfs

KernelSU-Next, the kernel-side root implementation the manager app talks to,
with the kernel-side SUSFS glue built in.

The series applies this group only when `susfs` is among the selected
features. Every other selection uses the plain `kernelsu` group, which is the
same upstream tree without the fork's SUSFS code.

- Upstream: https://github.com/pershoot/KernelSU-Next (a KernelSU-Next fork)
- Branch: `dev-susfs`
- Commit: `ca03c0f9b08dbf74694f3f5480bb39c9df3c43f2` (2026-12-18)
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

- `drivers/kernelsu/**` — the upstream `kernel/` subtree, with one change:
  the version fallback in `Kbuild` is pinned (see below).
- `drivers/Kconfig` — sources `drivers/kernelsu/Kconfig`.
- `drivers/Makefile` — `obj-$(CONFIG_KSU) += kernelsu/`.

## Version pin

`Kbuild` derives `KSU_VERSION` and `KSU_VERSION_TAG` from its own git history
and falls back to `1` / `v0.0.1` when the directory is not its own
repository. A vendored tree is never one.

The patch keeps upstream's text untouched. `build/fetch-sources.sh` computes
the two values from the pinned commit and writes them into the fallback, so
the manager sees the number a full checkout of the branch would report:

    KSU_VERSION = 30000 + git rev-list --count $(git merge-base <pin> origin/<branch>)
    KSU_VERSION_TAG = git describe --tags --abbrev=0 <same commit>

It uses a blob-less clone cached under `workspace/.cache/ksun`, needs no
working tree, and fails the fetch rather than falling back if the count or the
tag cannot be resolved. Nothing is hard-coded: moving
`FEATURE_KERNELSU_COMMIT` in `build/config/sources.env` moves the version,
with no second edit anywhere.

`FEATURE_KERNELSU_BRANCH` names the branch the count is measured against
(`dev` for this fork). It matters: KernelSU-Next numbers releases by commits
on that branch, so a commit counted against the wrong branch reports a
different version.

## Porting notes

None beyond the two integration lines: KernelSU-Next states support up to
6.18, and the 6.18 supercall path is what this release ships. The earlier
`KSU_MULTI_MANAGER_SUPPORT` option does not exist in this version — multiple
managers are handled at run time — so the fragment does not set it.

This is the `dev-susfs` branch rather than upstream `dev`: it carries the
kernel-side SUSFS glue (the `ksu_su_compat_enabled` static key, the
`ksu_handle_*` exports and `susfs_is_current_ksu_domain()`) that the SUSFS
patch below compiles against. Upstream `dev` compiles SUSFS out of tree as a
loadable module instead.

The GKI protected-exports list that older trees carried under
`android/abi_gki_protected_exports_*` and `modules.bzl` does not exist in ACK
6.18.39, so nothing is removed to let the vendor modules load.

This refresh is based on upstream dev `637c18ba` (the same pin as the plain
`kernelsu` group, so the reported version matches). It adds UID policy
snapshots, the KSU marks split, SuSFS v2.4.0 coexistence and the Samsung
KDP/RKP/DEFEX compatibility helpers; the kernel-side SUSFS glue the feature
patch links against is unchanged.
