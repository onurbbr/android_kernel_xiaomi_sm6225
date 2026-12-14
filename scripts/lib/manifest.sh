#!/usr/bin/env bash
# The single reader of patches/features/series.
#
# Sourced, not executed:
#   . scripts/lib/manifest.sh
#
# Callers:
#   fetch-sources.sh   manifest_validate, groups_for, state_write
#   build.sh           groups_for, state_read_ok, state_field
#   check-patches.sh   manifest_validate, groups_for
#
# Keeping the series parsing in one place is what stops the patch order and
# the fragment order from drifting apart.
#
# A build is described by two independent choices:
#   --root      kernelsu-next | none      which root implementation
#   --features  susfs,bbg,... | all | none  which optional groups
# The series file says which group belongs to which choice, so adding a
# feature is one line there and nothing else.

MANIFEST_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MANIFEST_SERIES="$MANIFEST_ROOT/patches/features/series"

# The value of --root and the group it resolves to for a selection.
#
# kernelsu-next is two trees of the same driver. The plain one is upstream
# KernelSU-Next; the fork adds the kernel-side SUSFS glue, which SUSFS patches
# itself into. So the fork is only used when susfs is among the features: a
# build that does not hide anything must not carry the hiding code.
manifest_root_group() {
  case "${1:-}" in
    kernelsu-next)
      case " $(features_normalize "${2:-none}") " in
        *" susfs "*) echo kernelsu-susfs ;;
        *)           echo kernelsu ;;
      esac ;;
    none) echo "" ;;
    *) echo "manifest: --root must be kernelsu-next or none (got '$1')" >&2; return 2 ;;
  esac
}

# manifest_root_valid <root>
# Only the name is checked; the group it resolves to needs the features too.
manifest_root_valid() {
  case "${1:-}" in
    kernelsu-next|none) return 0 ;;
    *) echo "manifest: --root must be kernelsu-next or none (got '$1')" >&2; return 2 ;;
  esac
}

manifest_root_names() { echo "kernelsu-next none"; }

# series_entries [always|root|feature|all]
# Print "<kind> <name>" in file order; comments and blank lines dropped.
series_entries() {
  _kind="${1:-all}"
  [ -f "$MANIFEST_SERIES" ] || {
    echo "manifest: $MANIFEST_SERIES is missing" >&2
    return 1
  }
  awk -v want="$_kind" '
    /^[[:space:]]*(#|$)/ { next }
    {
      kind = $1; name = $2
      if (want != "all" && kind != want) next
      print kind, name
    }
  ' "$MANIFEST_SERIES"
}

# manifest_validate
# Refuse a series that cannot be honoured: a typo in a name would otherwise
# drop a whole group from the kernel without a word from any consumer.
manifest_validate() {
  [ -f "$MANIFEST_SERIES" ] || {
    echo "manifest: $MANIFEST_SERIES is missing" >&2
    return 1
  }
  _bad=0
  _seen=" "
  while read -r _kind _name _rest; do
    case "$_kind" in ''|'#'*) continue ;; esac
    if [ -z "${_name:-}" ] || [ -n "${_rest:-}" ]; then
      echo "manifest: '$_kind $_name $_rest' is not '<kind> <name>'" >&2
      _bad=1; continue
    fi
    case "$_kind" in
      always|root|feature) ;;
      *) echo "manifest: kind '$_kind' in '$_kind $_name' is not always, root or feature" >&2
         _bad=1; continue ;;
    esac
    case "$_seen" in
      *" $_name "*)
        echo "manifest: group '$_name' is listed twice" >&2
        _bad=1; continue ;;
    esac
    _seen="$_seen$_name "
    _dir="$MANIFEST_ROOT/patches/features/$_name"
    if [ ! -d "$_dir" ]; then
      echo "manifest: group '$_name' has no directory ($_dir)" >&2
      _bad=1; continue
    fi
    # A group with no patch, no fragment and no install tree does nothing.
    if ! compgen -G "$_dir/*.patch" >/dev/null && [ ! -f "$_dir/fragment" ] && [ ! -d "$_dir/install" ]; then
      echo "manifest: group '$_name' has no patch, fragment or install tree" >&2
      _bad=1
    fi
  done < "$MANIFEST_SERIES"

  # The two selections that resolve to a root group must both be declared, and
  # no declared root group may be unreachable: a typo would otherwise quietly
  # disable one of them.
  _plain="$(manifest_root_group kernelsu-next none)"
  _susfs="$(manifest_root_group kernelsu-next all)"
  _declared="$(series_root_groups | tr '\n' ' ')"
  for _need in $_plain $_susfs; do
    case " $_declared " in
      *" $_need "*) ;;
      *) echo "manifest: the series does not mark '$_need' as a root group" >&2
         _bad=1 ;;
    esac
  done
  for _d in $_declared; do
    case " $_plain $_susfs " in
      *" $_d "*) ;;
      *) echo "manifest: root group '$_d' is never selected by --root" >&2
         _bad=1 ;;
    esac
  done
  return "$_bad"
}

# series_root_groups
# Every group the series marks as a root implementation.
series_root_groups() {
  series_entries root | awk '{ print $2 }'
}

# feature_names
# The names --features accepts, in series order, one per line.
feature_names() {
  series_entries feature | awk '{ print $2 }'
}

# features_normalize <list>
# "a, b ,,c" -> "a b c", deduplicated and in series order. `all` and `none`
# are resolved here so every consumer sees a plain list of names.
features_normalize() {
  _in="$(printf '%s' "${1:-none}" | tr ',' ' ' | tr '[:upper:]' '[:lower:]')"
  _want_all=0
  _want_none=1
  for _w in $_in; do
    case "$_w" in
      none) ;;
      all) _want_all=1; _want_none=0 ;;
      *) _want_none=0 ;;
    esac
  done
  _out=" "
  for _n in $(feature_names); do
    if [ "$_want_all" = 1 ]; then
      _out="$_out$_n "
      continue
    fi
    for _w in $_in; do
      case "$_w" in
        none|all) continue ;;
        "$_n") _out="$_out$_n "; break ;;
      esac
    done
  done
  # Every word must name a feature, or a typo silently drops it.
  for _w in $_in; do
    case "$_w" in
      none|all) continue ;;
    esac
    case "$_out" in
      *" $_w "*) ;;
      *) echo "manifest: --features has '$_w', which is not one of: $(feature_names | tr '\n' ' ')" >&2
         return 1 ;;
    esac
  done
  [ "$_want_none" = 1 ] && { echo ""; return 0; }
  printf '%s\n' "$_out" | tr -s ' ' '\n' | sed '/^$/d' | tr '\n' ' ' | sed 's/ $//'
  echo
}

# features_validate <root> <features>
# Rules that cross the two choices. Today the only one: SUSFS hides a root
# implementation, so it cannot be asked for when there is none.
features_validate() {
  _root="$1"
  _feats="$(features_normalize "$2")" || return 1
  case " $_feats " in
    *" susfs "*)
      if [ "$_root" = "none" ]; then
        echo "ERROR: --features susfs needs a root implementation." >&2
        echo "       SUSFS hides KernelSU; with --root none there is nothing to hide." >&2
        echo "       Use --root kernelsu-next, or drop susfs from --features." >&2
        return 1
      fi ;;
  esac
  return 0
}

# groups_for <root> <features>
# Print the group names this selection applies, in series order: always,
# then the root group, then the chosen features.
groups_for() {
  _root="$1"
  _feats="$(features_normalize "$2")" || return 1
  _rg="$(manifest_root_group "$_root" "$_feats")" || return 2
  if [ -n "$_rg" ]; then
    case " $(series_root_groups | tr '\n' ' ') " in
      *" $_rg "*) ;;
      *) echo "manifest: --root $_root resolves to group '$_rg', which the series does not mark as root" >&2
         return 2 ;;
    esac
  fi
  series_entries always | awk '{ print $2 }'
  [ -n "$_rg" ] && echo "$_rg"
  for _n in $_feats; do
    # Only groups the series marks as a feature may be selected this way.
    case " $(feature_names | tr '\n' ' ') " in
      *" $_n "*) echo "$_n" ;;
    esac
  done
}

# manifest_pins <root> <features>
# Print the source pins from configs/sources.env that affect this selection:
# the base pins (ACK, soc, techpacks, touch, stock config, Xiaomi) and every
# FEATURE_<GROUP>_* variable of the groups the selection applies. A change to
# any of these pins changes manifest_hash(), so a workspace fetched for an old
# pin is recognised as stale and refreshed by build.sh.
manifest_pins() {
  _mp_root="$1"
  _mp_feats="$(features_normalize "$2")" || return 1
  (
    # shellcheck source=/dev/null
    . "$MANIFEST_ROOT/configs/sources.env"
    _mp_all=
    for _mp_g2 in $(feature_names; series_root_groups); do
      _mp_all="$_mp_all FEATURE_$(printf '%s' "$_mp_g2" | tr 'a-z-' 'A-Z_')_"
    done
    for _mp_v in ACK_REMOTE ACK_REF ACK_COMMIT ACK_VERSION \
                 SOC_REMOTE SOC_COMMIT \
                 TECHPACK_REMOTE TECHPACK_REF TECHPACK_COMMIT \
                 TOUCH_REMOTE TOUCH_COMMIT \
                 STOCK_COMMIT \
                 XIAOMI_REMOTE XIAOMI_COMMIT; do
      printf 'pin %s=%s\n' "$_mp_v" "${!_mp_v:-}"
    done
    for _mp_g in $(groups_for "$_mp_root" "$_mp_feats"); do
      _mp_p="FEATURE_$(printf '%s' "$_mp_g" | tr 'a-z-' 'A-Z_')_"
      for _mp_v in $(compgen -v "$_mp_p" || true); do
        _mp_skip=0
        for _mp_p2 in $_mp_all; do
          [ "$_mp_p2" = "$_mp_p" ] && continue
          # Skip variables that belong to a more specific group whose prefix
          # also starts with this one (kernelsu vs kernelsu-susfs).
          case "$_mp_p2" in
            "$_mp_p"*)
              case "$_mp_v" in
                "$_mp_p2"*) _mp_skip=1 ;;
              esac ;;
          esac
        done
        [ "$_mp_skip" = 1 ] && continue
        printf 'pin %s=%s\n' "$_mp_v" "${!_mp_v:-}"
      done
    done
  )
}

# Every input that ends up in the workspace is hashed: the pins, the device
# series and the selected groups. A workspace whose marker does not match the
# current pins and selection is refused rather than built.
manifest_hash() {
  _root="$1"
  _feats="$(features_normalize "$2")" || return 1
  {
    # shellcheck source=/dev/null
    . "$MANIFEST_ROOT/configs/sources.env"
    manifest_pins "$_root" "$_feats"
    printf 'ack %s\n' "$ACK_VERSION"
    printf 'root %s\n' "$_root"
    printf 'features %s\n' "$_feats"
    _tree=
    for _tree in patches/kernel patches/vendor patches/xiaomi; do
      _f=
      while IFS= read -r _f; do
        printf '%s  %s\n' "$(sha256sum < "$_f" | cut -d' ' -f1)" "$_f"
      done < <(find "$MANIFEST_ROOT/$_tree" -type f | LC_ALL=C sort)
    done
    _n=
    for _n in $(groups_for "$_root" "$_feats"); do
      # The name is part of the hash, so gaining or losing a group changes
      # it even while that group's files are unchanged.
      printf 'group %s\n' "$_n"
      _f=
      while IFS= read -r _f; do
        printf '%s  %s\n' "$(sha256sum < "$_f" | cut -d' ' -f1)" "$_f"
      done < <(find "$MANIFEST_ROOT/patches/features/$_n" -type f | LC_ALL=C sort)
    done
  } | sha256sum | cut -d' ' -f1
}

# state_write <workspace> <root> <features>
# The marker is written last, so a run that dies half way leaves no marker at
# all and the next build stops instead of using a partial tree.
state_write() {
  _ws="$1"; _root="$2"
  _feats="$(features_normalize "$3")" || return 1
  [ -d "$_ws" ] || { echo "manifest: $_ws does not exist" >&2; return 1; }
  {
    echo "$_root"
    echo "$_feats"
    manifest_hash "$_root" "$_feats"
    # The ACK release actually fetched, for an --ack-ref override.
    echo "$(sed -n 's/^SUBLEVEL = //p' "$_ws/common/Makefile" | head -n 1)"
    echo "$(git -C "$_ws/common" rev-parse HEAD 2>/dev/null || echo unknown)"
  } > "$_ws/.selection.tmp"
  mv "$_ws/.selection.tmp" "$_ws/.selection"
}

# state_read_ok <workspace> <root> <features>
state_read_ok() {
  _ws="$1"; _root="$2"
  _feats="$(features_normalize "$3")" || return 1
  _file="$_ws/.selection"
  if [ ! -f "$_file" ]; then
    echo "selection: $_file is missing (an unfinished fetch removes it)" >&2
    return 1
  fi
  _got_root="$(sed -n '1p' "$_file")"
  _got_feats="$(sed -n '2p' "$_file")"
  _got_hash="$(sed -n '3p' "$_file")"
  if [ "$_got_root" != "$_root" ] || [ "$_got_feats" != "$_feats" ]; then
    echo "selection: workspace was fetched for --root '$_got_root' --features '$_got_feats'" >&2
    echo "           this run asks for --root '$_root' --features '$_feats'" >&2
    return 1
  fi
  _want_hash="$(manifest_hash "$_root" "$_feats")"
  if [ "$_got_hash" != "$_want_hash" ]; then
    echo "selection: the sources or the patch series changed since this workspace was fetched" >&2
    echo "           fetched ${_got_hash:0:12}, current ${_want_hash:0:12}" >&2
    return 1
  fi
  return 0
}

# state_field <workspace> <line>
state_field() {
  sed -n "${2}p" "$1/.selection" 2>/dev/null || true
}

# selection_label <root> <features>
# A short, filename-safe name for the artifact: the root and the features,
# with the list joined by '+'.
selection_label() {
  _root="$1"; _feats="${2:-}"
  _f="$(printf '%s' "$_feats" | tr ' ' '+')"
  [ -n "$_f" ] || _f="none"
  echo "${_root}-${_f}"
}

# feature_display_name <name>
# The label the installer shows for a group. Kept here so the series file stays
# the only place that knows the group names.
feature_display_name() {
  case "$1" in
    susfs)       echo "SuSFS" ;;
    bbg)         echo "Baseband Guard" ;;
    networking)  echo "Networking" ;;
    droidspaces) echo "DroidSpaces" ;;
    usb-arsenal) echo "USB Arsenal" ;;
    ntsync)      echo "NTSync" ;;
    unicode-fix) echo "Unicode Fix" ;;
    performance) echo "Performance" ;;
    misc)        echo "Miscellaneous" ;;
    nomount)     echo "NoMount" ;;
    *)           echo "$1" ;;
  esac
}

# root_display_name <root option>
root_display_name() {
  case "$1" in
    kernelsu-next) echo "KernelSU-Next" ;;
    none)          echo "none" ;;
    *)             echo "$1" ;;
  esac
}
