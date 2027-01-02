{ inputs, pkgs, ... }:
{
  imports = [
    "${inputs.infra-lib}/modules/services/desktop/remotedesktop.nix"
    ../services/remotedesktop-session.nix
    ../system/proton.nix
  ];

  time.timeZone = "Europe/Istanbul";

  services.remotedesktop.resolution = "1920x1080@60";

  environment = {
    sessionVariables.PROTON_FSR4_UPGRADE = "1";
    systemPackages = [
      (pkgs.callPackage ../pkgs/emulator.nix {
        package = pkgs.eden;
        platform = "switch";
      })
      pkgs.extremetuxracer
    ];
  };

  boot = {
    initrd.availableKernelModules = [
      "nvme"
      "xhci_pci"
      "thunderbolt"
      "usb_storage"
      "usbhid"
      "sd_mod"
    ];
    kernelModules = [ "kvm-amd" ];
    kernelParams = [ "ttm.pages_limit=33554432" ];
  };
}
