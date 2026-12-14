assets
============

Files the build installs into the tree or hands to the packaging scripts.
They are vendored so that a build never reaches the network for them.

stock-gki-6.18.config
---------------------
The kernel configuration Google publishes for the 6.18 GKI kernel, used as
the content of /proc/config.gz (see patches/features/stock-config).

- Source:  https://android.googlesource.com/kernel/prebuilts/6.18/arm64
- Commit:  6b2d4fe8c0c7ffe9e72f64dbc9811d6a8d4d2907 (branch android17-release)
- File:    kernel-6.18-gz, gzipped arm64 Image, configuration extracted with
           $COMMON/scripts/extract-ikconfig
- sha256:  eb02ed129a7570234916e7503992b34d1a5fad62ab68306df15d5c0659139f66
- Licence: GPL-2.0-only, the same as the kernel tree it comes from.

The newest release with a published prebuilt when this was taken was 6.18.16,
so the file names 6.18.16 internally. build.sh rewrites line 3 (the
`# Linux/arm64 ... Kernel Configuration` header) to the release being built
and leaves every other byte alone. Re-take it with scripts/refresh-stock-config.sh.

The remaining files come from the previous tree and are unchanged: the module
load and block lists, the vendor_dlkm etc/ contents, the file contexts and the
vendor autoconf header. modules.softdep and system_dlkm.modules.blocklist had
trailing whitespace stripped; nothing else differs.
