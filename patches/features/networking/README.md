# networking

Configuration only; no kernel source changes.

- Upstream: the Linux kernel tree itself (net/netfilter, fs/smb/client).
- Licence: GPL-2.0-only.

## What it enables

- `CONFIG_IP_SET` and the whole set-type family, plus `NETFILTER_XT_SET`.
  Firewall managers and several root implementations program ipsets; without
  them the `-m set` match is missing and rules silently fail to load.
- `CONFIG_CIFS` as a module, for apps that mount SMB shares.
- WireGuard is already `=y` in `gki_defconfig`; the build asserts it.

BBR, CAKE and MGLRU are deliberately NOT enabled: `build/config/tapas.fragment`
turns them off for the device and this feature does not re-enable them.
