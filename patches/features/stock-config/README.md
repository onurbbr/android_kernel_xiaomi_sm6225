# stock-config

Not an upstream feature: this repository's own asset.

`build/assets/stock-gki-6.18.config` is the kernel configuration Google
publishes with its GKI artefacts, taken from the `kernel/prebuilts/6.18/arm64`
project, branch `android17-release`, commit
`6b2d4fe8c0c7ffe9e72f64dbc9811d6a8d4d2907`, file `kernel-6.18-gz` (a
gzip-compressed arm64 `Image`), extracted with `scripts/extract-ikconfig`.

The newest published artefact is 6.18.16, which is why the vendored config
carries that header. `build.sh` installs it as `stock_defconfig` in the
output directory and rewrites only the header line from `ACK_VERSION`; the
rest of the file is byte-identical to the download.

One Kbuild rule (`kernel/Makefile`) is repointed from the build's own
`.config` to that file, so `/proc/config.gz` presents the stock GKI
configuration in both variants rather than the local overlay. The output
directory is used rather than the source tree because the release string
carries the source tree's HEAD: a file written into the tree while building
would move that commit on every build.

Licence: GPL-2.0-only, the same as the kernel tree it comes from.
