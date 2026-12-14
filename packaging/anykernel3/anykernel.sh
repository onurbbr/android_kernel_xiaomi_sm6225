### AnyKernel3 Ramdisk Mod Script
## tapas / topaz (SM6225) — tapas kernel

### AnyKernel setup
properties() { '
kernel.string=tapas by onurbbr
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=tapas
device.name2=topaz
device.name3=
device.name4=
device.name5=
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
## boot attributes (unused since boot uses split_boot + flash_boot, kept minimal)
boot_attributes() {
  true;
}

# Target partition 1: boot (hdr v4, no ramdisk)
BLOCK=boot;
IS_SLOT_DEVICE=1;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# Import functions/variables and setup patching
. tools/ak3-core.sh;

### Pre-flight safety checks BEFORE touching any partition
ui_print "- Running pre-flight checks (slot $SLOT)..."
[ "$SLOT" ] || abort "Unable to detect active slot! Aborting..."
if [ ! -f "$AKHOME/Image" ] && [ -f "$AKHOME/boot-files/Image" ]; then
  mv -f "$AKHOME/boot-files/Image" "$AKHOME/Image"
fi
[ -f "$AKHOME/Image" ] || abort "Missing kernel Image in AnyKernel3 package!"
[ -f "$AKHOME/stage1_modules.tar.gz" ] || abort "Missing stage1_modules.tar.gz!"
VDLKM_IMG="$AKHOME/vdlkm_tapas.img"
[ -f "$VDLKM_IMG" ] || abort "Missing vdlkm_tapas.img!"

case "$SLOT" in
  _a) SLOT_NUM=0 ;;
  _b) SLOT_NUM=1 ;;
  *) abort "Unsupported slot suffix: $SLOT" ;;
esac

# Resolve vendor_boot target check
VB_DEV=""
for cand in "/dev/block/by-name/vendor_boot$SLOT" "/dev/block/bootdevice/by-name/vendor_boot$SLOT"; do
  if [ -e "$cand" ]; then
    VB_DEV="$cand"
    break
  fi
done
[ -n "$VB_DEV" ] || abort "Cannot find vendor_boot$SLOT block device!"

SUPER_DEV=""
for cand in /dev/block/by-name/super /dev/block/bootdevice/by-name/super; do
  if [ -e "$cand" ]; then
    SUPER_DEV="$cand"
    break
  fi
done
SUPER_REAL=""
[ -n "$SUPER_DEV" ] && SUPER_REAL=$(readlink -f "$SUPER_DEV" 2>/dev/null || echo "$SUPER_DEV")

LPTOOLS=$(command -v lptools 2>/dev/null || echo "$BIN/lptools_static")
[ -x "$LPTOOLS" ] || LPTOOLS="$BIN/lptools_static"

umount_vdlkm_mounts() {
  local d r mp
  d="$1"
  r="$2"
  for mp in /vendor_dlkm /mnt/vendor/vendor_dlkm /vendor/lib/modules $(awk -v dev="$d" -v real="$r" '$1==dev || $1==real {print $2}' /proc/mounts 2>/dev/null); do
    if mount | grep -q " $mp "; then
      umount "$mp" 2>/dev/null || umount -l "$mp" 2>/dev/null || true
    fi
  done
}

# Ensure vendor_dlkm$SLOT mapper exists (map via lptools if needed)
VDLKM_NAME="vendor_dlkm$SLOT"
VDLKM_DEV="/dev/block/mapper/$VDLKM_NAME"
if [ ! -e "$VDLKM_DEV" ] && [ -x "$LPTOOLS" ]; then
  ui_print "  Mapping $VDLKM_NAME..."
  "$LPTOOLS" map "$VDLKM_NAME" >/dev/null 2>&1 || true
fi
[ -e "$VDLKM_DEV" ] || abort "Cannot find $VDLKM_DEV!"
VDLKM_REAL=$(readlink -f "$VDLKM_DEV" 2>/dev/null || echo "$VDLKM_DEV")

VDLKM_IMG_BYTES=$(wc -c < "$VDLKM_IMG")
VDLKM_PART_BYTES=$(blockdev --getsize64 "$VDLKM_DEV" 2>/dev/null || echo 0)
if [ "$VDLKM_PART_BYTES" -lt "$VDLKM_IMG_BYTES" ] && [ -x "$LPTOOLS" ]; then
  ui_print "  Resizing $VDLKM_NAME ($VDLKM_PART_BYTES B -> $VDLKM_IMG_BYTES B)..."
  umount_vdlkm_mounts "$VDLKM_DEV" "$VDLKM_REAL"
  [ -n "$SUPER_DEV" ] && blockdev --setrw "$SUPER_DEV" 2>/dev/null || true
  [ -n "$SUPER_REAL" ] && blockdev --setrw "$SUPER_REAL" 2>/dev/null || true
  "$LPTOOLS" unmap "$VDLKM_NAME" >/dev/null 2>&1 || true
  "$LPTOOLS" resize "$VDLKM_NAME" "$VDLKM_IMG_BYTES" >/dev/null 2>&1 || true
  "$LPTOOLS" map "$VDLKM_NAME" >/dev/null 2>&1 || true
  VDLKM_REAL=$(readlink -f "$VDLKM_DEV" 2>/dev/null || echo "$VDLKM_DEV")
  VDLKM_PART_BYTES=$(blockdev --getsize64 "$VDLKM_DEV" 2>/dev/null || echo 0)
fi
ui_print "  $VDLKM_NAME size: $VDLKM_PART_BYTES bytes (image: $VDLKM_IMG_BYTES bytes)"
if [ "$VDLKM_PART_BYTES" -lt "$VDLKM_IMG_BYTES" ]; then
  abort "$VDLKM_NAME partition ($VDLKM_PART_BYTES B) is smaller than vdlkm_tapas.img ($VDLKM_IMG_BYTES B)!"
fi

### Step A: Flash kernel Image into boot$SLOT (preserves target cmdline/header)
ui_print "- Step A: Flashing kernel Image to boot$SLOT..."
split_boot;
flash_boot;
rm -f "$AKHOME/Image";

### Step B: Swap Stage 1 lib/modules/* in-place inside vendor_boot$SLOT
vendor_boot_attributes() {
  true;
}
BLOCK=vendor_boot;
IS_SLOT_DEVICE=1;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
reset_ak;

ui_print "- Step B: Swapping Stage 1 modules in vendor_boot$SLOT..."
dump_boot;

MOD_SWAPPED=0
if [ -d "$VENDORRD" ]; then
  for vdir in "$VENDORRD"/*; do
    if [ -d "$vdir/lib/modules" ]; then
      ui_print "  Updating $(basename "$vdir")/lib/modules in-place..."
      rm -rf "$vdir/lib/modules"/*
      tar -xzf "$AKHOME/stage1_modules.tar.gz" -C "$vdir/lib/modules" || abort "Failed extracting stage1_modules.tar.gz!"
      set_perm_recursive 0 0 755 644 "$vdir/lib/modules"
      MOD_SWAPPED=$((MOD_SWAPPED + 1))
    fi
  done
fi
[ "$MOD_SWAPPED" -gt 0 ] || abort "No lib/modules directory found inside vendor_boot$SLOT ramdisk!"
write_boot;

### Step C: Flash unpadded vdlkm_tapas.img to vendor_dlkm$SLOT + SHA256 verification
ui_print "- Step C: Flashing vdlkm_tapas.img to $VDLKM_NAME..."
VDLKM_REAL=$(readlink -f "$VDLKM_DEV" 2>/dev/null || echo "$VDLKM_DEV")
umount_vdlkm_mounts "$VDLKM_DEV" "$VDLKM_REAL"

EXP_SHA=$(sha256sum "$VDLKM_IMG" | awk '{print $1}')
DIRECT_OK=0

# Try direct dm-mapper write after setting RW on both symlink and underlying dm node
blockdev --setrw "$VDLKM_DEV" 2>/dev/null || true
blockdev --setrw "$VDLKM_REAL" 2>/dev/null || true
if dd if="$VDLKM_IMG" of="$VDLKM_DEV" bs=4096 conv=fsync 2>/tmp/ak3_vdlkm_dd.log; then
  sync
  GOT_SHA=$(head -c "$VDLKM_IMG_BYTES" "$VDLKM_DEV" | sha256sum | awk '{print $1}')
  if [ "$GOT_SHA" = "$EXP_SHA" ]; then
    DIRECT_OK=1
    ui_print "  Direct $VDLKM_NAME flash verified (sha256: $GOT_SHA)"
  fi
fi

# Fallback: OrangeFox/super extent write for readonly dm-linear vendor_dlkm
if [ "$DIRECT_OK" != "1" ]; then
  ui_print "  Mapper is readonly; writing $VDLKM_NAME extents directly to super..."
  [ -n "$SUPER_DEV" ] || abort "Cannot find super block device!"
  [ -x "$LPTOOLS" ] || abort "lptools_static not found for readonly $VDLKM_NAME!"
  blockdev --setrw "$SUPER_DEV" 2>/dev/null || true
  [ -n "$SUPER_REAL" ] && blockdev --setrw "$SUPER_REAL" 2>/dev/null || true

  # Parse Android LibLP metadata directly from super (no lpdump/lpdumpd needed)
  LP_BIN=/tmp/ak3_lpmeta.bin
  dd if="$SUPER_DEV" bs=4096 skip=1 count=1 of="$LP_BIN" 2>/dev/null || abort "Failed reading super geometry!"
  GMAGIC=$(od -An -tu4 -j 0 -N 4 "$LP_BIN" | awk '{print $1}')
  [ "$GMAGIC" = "1634485351" ] || abort "Invalid super LibLP geometry magic: $GMAGIC"
  MMAX=$(od -An -tu4 -j 40 -N 4 "$LP_BIN" | awk '{print $1}')
  SLOTS=$(od -An -tu4 -j 44 -N 4 "$LP_BIN" | awk '{print $1}')
  LP_BLOCKS=$(( (8192 + SLOTS * MMAX + 4095) / 4096 ))
  dd if="$SUPER_DEV" bs=4096 skip=1 count="$LP_BLOCKS" of="$LP_BIN" 2>/dev/null || abort "Failed reading super metadata!"

  EXTENTS=""
  TRY_SLOTS="$SLOT_NUM"
  s=0
  while [ "$s" -lt "$SLOTS" ]; do
    [ "$s" = "$SLOT_NUM" ] || TRY_SLOTS="$TRY_SLOTS $s"
    s=$((s + 1))
  done

  for try_s in $TRY_SLOTS; do
    BASE=$((8192 + try_s * MMAX))
    MAGIC=$(od -An -tu4 -j "$BASE" -N 4 "$LP_BIN" | awk '{print $1}')
    [ "$MAGIC" = "1095520304" ] || continue
    HDRSZ=$(od -An -tu4 -j $((BASE + 8)) -N 4 "$LP_BIN" | awk '{print $1}')
    POFF=$(od -An -tu4 -j $((BASE + 80)) -N 4 "$LP_BIN" | awk '{print $1}')
    PCNT=$(od -An -tu4 -j $((BASE + 84)) -N 4 "$LP_BIN" | awk '{print $1}')
    PSZ=$(od -An -tu4 -j $((BASE + 88)) -N 4 "$LP_BIN" | awk '{print $1}')
    EOFF=$(od -An -tu4 -j $((BASE + 92)) -N 4 "$LP_BIN" | awk '{print $1}')
    ESZ=$(od -An -tu4 -j $((BASE + 100)) -N 4 "$LP_BIN" | awk '{print $1}')
    TBASE=$((BASE + HDRSZ))
    i=0
    while [ "$i" -lt "$PCNT" ]; do
      O=$((TBASE + POFF + i * PSZ))
      PNAME=$(dd if="$LP_BIN" bs=1 skip="$O" count=36 2>/dev/null | tr -d '\000')
      if [ "$PNAME" = "$VDLKM_NAME" ]; then
        FEXT=$(od -An -tu4 -j $((O + 40)) -N 4 "$LP_BIN" | awk '{print $1}')
        NEXT=$(od -An -tu4 -j $((O + 44)) -N 4 "$LP_BIN" | awk '{print $1}')
        if [ "$NEXT" -gt 0 ]; then
          j=0
          while [ "$j" -lt "$NEXT" ]; do
            EO=$((TBASE + EOFF + (FEXT + j) * ESZ))
            set -- $(od -An -tu4 -j "$EO" -N 24 "$LP_BIN")
            NSEC=$(($1 + $2 * 4294967296))
            TTYPE=$3
            TDATA=$(($4 + $5 * 4294967296))
            [ "$TTYPE" = "0" ] || abort "Non-linear extent type ($TTYPE) in $VDLKM_NAME!"
            EXTENTS="$EXTENTS $TDATA:$NSEC"
            j=$((j + 1))
          done
          break 2
        fi
      fi
      i=$((i + 1))
    done
  done
  rm -f "$LP_BIN"
  [ -n "$EXTENTS" ] || abort "Could not locate $VDLKM_NAME extents in super metadata!"

  "$LPTOOLS" unmap "$VDLKM_NAME" >/dev/null 2>&1 || true
  IMG_BLK_OFF=0
  REM_BYTES=$VDLKM_IMG_BYTES
  for ext in $EXTENTS; do
    [ "$REM_BYTES" -le 0 ] && break
    START_SEC=${ext%%:*}
    LEN_SEC=${ext##*:}
    [ $((START_SEC % 8)) -eq 0 ] || abort "Unaligned super extent sector: $START_SEC"
    [ $((LEN_SEC % 8)) -eq 0 ] || abort "Unaligned super extent len: $LEN_SEC"
    SEEK_4K=$((START_SEC / 8))
    EXT_4K=$((LEN_SEC / 8))
    NEED_4K=$(((REM_BYTES + 4095) / 4096))
    WRITE_4K=$EXT_4K
    [ "$NEED_4K" -lt "$WRITE_4K" ] && WRITE_4K=$NEED_4K
    ui_print "  dd 4K skip=$IMG_BLK_OFF seek=$SEEK_4K count=$WRITE_4K -> super"
    dd if="$VDLKM_IMG" of="$SUPER_DEV" bs=4096 skip="$IMG_BLK_OFF" seek="$SEEK_4K" count="$WRITE_4K" conv=fsync 2>/tmp/ak3_super_dd.log || {
      DD_ERR=$(cat /tmp/ak3_super_dd.log 2>/dev/null)
      abort "dd to super failed ($DD_ERR). Flash the image with fastboot instead: fastboot flash $VDLKM_NAME vdlkm_tapas.img"
    }
    IMG_BLK_OFF=$((IMG_BLK_OFF + WRITE_4K))
    REM_BYTES=$((REM_BYTES - WRITE_4K * 4096))
  done
  sync
  [ "$REM_BYTES" -le 0 ] || abort "Ran out of $VDLKM_NAME extents before EOF!"
  "$LPTOOLS" map "$VDLKM_NAME" || abort "lptools map $VDLKM_NAME failed!"
  [ -e "$VDLKM_DEV" ] || abort "$VDLKM_DEV missing after lptools map!"
  GOT_SHA=$(head -c "$VDLKM_IMG_BYTES" "$VDLKM_DEV" | sha256sum | awk '{print $1}')
  ui_print "  $VDLKM_NAME readback sha256: $GOT_SHA"
  [ "$GOT_SHA" = "$EXP_SHA" ] || abort "$VDLKM_NAME SHA256 mismatch! expected $EXP_SHA got $GOT_SHA"
fi

### Step D: disable vbmeta verity/verification so the modified boot/vendor_dlkm boots
# Byte 123 of the vbmeta header holds the AVB flags; 0x03 disables both verity
# and verification. A device that boots a patched vendor_dlkm needs it.
VBM_DEV=""
for cand in "/dev/block/by-name/vbmeta$SLOT" "/dev/block/bootdevice/by-name/vbmeta$SLOT"; do
  [ -e "$cand" ] && { VBM_DEV="$cand"; break; }
done
if [ -n "$VBM_DEV" ]; then
  VBM_BLK=/tmp/ak3_vbmeta.blk
  if dd if="$VBM_DEV" of="$VBM_BLK" bs=4096 count=1 2>/dev/null; then
    VBM_MAGIC=$(dd if="$VBM_BLK" bs=1 count=4 2>/dev/null)
    VBM_FLAGS=$(od -An -tx1 -j 123 -N 1 "$VBM_BLK" | tr -d ' \n')
    if [ "$VBM_MAGIC" = "AVB0" ] && [ "$VBM_FLAGS" != "03" ]; then
      ui_print "- Step D: disabling AVB verity/verification on vbmeta$SLOT (flags $VBM_FLAGS -> 03)..."
      blockdev --setrw "$VBM_DEV" 2>/dev/null || true
      printf '\003' | dd of="$VBM_DEV" bs=1 seek=123 count=1 conv=notrunc 2>/dev/null \
        || ui_print "  ! could not write the vbmeta flags; the device may need a format"
      dd if="$VBM_DEV" of="$VBM_BLK" bs=4096 count=1 2>/dev/null
      VBM_NEW=$(od -An -tx1 -j 123 -N 1 "$VBM_BLK" | tr -d ' \n')
      if [ "$VBM_NEW" = "03" ]; then
        ui_print "  vbmeta$SLOT flags now 0x$VBM_NEW"
      else
        ui_print "  ! vbmeta$SLOT flags still 0x$VBM_NEW"
      fi
      sync
    elif [ "$VBM_MAGIC" = "AVB0" ]; then
      ui_print "- Step D: vbmeta$SLOT AVB flags already disabled (0x03)"
    else
      ui_print "- Step D: vbmeta$SLOT has no AVB header, left alone"
    fi
  fi
  rm -f "$VBM_BLK"
fi

ui_print "- tapas Universal AnyKernel3 install complete!"
