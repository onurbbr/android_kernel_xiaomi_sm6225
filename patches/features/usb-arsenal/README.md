# usb-arsenal

USB-Arsenal installs operating systems by presenting an image to a host over
the USB gadget interface. Its image list includes DVDs, and the mass storage
function refuses to serve those without the DVD handling added by PiKVM.

## Upstream

* Repository: https://github.com/ravindu644/USB-Arsenal
* Commit: 8bbfc5f3c161258ecda8d3607c462acb1d01158d (v1.8.5)
* File: `kernel-patches/6.12/0001-pikvm-msd-dvd-support.patch`
* Licence: GPL-3.0
* Original author: Maxim Devaev <mdevaev@gmail.com>, PiKVM

USB-Arsenal maps 6.18 onto its 6.12 set, and the patch applies to 6.18.39
unchanged: it touches only `f_mass_storage.c` and `storage_common.[ch]`, none
of which moved between the two releases.

## What it changes

* `drivers/usb/gadget/function/f_mass_storage.c`: adds the DVD read paths
  (READ_HEADER, READ_TOC, GET_CONFIGURATION, mode pages) and reports the
  backing file as a DVD when it is large enough.
* `drivers/usb/gadget/function/storage_common.[ch]`: the `cd_as_dvd` flag and
  its helpers. The bit sits after `nofua` and is hidden from genksyms
  (`#ifndef __GENKSYMS__`) so the GKI `struct fsg_lun` layout and the symbol
  CRCs of the stock modules stay unchanged.

The fragment only restates the two options that build the function; the GKI
configuration already enables them.

## Verification

```sh
build/fetch-sources.sh --variant custom
build/check-patches.sh --variant custom
```
