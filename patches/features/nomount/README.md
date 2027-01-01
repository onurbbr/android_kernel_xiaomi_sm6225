# nomount

NoMount redirects individual paths inside the VFS instead of installing an
overlay. Nothing appears in `/proc/mounts`, no mount id is consumed, and a
systemless change needs no second mount namespace.

## Upstream

* Repository: https://github.com/maxsteeel/nomount
* Commit: 76dd549067e6b17eab588fd16cb88984cbe1f517 (v2.4.1)
* Licence: GPL-2.0-only for the kernel driver (`kernel/LICENSE`), GPL-3.0-only
  for the userspace side, which is not included here.

Upstream installs itself by symlinking `fs/nomount` at the repository copy and
appending a line to `fs/Makefile` and `fs/Kconfig`. The patch does the same
thing as ordinary files, so the tree carries no symlink pointing outside it and
`git format-patch` can describe the change.

v2.4.1 keeps the v24 kernel wire protocol and carries the readdir cursor
rework (lazily allocated per-file cursor instead of the virtual offset
encoding), immutable-mount stat fidelity, bloom-skip child lookup misses,
SELinux context copying from the backing inode, and compat/misc fixes
including `->iterate` detection and the boot-time version log.

## What it changes

* `fs/nomount/{Kconfig,Makefile,nomount.c,nomount.h}`: the driver, taken
  verbatim apart from the header paths the install step would have created.
* `fs/Kconfig`: `source "fs/nomount/Kconfig"` before the final `endmenu`.
* `fs/Makefile`: `obj-$(CONFIG_NOMOUNT) += nomount/` at the end of the file.

The Makefile's commit count comes from a `git rev-list` in the source
repository. In a vendored tree there is no such repository, so the variable
stays empty and only `NOMOUNT_COMMIT_COUNT` is left undefined; nothing else
depends on it.

## Verification

```sh
build/fetch-sources.sh --variant custom
build/build.sh --variant custom --config-only
grep CONFIG_NOMOUNT out/.config
```
