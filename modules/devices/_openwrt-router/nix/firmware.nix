{
  pkgs,
  id,
  model,
  otherModels,
  openwrtSource,
  touchscreenUi,
}:

let
  inherit (pkgs) lib;

  envPrefix = lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] id);

  # All routers select the same kernel options and kernel modules, so that
  # one kernel build serves all of them. A package of another model is a module
  # here: the build makes the package and the image does not get it.
  seedSection =
    own:
    lib.concatMapStrings (
      entry:
      if entry ? excludedPackage then
        lib.optionalString own "# CONFIG_PACKAGE_${entry.excludedPackage} is not set\n"
      else if entry ? package then
        "CONFIG_PACKAGE_${entry.package}=${if own then "y" else "m"}\n"
      else
        "CONFIG_${entry.option}=y\n"
    );

  hostTools = pkgs.runCommand "openwrt-host-tools" { } ''
    mkdir -p $out/bin
    for compiler in ${pkgs.gcc.cc}/bin/*-gnu-gcc*; do
      ln -s ${pkgs.gcc}/bin/gcc $out/bin/$(basename "$compiler")
    done
    for compiler in ${pkgs.gcc.cc}/bin/*-gnu-{g++,c++}*; do
      ln -s ${pkgs.gcc}/bin/g++ $out/bin/$(basename "$compiler")
    done
    ln -sf ${pkgs.gcc.cc}/bin/{,*-gnu-}gcc-{ar,nm,ranlib} $out/bin

    ltoPlugin=$(echo ${pkgs.gcc.cc}/libexec/gcc/*/*/liblto_plugin.so)
    for tool in ar nm ranlib; do
      printf '#!%s\nexec %s/bin/%s --plugin %s "$@"\n' \
        ${pkgs.runtimeShell} ${pkgs.binutils} "$tool" "$ltoPlugin" > $out/bin/$tool
      chmod +x $out/bin/$tool
    done
  '';

  seedConfig = pkgs.writeText "openwrt-seed.config" (
    lib.concatStringsSep "\n" (
      [
        ''
          CONFIG_TARGET_mediatek=y
          CONFIG_TARGET_mediatek_filogic=y
          CONFIG_TARGET_mediatek_filogic_DEVICE_${model.profile}=y
        ''
        ''
          CONFIG_DEVEL=y
          CONFIG_TOOLCHAINOPTS=y
          # CONFIG_GDB is not set
        ''
        ''
          CONFIG_PACKAGE_wpad-openssl=y
          # CONFIG_PACKAGE_wpad-basic-mbedtls is not set
        ''
        ''
          CONFIG_PACKAGE_luci=y
          CONFIG_PACKAGE_luci-ssl=y
        ''
        ''
          CONFIG_PACKAGE_tailscale=y
          CONFIG_PACKAGE_kmod-tun=y
          CONFIG_PACKAGE_ca-bundle=y
        ''
        ''
          CONFIG_PACKAGE_prometheus-node-exporter-lua=y
          CONFIG_PACKAGE_prometheus-node-exporter-lua-filesystem=y
          CONFIG_PACKAGE_prometheus-node-exporter-lua-openwrt=y
          CONFIG_PACKAGE_prometheus-node-exporter-lua-thermal=y
          CONFIG_PACKAGE_prometheus-node-exporter-lua-wifi=y
        ''
        ''
          CONFIG_PACKAGE_diffutils=y
          CONFIG_PACKAGE_tcpdump-mini=y
          CONFIG_PACKAGE_ethtool=y
          CONFIG_PACKAGE_iw-full=y
          CONFIG_PACKAGE_ip-full=y
        ''
        ''
          CONFIG_PACKAGE_coreutils-base64=y
        ''
        ''
          CONFIG_PACKAGE_kmod-usb-net-rtl8152=y
          CONFIG_PACKAGE_kmod-usb-net-asix=y
          CONFIG_PACKAGE_kmod-usb-net-asix-ax88179=y
          CONFIG_PACKAGE_kmod-usb-net-cdc-ether=y
          CONFIG_PACKAGE_kmod-usb-net-cdc-ncm=y
          CONFIG_PACKAGE_kmod-usb-net-huawei-cdc-ncm=y
          CONFIG_PACKAGE_kmod-usb-net-rndis=y
          CONFIG_PACKAGE_kmod-usb-net-ipheth=y
          CONFIG_PACKAGE_usbmuxd=y
          CONFIG_PACKAGE_usbutils=y
        ''
        ''
          CONFIG_PACKAGE_kmod-usb-storage=y
          CONFIG_PACKAGE_kmod-usb-storage-uas=y
          CONFIG_PACKAGE_kmod-fs-vfat=y
          CONFIG_PACKAGE_kmod-fs-exfat=y
          CONFIG_PACKAGE_kmod-nls-cp437=y
          CONFIG_PACKAGE_kmod-nls-iso8859-1=y
          CONFIG_PACKAGE_kmod-nls-utf8=y
          CONFIG_PACKAGE_block-mount=y
        ''
      ]
      ++ map (seedSection true) model.seedConfig
      ++ lib.concatMap (other: map (seedSection false) other.seedConfig) otherModels
      ++ [
        ''
          CONFIG_PACKAGE_travelmate=y
          CONFIG_PACKAGE_iwinfo=y
          CONFIG_PACKAGE_uclient-fetch=y
        ''
      ]
    )
  );

  feedsConfigText = ''
    src-git packages https://git.openwrt.org/feed/packages.git^6660c30523693f7c229b70366b642b6d54fa2082
    src-git luci https://git.openwrt.org/project/luci.git^39d730bd1e6a32f8503e93ae5248e7ffdb13b86c
    src-git routing https://git.openwrt.org/feed/routing.git^235caee63b9e170eb9241166d48fb9f7b6f7a1ae
    src-git telephony https://git.openwrt.org/feed/telephony.git^06feffc2c154993f555b43756ef7db6dd7e58225
    src-git video https://github.com/openwrt/video.git^dcc17f1e849233246aac8f3233e0a2e04213f993
  '';
  feedsConfig = pkgs.writeText "openwrt-feeds.conf" feedsConfigText;
  feedsConfigKey = builtins.hashString "sha256" feedsConfigText;

  sourceKey = builtins.substring 0 32 (builtins.baseNameOf "${openwrtSource}");
  inherit (openwrtSource.passthru) upstreamVersion upstreamDateEpoch;

  buildId = builtins.substring 0 16 (
    builtins.hashString "sha256" (
      builtins.concatStringsSep "\n" (
        [
          "${openwrtSource}"
          "${seedConfig}"
          feedsConfigText
        ]
        ++ lib.optional (touchscreenUi != null) "${touchscreenUi}"
      )
    )
  );

  buildScript = pkgs.writeShellScript "${id}-firmware-build" ''
    set -euo pipefail

    usage() {
      cat <<'USAGE'
    Build ${id} OpenWrt firmware outside the Nix build sandbox.

    Usage: nix run .#${id}-firmware -- [OPTIONS]

      --output DIR       Copy firmware to DIR (default: ./result-${id})
      --build-root DIR   Build state of all routers (default: $XDG_CACHE_HOME/router-firmware)
      --jobs N           Parallel jobs (default: all available CPUs)
      --clean            Remove this source revision's build state first
      --check            Check the runtime build environment and exit
      -h, --help         Show this help

    Environment overrides: ${envPrefix}_OUTPUT_DIR, ${envPrefix}_BUILD_ROOT, ${envPrefix}_JOBS
    USAGE
    }

    die() {
      printf '${id}-firmware: %s\n' "$*" >&2
      exit 1
    }

    invocation_dir=$PWD
    cache_base="''${XDG_CACHE_HOME:-$HOME/.cache}"
    output_dir="''${${envPrefix}_OUTPUT_DIR:-$invocation_dir/result-${id}}"
    build_root="''${${envPrefix}_BUILD_ROOT:-$cache_base/router-firmware}"
    jobs="''${${envPrefix}_JOBS:-$(nproc)}"
    clean=false
    check_only=false

    while (( $# > 0 )); do
      case "$1" in
        --output)
          (( $# >= 2 )) || die "--output requires a directory"
          output_dir=$2
          shift 2
          ;;
        --build-root)
          (( $# >= 2 )) || die "--build-root requires a directory"
          build_root=$2
          shift 2
          ;;
        --jobs)
          (( $# >= 2 )) || die "--jobs requires a number"
          jobs=$2
          shift 2
          ;;
        --clean)
          clean=true
          shift
          ;;
        --check)
          check_only=true
          shift
          ;;
        -h | --help)
          usage
          exit 0
          ;;
        *)
          die "unknown option: $1"
          ;;
      esac
    done

    [[ $jobs =~ ^[1-9][0-9]*$ ]] || die "jobs must be a positive integer: $jobs"
    [[ $output_dir = /* ]] || output_dir="$invocation_dir/$output_dir"
    [[ $build_root = /* ]] || build_root="$invocation_dir/$build_root"

    source_path=${openwrtSource}

    preflight() {
      local tool
      for tool in ar bash bzip2 file flock g++ gcc git make patch perl python3 rsync swig tar unzip wget xz; do
        command -v "$tool" >/dev/null || die "missing build tool: $tool"
      done

      [[ -x "$source_path/scripts/feeds" ]] || die "patched source lost executable modes"
      [[ -r /usr/include/iconv.h ]] || die "FHS environment is missing /usr/include/iconv.h"
      [[ -x /lib64/ld-linux-x86-64.so.2 ]] || die "FHS environment is missing the dynamic loader"

      (
        local tmp
        tmp=$(mktemp -d)
        trap 'rm -rf "$tmp"' EXIT
        printf 'int answer(void) { return 42; }\n' > "$tmp/library.c"
        printf 'int answer(void); int main(void) { return answer() == 42 ? 0 : 1; }\n' > "$tmp/main.c"
        gcc -flto -O2 -c "$tmp/library.c" -o "$tmp/library.o"
        ar rcs "$tmp/library.a" "$tmp/library.o"
        gcc -flto -O2 "$tmp/main.c" "$tmp/library.a" -o "$tmp/lto-check"
        "$tmp/lto-check"
      ) || die "host compiler or LTO archive tools are broken"

      wget --spider --quiet --timeout=15 --tries=1 https://downloads.openwrt.org/ \
        || die "cannot reach https://downloads.openwrt.org/"

      echo ">>> runtime environment check passed"
    }

    preflight
    $check_only && exit 0

    mkdir -p "$build_root"
    exec 9>"$build_root/.${sourceKey}.lock"
    echo ">>> waiting for build lock"
    flock 9

    work_dir="$build_root/${sourceKey}"
    $clean && rm -rf "$work_dir"

    marker="$work_dir/.openwrt-source"
    if [[ ! -f $marker ]] || [[ $(<"$marker") != "$source_path" ]]; then
      echo ">>> creating persistent build tree: $work_dir"
      tmp_work="$work_dir.tmp.$$"
      rm -rf "$tmp_work"
      mkdir -p "$tmp_work"
      cp -a --no-preserve=ownership "$source_path"/. "$tmp_work"/
      chmod -R u+w "$tmp_work"
      printf '%s\n' "$source_path" > "$tmp_work/.openwrt-source"
      rm -rf "$work_dir"
      mv "$tmp_work" "$work_dir"
    else
      echo ">>> reusing persistent build tree: $work_dir"
    fi

    cd "$work_dir"

    printf '%s\n' ${upstreamVersion} > version
    printf '%s\n' ${toString upstreamDateEpoch} > version.date

    feeds_marker="$work_dir/.openwrt-feeds"
    if [[ ! -f $feeds_marker ]] || [[ $(<"$feeds_marker") != ${feedsConfigKey} ]]; then
      echo ">>> resetting feeds for pinned revisions"
      rm -rf feeds package/feeds
    fi
    install -m0644 ${feedsConfig} feeds.conf

    echo ">>> updating feeds"
    ./scripts/feeds update -a
    printf '%s\n' ${feedsConfigKey} > "$feeds_marker"
    ./scripts/feeds install -a

    echo ">>> configuring firmware"
    install -m0644 ${seedConfig} .config
    make defconfig

    dropped=()
    while IFS= read -r line; do
      case $line in
        CONFIG_*=*)
          grep -qxF -- "$line" .config || dropped+=("$line")
          ;;
        "# CONFIG_"*" is not set")
          option=''${line#\# }
          option=''${option% is not set}
          if grep -q -- "^$option=" .config; then
            dropped+=("$line")
          fi
          ;;
      esac
    done < ${seedConfig}
    (( ''${#dropped[@]} == 0 )) || die "defconfig did not honour the seed configuration: ''${dropped[*]}"

    # The build tree serves all routers, so the files and the images of the
    # router before this one must go.
    firmware_dir=bin/targets/mediatek/filogic
    rm -rf files
    rm -f "$firmware_dir"/*-${model.profile}-*

    ${lib.optionalString (
      touchscreenUi != null
    ) "install -Dm0755 ${touchscreenUi}/bin/router-ui files/usr/bin/router-ui"}
    mkdir -p files/etc
    printf '%s\n' ${buildId} > files/etc/${id}-build-id

    echo ">>> downloading sources"
    make -j"$jobs" download

    echo ">>> building firmware with $jobs jobs"
    make -j"$jobs" V=s world

    [[ -d $firmware_dir ]] || die "firmware output directory was not created"
    mapfile -t firmware_images < <(find "$firmware_dir" -maxdepth 1 -type f -name '*-${model.profile}-*sysupgrade.bin' -print)
    if (( ''${#firmware_images[@]} != 1 )); then
      printf '${id}-firmware: expected one sysupgrade image, found %d:\n' \
        "''${#firmware_images[@]}" >&2
      printf '  %s\n' "''${firmware_images[@]}" >&2
      exit 1
    fi

    mkdir -p "$output_dir"
    install -m0644 "''${firmware_images[0]}" "$output_dir/firmware.bin"
    (cd "$output_dir" && sha256sum firmware.bin > firmware.bin.sha256)
    printf '%s\n' ${buildId} > "$output_dir/firmware.bin.build-id"

    printf 'Firmware: %s\n' "$output_dir/firmware.bin"
    printf 'Checksum: %s\n' "$output_dir/firmware.bin.sha256"
    printf 'Build ID: %s\n' ${buildId}
  '';
in
pkgs.buildFHSEnv {
  pname = "${id}-firmware";
  version = "0.1.0";

  targetPkgs =
    p: with p; [
      bash
      binutils
      bzip2
      cacert
      coreutils
      cpio
      diffutils
      fakeroot
      file
      findutils
      gawk
      gcc
      gettext
      git
      gnumake
      gnused
      gnutar
      gzip
      ncurses
      openssl
      patch
      perl
      pkg-config
      (python3.withPackages (ps: [ ps.setuptools ]))
      rsync
      subversion
      swig
      unzip
      util-linux
      wget
      which
      xz
      zlib
      zstd
    ];

  extraOutputsToInstall = [
    "dev"
    "static"
  ];

  extraPreBwrapCmds = ''
    unset AS AR CC CFLAGS CPP CPPFLAGS CXX CXXFLAGS LD LDFLAGS NM OBJCOPY OBJDUMP
    unset RANLIB READELF SIZE STRINGS STRIP CMAKE_INCLUDE_PATH CMAKE_PREFIX_PATH
    unset ACLOCAL_PATH PKG_CONFIG_PATH
    while IFS='=' read -r name _; do
      case "$name" in
        NIX_BINTOOLS_WRAPPER_FLAGS_SET_* | NIX_CC_WRAPPER_FLAGS_SET_* | NIX_CFLAGS_* | NIX_CXXSTDLIB_* | NIX_ENFORCE_NO_NATIVE* | NIX_HARDENING_ENABLE | NIX_LDFLAGS*)
          unset "$name"
          ;;
      esac
    done < <(env)
  '';

  profile = ''
    export PATH=${hostTools}/bin:/run/wrappers/bin:/usr/bin:/usr/sbin
    # The user namespace of the FHS environment maps one uid. A chown to another
    # uid fails with EINVAL there, and fakeroot tolerates EPERM only.
    export FAKEROOTDONTTRYCHOWN=1
  '';

  runScript = "${buildScript}";

  passthru = {
    inherit (openwrtSource.passthru or { }) upstreamRev;
    inherit buildId;
  };

  meta = {
    description = "Runtime OpenWrt firmware builder for ${model.vendor} ${model.name}";
    platforms = [ "x86_64-linux" ];
  };
}
