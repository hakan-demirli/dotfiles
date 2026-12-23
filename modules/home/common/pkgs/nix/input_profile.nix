{ pkgs, ... }:
let
  inherit (import ./python-tool.nix pkgs) mkPythonTool mkDaemon;

  inputProfile = mkPythonTool {
    name = "input-profile";
    script = ../bin/input_profile.py;
    libraries = packages: [ packages.dbus-fast ];
  };
in
{
  home.packages = [ inputProfile ];

  systemd.user.services.input-profile = mkDaemon "Load the selected InputPlumber profile into every gamepad" "${inputProfile}/bin/input-profile daemon";
}
