{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
{
  imports = [
    inputs.infra-lib.nixosModules.system-amd-graphics
    inputs.infra-lib.nixosModules.system-nvidia
    "${inputs.infra-lib}/modules/services/desktop/remotedesktop.nix"
    "${inputs.infra-lib}/modules/services/slurm.nix"
    ../services/remotedesktop-session.nix
    ../system/overlays.nix
  ];

  time.timeZone = "Europe/Istanbul";

  services.slurm-cluster.enable = true;

  environment.systemPackages = [ pkgs.extremetuxracer ];

  boot = {
    initrd.availableKernelModules = [
      "xhci_pci"
      "nvme"
      "ahci"
      "usb_storage"
      "usbhid"
      "sd_mod"
    ];
    kernelModules = [ "kvm-amd" ];
    kernelPackages = pkgs.linuxPackages_6_18;
    supportedFilesystems = [ "ntfs" ];
  };

  hardware.nvidia.package = lib.mkForce config.boot.kernelPackages.nvidiaPackages.legacy_580;

  fileSystems."/mnt/second" = {
    device = "/dev/disk/by-uuid/120CC7A90CC785E7";
    fsType = "ntfs-3g";
    options = [
      "rw"
      "uid=1000"
    ];
  };

  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
  };

  specialisation.sunshine.configuration = {
    environment.etc."specialization".text = "sunshine";

    services = {
      displayManager.sddm.enable = lib.mkForce false;
      xserver.enable = lib.mkForce false;

      remotedesktop = {
        mode = "headless";
        connector = "HDMI-A-1";
        resolution = "2880x1800@60";
        drmDevice = "/dev/dri/card1";
        edidBase64 = "AP///////wBMg6pBAAAAAAAgAQS1HhN4A8/RrlE+tiMLUFQAAAABAQEBAQEBAQEBAQEBAQEBy/5AZLAIGHAgCIgALr0QAAAby/5AZLAIyHogCIgALr0QAAAbAAAA/QAweNraQgEAAAAAAAAAAAAAAgABAAAZlsg6FUbIAAAAAT1wIHkCACAADLpBWapBAAAAAAAWACEAHbgLbAdACwgHAO7qUOzTtj1CCwFFVEBe0GAYECN4JgAJBwYDAAAAUAAAIgAU5/MJhT8LYwAfAAcABwcXAAcABwCBAB9zGgAAAwMweACgdAJgAngAAAAAjeMFgADmBgUBdGACAAAAAAAJkA==";
      };
    };
  };
}
