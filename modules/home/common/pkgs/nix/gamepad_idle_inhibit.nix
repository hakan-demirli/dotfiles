{ pkgs, ... }:
let
  inherit (import ./python-tool.nix pkgs) mkPythonTool mkDaemon;

  gamepadIdleInhibit = mkPythonTool {
    name = "gamepad-idle-inhibit";
    script = ../bin/gamepad_idle_inhibit.py;
    libraries = packages: [
      packages.dbus-fast
      packages.evdev
      packages.pyudev
    ];
  };
in
{
  home.packages = [ gamepadIdleInhibit ];

  systemd.user.services.gamepad-idle-inhibit = mkDaemon "Keep the session from idling while a gamepad is in use" "${gamepadIdleInhibit}/bin/gamepad-idle-inhibit";
}
