# misc

Configuration only; no kernel source changes.

- Upstream: the Linux kernel tree itself.
- Licence: GPL-2.0-only.

## What it enables

- OverlayFS, tmpfs xattrs and tmpfs POSIX ACLs — used by the platform and by
  container runtimes.
- `KALLSYMS_ALL`, so every symbol can be looked up by name.
- `CFS_BANDWIDTH`, which is how Android enforces cgroup CPU limits.
- nftables as modules, with `NFT_COMPAT` so iptables userspace keeps working.

Most of these are already on in `gki_defconfig`; setting them again means a
future ACK release cannot quietly turn one off for the custom variant.

## Deliberately off

`CONFIG_FANOTIFY` stays disabled. Enabling it changes `enum ucount_type`,
`struct user_namespace.ucount_max` and `struct fsnotify_group`, which changes
the symbol CRCs of the GKI modules built against the stock tree; those modules
then refuse to load. Nothing on the device needs it.
