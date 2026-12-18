{
  lib,
  stdenvNoCC,
  fetchurl,
  dtc,
  firmware,
  deviceTree,
}:
stdenvNoCC.mkDerivation {
  pname = "retroid-pocket-6-ssc-registry";
  version = "0-unstable-2026-11-02";

  src = fetchurl {
    url = "https://raw.githubusercontent.com/armada-os/armada/5480ee9d8d5882e44a37cb91787e263aebf82187/packages/armada-ssc/data/retroid-pocket-6.tar.gz";
    hash = "sha256-Po6Tv9YEjrC3JAFcGFKg3TEDPaoXmNqPQWAN2tZbSG8=";
  };

  nativeBuildInputs = [ dtc ];

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out"
    tar -xzf "$src" -C "$out"

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck

    hashes=$(sed -n 's/^adsp_sha256=//p' "$out/SOURCE")
    read -ra captured <<< "$hashes"
    adsp=$(fdtget -t s ${deviceTree} /__symbols__ remoteproc_adsp)
    names=$(fdtget -t s ${deviceTree} "$adsp" firmware-name)
    read -ra booted <<< "$names"
    if ((''${#captured[@]} == 0 || ''${#captured[@]} != ''${#booted[@]})); then
      echo "The ADSP boots ''${#booted[@]} firmware files, but $out/SOURCE records ''${#captured[@]}" >&2
      exit 1
    fi
    for i in "''${!booted[@]}"; do
      file=${firmware}/lib/firmware/''${booted[i]}
      shipped=$(sha256sum < "$file")
      if [[ ''${shipped%% *} != "''${captured[i]#*:}" ]]; then
        echo "The sensor registry was captured with another ''${captured[i]%%:*} than $file" >&2
        exit 1
      fi
    done

    runHook postInstallCheck
  '';

  meta = {
    description = "Sensor registry that the Retroid Pocket 6 ADSP reads through hexagonrpcd";
    longDescription = ''
      The sensor configs and the registry of the stock Android partitions,
      as Armada captured them. The registry is only valid for the ADSP
      firmware it was captured with, so the build checks the files that
      the device tree boots on the ADSP, in the firmware package, against
      the hashes in SOURCE.
    '';
    homepage = "https://github.com/armada-os/armada/tree/5480ee9d8d5882e44a37cb91787e263aebf82187/packages/armada-ssc";
    license = lib.licenses.unfree;
    platforms = [ "aarch64-linux" ];
  };
}
