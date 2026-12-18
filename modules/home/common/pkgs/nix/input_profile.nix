{ pkgs, ... }:
let
  python = pkgs.python3.withPackages (packages: [ packages.dbus-fast ]);

  inputProfile = pkgs.writeShellApplication {
    name = "input-profile";
    runtimeInputs = [ python ];
    text = ''
      exec python3 ${../bin/input_profile.py} "$@"
    '';
  };
in
{
  home.packages = [ inputProfile ];

  systemd.user.services.input-profile = {
    Unit = {
      Description = "Load the selected InputPlumber profile into every gamepad";
      PartOf = [ "default.target" ];
    };
    Service = {
      Type = "exec";
      ExecStart = "${inputProfile}/bin/input-profile daemon";
      Restart = "always";
      RestartSec = "5";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
