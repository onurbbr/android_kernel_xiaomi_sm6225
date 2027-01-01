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

# Ensure vendor_dlkm$SLOT mapper exists and reflects current super metadata
VDLKM_NAME="vendor_dlkm$SLOT"
VDLKM_DEV="/dev/block/mapper/$VDLKM_NAME"
VDLKM_REAL=$(readlink -f "$VDLKM_DEV" 2>/dev/null || echo "$VDLKM_DEV")
umount_vdlkm_mounts "$VDLKM_DEV" "$VDLKM_REAL"
if [ -x "$LPTOOLS" ]; then
  ui_print "  Refreshing $VDLKM_NAME mapping..."
  "$LPTOOLS" unmap "$VDLKM_NAME" >/dev/null 2>&1 || true
  "$LPTOOLS" map "$VDLKM_NAME" >/dev/null 2>&1 || true
fi
VDLKM_REAL=$(readlink -f "$VDLKM_DEV" 2>/dev/null || echo "$VDLKM_DEV")

### Pre-flash Backup: Save current boot/modules/vbmeta (+ recovery if bundled) as a flashable zip
backup_current_kernel() {
  local cand real_cand is_persistent probe_dir free_kb zip_bin ts bdir stage rec_present
  local bk_zip_name bk_tar_name tmp_out final_out rec_a_sha rec_b_sha rec_b_gz

  bk_run() {
    local cmd="$1"
    shift
    if command -v "$cmd" >/dev/null 2>&1; then
      "$cmd" "$@"
    elif [ -x "$BIN/busybox" ]; then
      "$BIN/busybox" "$cmd" "$@"
    else
      return 127
    fi
  }

  zip_bin=""
  for z in "$(command -v zip 2>/dev/null)" /sbin/zip /system/bin/zip /vendor/bin/zip /tmp/bin/zip; do
    if [ -n "$z" ] && [ -x "$z" ]; then
      zip_bin="$z"
      break
    fi
  done

  bdir=""
  for cand in /sdcard /data/media/0 /external_sd /usb_otg; do
    [ -e "$cand" ] || continue
    real_cand=$(readlink -f "$cand" 2>/dev/null || echo "$cand")
    is_persistent=0
    case "$real_cand" in
      /data|/data/*)
        awk '$2=="/data" && $3!="tmpfs" && $3!="ramfs" && $3!="rootfs"{found=1} END{exit !found}' /proc/mounts 2>/dev/null && is_persistent=1
        ;;
      /sdcard*|/external_sd*|/usb_otg*|/storage/*)
        awk -v p="$real_cand" '($2==p || index(p, $2 "/")==1) && $2!="/" && $3!="tmpfs" && $3!="ramfs" && $3!="rootfs"{found=1} END{exit !found}' /proc/mounts 2>/dev/null && is_persistent=1
        ;;
    esac
    [ "$is_persistent" = "1" ] || continue

    probe_dir="$real_cand/Tapas_Backup"
    if mkdir -p "$probe_dir" 2>/dev/null && touch "$probe_dir/.rw_probe" 2>/dev/null; then
      rm -f "$probe_dir/.rw_probe"
      free_kb=$(bk_run df -Pk "$probe_dir" 2>/dev/null | awk 'NR>1{val=$(NF-2)} END{print val+0}')
      if [ "${free_kb:-0}" -gt 0 ] && [ "$free_kb" -lt 409600 ]; then
        continue
      fi
      bdir="$probe_dir"
      break
    fi
  done

  if [ -z "$bdir" ]; then
    ui_print "! Warning: Internal storage not mounted/decrypted (or <400MB free) — skipping auto-backup."
    return 0
  fi

  [ -x "$BIN/restore-update-binary" ] || {
    ui_print "! Warning: restore-update-binary missing — skipping auto-backup."
    return 0
  }

  ts=$(bk_run date +%Y%m%d-%H%M%S 2>/dev/null || echo "backup")
  stage="$bdir/.staging_$$"
  rm -rf "$stage"
  mkdir -p "$stage/images" "$stage/tools" "$stage/META-INF/com/google/android" || {
    ui_print "! Warning: Could not create backup staging dir — skipping auto-backup."
    return 0
  }

  dump_backup_part() {
    local part="$1" suffix="$2" dev="$3" out_gz="$4" reuse_gz="$5"
    local real_dev sz got_sz rsha
    real_dev=$(readlink -f "$dev" 2>/dev/null || echo "$dev")
    [ -e "$real_dev" ] || return 1
    sz=$(bk_run blockdev --getsize64 "$real_dev" 2>/dev/null || bk_run wc -c < "$real_dev" 2>/dev/null | awk '{print $1}' || echo 0)
    [ "${sz:-0}" -gt 0 ] || return 1

    if [ -n "$reuse_gz" ] && [ -f "$stage/images/$reuse_gz" ]; then
      rsha=$(bk_run gzip -dc "$stage/images/$reuse_gz" | bk_run sha256sum | awk '{print $1}')
      printf '%s|%s|%s|%s|%s\n' "$part" "$suffix" "$sz" "$rsha" "$reuse_gz" >> "$stage/backup.manifest"
      return 0
    fi

    ui_print "  Backing up ${part}${suffix}..."
    dd if="$real_dev" bs=1048576 2>/dev/null | bk_run gzip -1 > "$stage/images/$out_gz" || return 1
    got_sz=$(bk_run gzip -dc "$stage/images/$out_gz" | bk_run wc -c | awk '{print $1}')
    [ "$got_sz" = "$sz" ] || return 1
    rsha=$(bk_run gzip -dc "$stage/images/$out_gz" | bk_run sha256sum | awk '{print $1}')
    [ -n "$rsha" ] || return 1
    printf '%s|%s|%s|%s|%s\n' "$part" "$suffix" "$sz" "$rsha" "$out_gz" >> "$stage/backup.manifest"
    return 0
  }

  ui_print "- Backing up current kernel partitions to $bdir..."
  : > "$stage/backup.manifest"

  BOOT_DEV=""
  for cand in "/dev/block/by-name/boot$SLOT" "/dev/block/bootdevice/by-name/boot$SLOT"; do
    [ -e "$cand" ] && BOOT_DEV="$cand" && break
  done
  if [ -z "$BOOT_DEV" ] || ! dump_backup_part boot "$SLOT" "$BOOT_DEV" "boot${SLOT}.img.gz" ""; then
    ui_print "! Warning: boot$SLOT backup failed — skipping auto-backup."
    rm -rf "$stage"
    return 0
  fi

  if ! dump_backup_part vendor_boot "$SLOT" "$VB_DEV" "vendor_boot${SLOT}.img.gz" ""; then
    ui_print "! Warning: vendor_boot$SLOT backup failed — skipping auto-backup."
    rm -rf "$stage"
    return 0
  fi

  if [ -e "$VDLKM_DEV" ]; then
    if ! dump_backup_part vendor_dlkm "$SLOT" "$VDLKM_DEV" "vendor_dlkm${SLOT}.img.gz" ""; then
      ui_print "! Warning: vendor_dlkm$SLOT backup failed — skipping auto-backup."
      rm -rf "$stage"
      return 0
    fi
  fi

  for vpart in "vbmeta" "vbmeta_system"; do
    vdev=""
    for cand in "/dev/block/by-name/${vpart}${SLOT}" "/dev/block/bootdevice/by-name/${vpart}${SLOT}"; do
      [ -e "$cand" ] && vdev="$cand" && break
    done
    [ -n "$vdev" ] && dump_backup_part "$vpart" "$SLOT" "$vdev" "${vpart}${SLOT}.img.gz" "" || true
  done

  rec_present=0
  if [ -f "$AKHOME/recovery.img" ]; then
    rec_present=1
    rec_a_dev=""
    rec_b_dev=""
    for cand in "/dev/block/by-name/recovery_a" "/dev/block/bootdevice/by-name/recovery_a"; do
      [ -e "$cand" ] && rec_a_dev="$cand" && break
    done
    for cand in "/dev/block/by-name/recovery_b" "/dev/block/bootdevice/by-name/recovery_b"; do
      [ -e "$cand" ] && rec_b_dev="$cand" && break
    done
    if [ -n "$rec_a_dev" ] && dump_backup_part recovery _a "$rec_a_dev" "recovery_a.img.gz" ""; then
      if [ -n "$rec_b_dev" ]; then
        rec_a_sha=$(bk_run gzip -dc "$stage/images/recovery_a.img.gz" | bk_run sha256sum | awk '{print $1}')
        rec_b_sha=$(dd if="$(readlink -f "$rec_b_dev")" bs=1048576 2>/dev/null | bk_run sha256sum | awk '{print $1}')
        if [ "$rec_a_sha" = "$rec_b_sha" ]; then
          rec_b_gz="recovery_a.img.gz"
          ui_print "  recovery_b matches recovery_a (deduplicated)"
          dump_backup_part recovery _b "$rec_b_dev" "recovery_b.img.gz" "$rec_b_gz" || true
        else
          dump_backup_part recovery _b "$rec_b_dev" "recovery_b.img.gz" "" || true
        fi
      fi
    elif [ -n "$rec_b_dev" ]; then
      dump_backup_part recovery _b "$rec_b_dev" "recovery_b.img.gz" "" || true
    fi
  fi

  cat > "$stage/backup.meta" <<EOF
BACKUP_SLOT=$SLOT
CREATED=$ts
INCLUDES_RECOVERY=$rec_present
EOF

  cp -f "$BIN/restore-update-binary" "$stage/META-INF/com/google/android/update-binary"
  chmod 755 "$stage/META-INF/com/google/android/update-binary"
  cp -f "$AKHOME/META-INF/com/google/android/updater-script" "$stage/META-INF/com/google/android/updater-script"
  cp -f "$BIN/busybox" "$stage/tools/busybox"
  chmod 755 "$stage/tools/busybox"
  [ -x "$LPTOOLS" ] && cp -f "$LPTOOLS" "$stage/tools/lptools_static" && chmod 755 "$stage/tools/lptools_static"

  if [ -n "$zip_bin" ]; then
    bk_zip_name="Tapas-Backup-${ts}-slot${SLOT#_}.zip"
    tmp_out="$stage/${bk_zip_name}"
    final_out="$bdir/$bk_zip_name"
    (cd "$stage" && "$zip_bin" -0 -r -q "$tmp_out" META-INF tools backup.meta backup.manifest images) || tmp_out=""
    if [ -n "$tmp_out" ] && [ -s "$tmp_out" ] && bk_run unzip -l "$tmp_out" 2>/dev/null | grep -q "backup.manifest"; then
      mv -f "$tmp_out" "$final_out"
      ui_print "  Flashable restore zip saved:"
      ui_print "  $final_out"
      rm -rf "$stage"
      return 0
    fi
  fi

  bk_tar_name="Tapas-Backup-${ts}-slot${SLOT#_}.tar"
  tmp_out="$stage/${bk_tar_name}"
  final_out="$bdir/$bk_tar_name"
  if (cd "$stage" && tar -cf "$tmp_out" META-INF tools backup.meta backup.manifest images 2>/dev/null) && [ -s "$tmp_out" ]; then
    mv -f "$tmp_out" "$final_out"
    ui_print "  Notice: no 'zip' binary in this recovery; saved tar backup at:"
    ui_print "  $final_out"
  else
    ui_print "! Warning: Failed writing backup archive — continuing flash."
  fi
  rm -rf "$stage"
}

backup_current_kernel

VDLKM_IMG_BYTES=$(wc -c < "$VDLKM_IMG")
VDLKM_PART_BYTES=0
[ -e "$VDLKM_DEV" ] && VDLKM_PART_BYTES=$(blockdev --getsize64 "$VDLKM_DEV" 2>/dev/null || echo 0)
if [ "$VDLKM_PART_BYTES" -lt "$VDLKM_IMG_BYTES" ] && [ -x "$LPTOOLS" ]; then
  ui_print "  Resizing $VDLKM_NAME ($VDLKM_PART_BYTES B -> $VDLKM_IMG_BYTES B)..."
  umount_vdlkm_mounts "$VDLKM_DEV" "$VDLKM_REAL"
  [ -n "$SUPER_DEV" ] && blockdev --setrw "$SUPER_DEV" 2>/dev/null || true
  [ -n "$SUPER_REAL" ] && blockdev --setrw "$SUPER_REAL" 2>/dev/null || true
  "$LPTOOLS" unmap "$VDLKM_NAME" >/dev/null 2>&1 || true
  if ! "$LPTOOLS" resize "$VDLKM_NAME" "$VDLKM_IMG_BYTES" >/dev/null 2>&1; then
    "$LPTOOLS" create "$VDLKM_NAME" "$VDLKM_IMG_BYTES" >/dev/null 2>&1 || true
  fi
  "$LPTOOLS" map "$VDLKM_NAME" >/dev/null 2>&1 || true
  VDLKM_REAL=$(readlink -f "$VDLKM_DEV" 2>/dev/null || echo "$VDLKM_DEV")
  [ -e "$VDLKM_DEV" ] && VDLKM_PART_BYTES=$(blockdev --getsize64 "$VDLKM_DEV" 2>/dev/null || echo 0)
fi
[ -e "$VDLKM_DEV" ] || abort "Cannot find $VDLKM_DEV!"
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
if grep -q 'fmt=\[lz4_lg\]' "$SPLITIMG/infotmp" 2>/dev/null; then
  ui_print "  Converting vendor_boot$SLOT ramdisk compression lz4_lg -> lz4_legacy..."
  repack_ramdisk;
  for rd in "$AKHOME"/*-new.cpio; do
    [ -f "$rd" ] || continue
    if "$BIN/magiskboot" decompress "$rd" "$rd.raw" 2>/dev/null && [ -s "$rd.raw" ]; then
      mv -f "$rd.raw" "$rd"
    fi
    "$BIN/magiskboot" compress=lz4_legacy "$rd" "$rd.lz4" || abort "Failed lz4_legacy compress on $(basename "$rd")!"
    mv -f "$rd.lz4" "$rd"
  done
  RAMDISK_COMPRESSION=none;
  flash_boot;
else
  write_boot;
fi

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

### Step D: Ensure vbmeta$SLOT and vbmeta_system$SLOT have AVB verity & verification disabled (flags=0x03)
for VBM_PART in "vbmeta$SLOT" "vbmeta_system$SLOT"; do
  VBM_DEV=""
  for cand in "/dev/block/by-name/$VBM_PART" "/dev/block/bootdevice/by-name/$VBM_PART"; do
    if [ -e "$cand" ]; then
      VBM_DEV="$cand"
      break
    fi
  done
  if [ -n "$VBM_DEV" ]; then
    VBM_BLK=/tmp/ak3_vbmeta.blk
    if dd if="$VBM_DEV" of="$VBM_BLK" bs=4096 count=1 2>/dev/null; then
      VBM_MAGIC=$(dd if="$VBM_BLK" bs=1 count=4 2>/dev/null)
      VBM_FLAGS=$(od -An -tx1 -j 123 -N 1 "$VBM_BLK" | tr -d ' \n')
      if [ "$VBM_MAGIC" = "AVB0" ] && [ "$VBM_FLAGS" != "03" ]; then
        ui_print "- Step D: Disabling AVB verity/verification flags on $VBM_PART ($VBM_FLAGS -> 03)..."
        blockdev --setrw "$VBM_DEV" 2>/dev/null || true
        printf '\003' | dd of="$VBM_BLK" bs=1 seek=123 count=1 conv=notrunc 2>/dev/null
        if dd if="$VBM_BLK" of="$VBM_DEV" bs=4096 count=1 conv=fsync 2>/dev/null; then
          sync
          ui_print "  $VBM_PART AVB flags updated to 0x03"
        else
          ui_print "  Warning: could not update $VBM_PART (if rebooting fails, flash vbmeta with --disable-verity --disable-verification)"
        fi
      elif [ "$VBM_MAGIC" = "AVB0" ]; then
        ui_print "- Step D: $VBM_PART AVB flags already disabled (0x03)"
      fi
    fi
    rm -f "$VBM_BLK"
  fi
done

ui_print "- tapas Universal AnyKernel3 install complete!"
