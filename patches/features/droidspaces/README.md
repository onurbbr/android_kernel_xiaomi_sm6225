# droidspaces

Container support for the DroidSpaces app: systemd in a Debian or Ubuntu
rootfs, with its own IPC, PID and user namespaces.

DroidSpaces needs `CONFIG_SYSVIPC` and `CONFIG_POSIX_MQUEUE`. Both add fields
to `struct task_struct`, which shifts every field after them and changes the
CRC of symbols the vendor modules were built against, so the device boots into
modules that refuse to load. The patch places the two SysV IPC unions in the
padding next to `rt_priority` instead, and removes the original members, so no
offset changes. This makes the options safe to enable; the fragment enables
them together with the namespaces and the network helpers the app documents.

## Upstream

* Repository: https://github.com/ravindu644/Droidspaces-OSS
* Commit: 863eed3ccdefc265566d8d11c3dcd48bad86b9d0 (v7.6.0)
* File: `Documentation/resources/kernel-patches/GKI/kernel-6.12/001.GKI-6.12-or-above-fix_sysvipc_kabi.patch`
* Licence: GPL-3.0

DroidSpaces documents the 6.12 directory for "6.12 and newer", so the 6.18
tree takes the same patch. Only the `//` comments around the removed members
were rewritten into a block comment.

## What it changes

`include/linux/sched.h`: the two `CONFIG_SYSVIPC` members move from after
`nameidata` into packed unions beside `rt_priority`.

`CONFIG_CFS_BANDWIDTH` and `CONFIG_CGROUP_PIDS` are deliberately not touched:
DroidSpaces documents them as ABI-breaking and the GKI configuration already
sets both.

## Verification

```sh
build/fetch-sources.sh --variant custom
build/build.sh --variant custom --config-only
grep -E 'CONFIG_SYSVIPC|CONFIG_POSIX_MQUEUE|CONFIG_IPC_NS' out/.config
```
