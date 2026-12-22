{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  kernelBuild = import pkgs.path {
    localSystem = "x86_64-linux";
    crossSystem = pkgs.stdenv.hostPlatform.system;
    inherit (pkgs) config;
  };
  kernel = kernelBuild.callPackage ./retroid-pocket-6/linux/package.nix { };
  firmware = pkgs.callPackage ./retroid-pocket-6/firmware/package.nix { };
  topology = pkgs.callPackage ./retroid-pocket-6/audioreach-topology/package.nix { };
  ucm = pkgs.callPackage ./retroid-pocket-6/alsa-ucm-conf/package.nix { };
  inherit (inputs.nur.packages.${pkgs.stdenv.hostPlatform.system}) openabl;
  ucmDirectory = "${ucm}/share/alsa/ucm2";
  inputplumber =
    pkgs.runCommand "retroid-pocket-6-inputplumber" { nativeBuildInputs = [ pkgs.check-jsonschema ]; }
      ''
        schema=${config.services.inputplumber.package}/share/inputplumber/schema
        check-jsonschema --schemafile "$schema/composite_device_v1.json" \
          ${./retroid-pocket-6/inputplumber/50-retroid_pocket6.yaml}
        check-jsonschema --schemafile "$schema/capability_map_v2.json" \
          ${./retroid-pocket-6/inputplumber/retroid_pocket6.yaml}
        install -D -m 0644 ${./retroid-pocket-6/inputplumber/50-retroid_pocket6.yaml} \
          "$out/devices.d/50-retroid_pocket6.yaml"
        install -D -m 0644 ${./retroid-pocket-6/inputplumber/retroid_pocket6.yaml} \
          "$out/capability_maps.d/retroid_pocket6.yaml"
      '';
in
{
  imports = [
    ./retroid-pocket-6/bluetooth.nix
    ./retroid-pocket-6/power-profile.nix
    (import ./retroid-pocket-6/ssc.nix { inherit kernelBuild firmware; })
  ];

  boot = {
    kernelPackages = kernelBuild.linuxPackagesFor kernel;
    kernelParams = [
      "fw_devlink.strict=1"
      "pcie_port_pm=force"
      "irqaffinity=0-2"
      "mem_sleep_default=s2idle"
    ];
    initrd = {
      includeDefaultModules = false;
      systemd.tpm2.enable = false;
      availableKernelModules = [
        "phy_qcom_qmp_ufs"
        "qcom_ice"
        "ufs_qcom"
      ];
      kernelModules = [
        "dispcc-sm8550"
        "gpucc-sm8550"
        "msm"
        "panel-visionox-vtdr6130"
      ];
    };
    loader.systemd-boot.bootCounting.enable = false;
  };

  hardware = {
    deviceTree = {
      enable = true;
      name = "qcom/qcs8550-retroidpocket-rp6.dtb";
    };
    enableRedistributableFirmware = lib.mkForce false;
    firmware = [
      firmware
      topology
    ];
    wirelessRegulatoryDatabase = true;
    graphics.enable = true;
  };

  systemd.services.inputplumber.path = [ pkgs.acl ];

  services = {
    inputplumber.enable = true;
    udev.extraRules = ''
      ACTION=="add|bind", SUBSYSTEM=="platform", KERNEL=="*.usb", DRIVERS=="dwc3-qcom", ATTR{power/control}="auto"
    '';
  };

  environment = {
    systemPackages = [ openabl ];
    etc = {
      "inputplumber/devices.d/50-retroid_pocket6.yaml".source =
        "${inputplumber}/devices.d/50-retroid_pocket6.yaml";
      "inputplumber/capability_maps.d/retroid_pocket6.yaml".source =
        "${inputplumber}/capability_maps.d/retroid_pocket6.yaml";
    };
    variables.ALSA_CONFIG_UCM2 = ucmDirectory;
  };
  systemd.user.services = {
    pipewire.environment.ALSA_CONFIG_UCM2 = ucmDirectory;
    wireplumber.environment.ALSA_CONFIG_UCM2 = ucmDirectory;
  };
}
