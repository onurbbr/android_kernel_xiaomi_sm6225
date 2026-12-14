# ntsync

Configuration only; the driver is already in the kernel tree.

- Upstream: `drivers/misc/ntsync.c`, mainline Linux 6.14 and later.
- Licence: GPL-2.0-only.

`CONFIG_NTSYNC` is added by `fragment`. On 6.18 the driver lives in the ACK
tree (`drivers/misc/ntsync.c`, Kconfig at `drivers/misc/Kconfig:538`), so
there is nothing to backport — the WildKernels bundle prints the same and
skips its patch on this version.
