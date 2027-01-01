#!/usr/bin/env bash
# Read the build constants of an ACK tree.
#
# Linux 6.18 carries them in build.config.constants; 7.3 and newer carry the
# same keys in bazel/constants.scl.  Both use KEY="value" or KEY=value lines,
# so one parser reads either file.

ack_constants_file() {
  local tree="$1"
  if [ -f "$tree/build.config.constants" ]; then
    printf '%s\n' "$tree/build.config.constants"
  elif [ -f "$tree/bazel/constants.scl" ]; then
    printf '%s\n' "$tree/bazel/constants.scl"
  else
    return 1
  fi
}

# ack_const <tree> <key>
ack_const() {
  local tree="$1" key="$2" file
  file="$(ack_constants_file "$tree")" || return 1
  awk -v k="$key" '
    index($0, k "=") == 1 {
      v = substr($0, length(k) + 2)
      gsub(/^"|"$/, "", v)
      print v
      exit
    }
  ' "$file"
}
