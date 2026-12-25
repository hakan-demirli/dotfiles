{ pkgs, ... }:
{
  imports = [ ../../system/power-profile.nix ];

  hardware.powerProfile = {
    backend = ../retroid-pocket-6-power.sh;
    runtimeInputs = [ pkgs.coreutils ];
    passwordlessCommands = [
      "leds"
      "clocks"
    ];
  };
}
