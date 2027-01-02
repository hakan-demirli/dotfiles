{ lib, pkgs, ... }:
let
  displayCycle = pkgs.writeShellApplication {
    name = "display-cycle";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./framework-desktop-display-cycle.sh;
  };
in
{
  imports = [ ../system/power-profile.nix ];

  hardware.powerProfile = {
    backend = ./framework-desktop-power.sh;
    runtimeInputs = [ pkgs.coreutils ];
  };

  services.udev.extraRules = ''
    SUBSYSTEM=="drm", KERNEL=="card[0-9]", DRIVERS=="amdgpu", TAG+="systemd", ENV{SYSTEMD_WANTS}+="display-cycle@%k.service"
  '';

  # Without a display since boot, amdgpu keeps the memory and fabric clocks up,
  # which costs 6 W at idle. One mode set releases them until the next boot.
  systemd.services."display-cycle@" = {
    description = "Enable and disable a display output of %I once";
    requires = [ "sys-kernel-debug.mount" ];
    after = [ "sys-kernel-debug.mount" ];
    before = [ "remotedesktop.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${lib.getExe displayCycle} %I";
    };
  };
}
