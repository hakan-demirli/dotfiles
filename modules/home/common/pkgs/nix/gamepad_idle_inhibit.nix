{ pkgs, ... }:
let
  python = pkgs.python3.withPackages (packages: [
    packages.dbus-fast
    packages.evdev
    packages.pyudev
  ]);

  gamepadIdleInhibit = pkgs.writeShellApplication {
    name = "gamepad-idle-inhibit";
    runtimeInputs = [ python ];
    text = ''
      exec python3 ${../bin/gamepad_idle_inhibit.py} "$@"
    '';
  };
in
{
  home.packages = [ gamepadIdleInhibit ];

  systemd.user.services.gamepad-idle-inhibit = {
    Unit = {
      Description = "Keep the session from idling while a gamepad is in use";
      PartOf = [ "default.target" ];
    };
    Service = {
      Type = "exec";
      ExecStart = "${gamepadIdleInhibit}/bin/gamepad-idle-inhibit";
      Restart = "always";
      RestartSec = "5";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
