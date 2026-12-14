#!/usr/bin/env python3
"""check_modules.py - preflight one load set of kernel modules before packing an image.

Every .ko found (recursively) under the given directories is treated as ONE load set:
pass only the stage-1 dir to check vendor_boot on its own, or the stage-1 AND stage-2
dirs together to check the full boot. Exit status 1 if any ERROR is reported.

Catches: vermagic mismatch, missing/prefixed MODULE_LICENSE (built without -DMODULE),
undefined init_module/cleanup_module, unresolved symbols, GPL-only symbols used by a
non-GPL module, missing MODULE_IMPORT_NS, and dependencies that live outside this set.
"""
import argparse
import os
import struct
import sys

GPL_COMPATIBLE = {"GPL", "GPL v2", "GPL and additional rights",
                  "Dual BSD/GPL", "Dual MIT/GPL", "Dual MPL/GPL"}
SHT_SYMTAB, STB_GLOBAL, SHN_UNDEF, SHN_LORESERVE = 2, 1, 0, 0xFF00


def modname(path):
    base = os.path.basename(path)
    if base.endswith(".ko"):
        base = base[:-3]
    return base.replace("-", "_")


class Elf:
    def __init__(self, path):
        with open(path, "rb") as f:
            self.data = d = f.read()
        if d[:4] != b"\x7fELF" or d[4] != 2 or d[5] != 1:
            raise ValueError("not a 64-bit little-endian ELF")
        shoff, = struct.unpack_from("<Q", d, 0x28)
        shentsize, shnum, shstrndx = struct.unpack_from("<HHH", d, 0x3A)
        self.sh = [struct.unpack_from("<IIQQQQIIQQ", d, shoff + i * shentsize)
                   for i in range(shnum)]
        names_off = self.sh[shstrndx][4]
        self.names = [self.cstr(names_off + s[0]) for s in self.sh]

    def cstr(self, off):
        return self.data[off:self.data.index(b"\0", off)].decode(errors="replace")

    def section(self, name):
        for n, s in zip(self.names, self.sh):
            if n == name:
                return self.data[s[4]:s[4] + s[5]]
        return b""

    def symbols(self):
        """Yield (name, binding, section_index) for every named .symtab entry."""
        for s in self.sh:
            if s[1] != SHT_SYMTAB:
                continue
            str_off = self.sh[s[6]][4]
            for p in range(s[4] + 24, s[4] + s[5], 24):  # entry 0 is the null symbol
                st_name, st_info, _other, st_shndx = struct.unpack_from("<IBBH", self.data, p)
                if st_name:
                    yield self.cstr(str_off + st_name), st_info >> 4, st_shndx


def modinfo(elf):
    info = {}
    for entry in elf.section(".modinfo").split(b"\0"):
        if b"=" in entry:
            key, val = entry.decode(errors="replace").split("=", 1)
            info.setdefault(key, []).append(val)
    return info


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--kernelrelease", required=True,
                    help="contents of $KOUT/include/config/kernel.release")
    ap.add_argument("--symvers", action="append", default=[],
                    help="Module.symvers file; pass the kernel's, plus each external module build's")
    ap.add_argument("dirs", nargs="+", help="directories holding this load set's .ko files")
    args = ap.parse_args()

    errors, warnings = [], []
    err = lambda m, s: errors.append(f"ERROR {m}: {s}")
    warn = lambda m, s: warnings.append(f"warn  {m}: {s}")

    mods = {}
    for d in args.dirs:
        for root, _dirs, files in os.walk(d):
            for f in sorted(files):
                if not f.endswith(".ko"):
                    continue
                p = os.path.join(root, f)
                name = modname(p)
                if name in mods:
                    err(name, f"present twice: {mods[name][0]} and {p}")
                    continue
                try:
                    elf = Elf(p)
                except (ValueError, struct.error) as e:
                    err(name, f"{p}: {e}")
                    continue
                mods[name] = (p, elf, modinfo(elf))
    if not mods:
        sys.exit("no .ko files found")

    exports = {}  # symbol -> (provider, gpl_only, namespace; None = unknown)
    for sv in args.symvers:
        with open(sv) as f:
            for line in f:
                cols = line.rstrip("\n").split("\t")
                if len(cols) >= 4:
                    ns = cols[4].strip('"') if len(cols) > 4 else ""
                    exports[cols[1]] = (modname(cols[2]), cols[3].endswith("_GPL"), ns)
    # Fallback: exports declared by the staged modules themselves (if local symbols survived strip).
    for name, (_p, elf, _i) in mods.items():
        for sym, _bind, shndx in elf.symbols():
            if sym.startswith("__ksymtab_") and SHN_UNDEF < shndx < SHN_LORESERVE \
                    and elf.names[shndx] in ("__ksymtab", "__ksymtab_gpl"):
                exports.setdefault(sym[len("__ksymtab_"):],
                                   (name, elf.names[shndx] == "__ksymtab_gpl", None))

    for name, (path, elf, info) in sorted(mods.items()):
        vermagic = (info.get("vermagic") or [""])[0]
        if not vermagic:
            err(name, "no vermagic in .modinfo")
        elif vermagic.split()[0] != args.kernelrelease:
            err(name, f"vermagic '{vermagic.split()[0]}' != kernel '{args.kernelrelease}'")

        lic = (info.get("license") or [None])[0]
        if lic is None:
            prefixed = [k for k in info if k.endswith(".license")]
            if prefixed:
                err(name, f"license only present as '{prefixed[0]}': compiled WITHOUT -DMODULE "
                          "(built-in style) then linked as .ko; rebuild via Kbuild obj-m")
            else:
                err(name, "no MODULE_LICENSE: kernel treats it as proprietary, "
                          "every EXPORT_SYMBOL_GPL lookup fails with -ENOENT")
        elif lic not in GPL_COMPATIBLE:
            warn(name, f"non-GPL license {lic!r}")
        gpl_ok = lic in GPL_COMPATIBLE
        imports = set(info.get("import_ns", []))

        for dep in filter(None, (info.get("depends") or [""])[0].split(",")):
            if modname(dep) not in mods:
                err(name, f"depends on {dep}.ko, which is not in this load set")

        for sym, bind, shndx in elf.symbols():
            if shndx != SHN_UNDEF or bind != STB_GLOBAL or sym.startswith("__kcfi_typeid_"):
                continue
            if sym in ("init_module", "cleanup_module"):
                err(name, f"{sym} is UNDEFINED: not a normal Kbuild obj-m output (built without -DMODULE?)")
                continue
            e = exports.get(sym)
            if e is None:
                err(name, f"unresolved symbol {sym} (not exported by vmlinux or any module given)")
                continue
            provider, gpl_only, ns = e
            if provider != "vmlinux" and provider not in mods:
                err(name, f"{sym} comes from {provider}.ko, which is not in this load set")
            if gpl_only and not gpl_ok:
                err(name, f"{sym} is EXPORT_SYMBOL_GPL but license is {lic!r}")
            if ns and ns not in imports:
                err(name, f"{sym} is in namespace {ns} but module lacks MODULE_IMPORT_NS({ns})")

    for line in warnings + errors:
        print(line)
    print(f"\n{len(mods)} modules, {len(errors)} errors, {len(warnings)} warnings")
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
