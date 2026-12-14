# The host environment for a local build on NixOS.
#
# A NixOS host cannot run Google's prebuilt clang as it ships: the AOSP
# binaries are linked against the classic FHS layout (/lib64/ld-linux-*, the
# usual /usr/lib search path), and NixOS has neither. buildFHSEnv builds a
# sandbox that has it, so the very same toolchain CI uses runs here — which
# matters because this tree enables CONFIG_CFI and CONFIG_LTO_CLANG_THIN, and
# a kernel and its modules only load together when one clang produced both
# (see scripts/fetch-toolchain.sh).
#
# scripts/nix/wrap.sh enters this shell automatically, passing the repository
# path as tapasRoot.
#
# Everything here is a host tool. The compilers, the linker and the kernel
# build helpers (pahole, mkfs.erofs, make 4.3) come from prebuilts/ and are
# selected by build.sh, so they never depend on the channel's versions.
{ pkgs ? import <nixpkgs> { }, tapasRoot ? "" }:

let
  hostTools = pkgs: with pkgs; [
    bashInteractive
    coreutils
    findutils
    gnused
    gawk
    gnugrep
    gnumake
    # The vendor techpack Kbuild files define a rule from inside a recipe,
    # which make 4.4 rejects. 4.2 parses them, so the shell hands the build a
    # make it can use (see MAKE43_BIN in the profile).
    gnumake42
    gcc
    binutils
    pkg-config
    bc
    bison
    flex
    cpio
    rsync
    xz
    zstd
    lz4
    kmod
    openssl
    zlib
    elfutils
    ncurses
    libxml2
    cmake
    python3
    perl
    git
    curl
    wget
    cacert
    which
    file
    unzip
    zip
    gnutar
    gzip
    util-linux
    procps
    patch
    diffutils
    hostname
  ];

  # Libraries the prebuilt clang and kernel-build-tools link against at run
  # time.
  runtimeLibs = pkgs: with pkgs; [
    glibc
    stdenv.cc.cc.lib
    zlib
    openssl
    elfutils
    ncurses
    libxml2
  ];

  fhs = pkgs.buildFHSEnv {
    name = "tapas-build";

    targetPkgs = pkgs: hostTools pkgs ++ runtimeLibs pkgs;

    # The prebuilt toolchain wants the -dev outputs for its headers.
    extraOutputsToInstall = [ "dev" "out" "lib" ];

    runScript = "bash";

    profile = ''
      export TAPAS_IN_NIX_SHELL=1
      export TAPAS_ROOT="${tapasRoot}"
      # The kernel's host tools are built with gcc; the target build is
      # freestanding and uses the prebuilt clang.
      export HOSTCC="${pkgs.gcc}/bin/gcc"
      export HOSTCXX="${pkgs.gcc}/bin/g++"
      # The vendor Kbuild files need make <= 4.3; the channel's make is 4.4.
      export MAKE43_BIN="${pkgs.gnumake42}/bin"
      export PATH="$PATH:/usr/local/bin:/usr/bin:/bin"
    '';
  };
in
fhs.env
