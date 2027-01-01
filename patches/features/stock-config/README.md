# stock-config

Not an upstream feature: this repository's own asset.

`assets/stock-gki-7.3.config` is the stock GKI configuration: the
`arch/arm64/configs/gki_defconfig` from the ACK tree (`kernel/common`) at
the pinned commit `eeb97cbfb69f326d2a90a3de6db6b4c7a95b3bf7`
(`STOCK_COMMIT`), expanded through Kconfig (`make ARCH=arm64 LLVM=1
gki_defconfig`) against a pristine checkout of that commit. It is a full
generated `.config` (8796 lines, header `# Linux/arm64 7.3.6 Kernel
Configuration`, `CONFIG_LOCALVERSION="-4k"`). The compiler lines describe
the AOSP prebuilt clang r596125 (22.0.2) selected from `CLANG_VERSION` in
the ACK constants, the same compiler `build.sh` uses.
`scripts/refresh-stock-config.sh` re-downloads and re-expands it from that
commit with that prebuilt clang; builds never reach the network.

`build.sh` installs it as `stock_defconfig` in the output directory. One
Kbuild rule (`kernel/Makefile`) is repointed from the build's own `.config`
to that file, so `/proc/config.gz` presents the stock GKI configuration in
both variants rather than the local overlay. The output directory is used
rather than the source tree because the release string carries the source
tree's HEAD: a file written into the tree while building would move that
commit on every build.

Licence: GPL-2.0-only, the same as the kernel tree it comes from.
