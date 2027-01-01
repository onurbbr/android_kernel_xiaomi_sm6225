# unicode-fix

`utf8byte()` walks a character's canonical decomposition by moving the cursor
to the decomposition string. A decomposition can be empty — a zero-width
space — and then the cursor lands on the terminating NUL and the next
`utf8clen()` reads past it. The fix tests the decomposition for emptiness
before moving anything.

- Upstream: WildKernels/kernel_patches, `common/unicode_bypass_fix_6.1+.patch`,
  commit ea31ce95ddeaaab38862b07ba021cdb412e127e0 (unchanged since
  70c394f16d82).
- Licence: GPL-2.0.
- Porting change: the patch is rebased onto the 6.18.39 `utf8-norm.c`, whose
  age table moved to `u8c->um->tables->utf8agetab[]`. The upstream `//`
  comments were rewritten in kernel style. Behaviour is unchanged.

Configuration is not touched; `CONFIG_UNICODE=y` is already in
`gki_defconfig` and the fragment only restates it.
