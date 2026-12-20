{ config, pkgs, ... }:
let
  quickshellSession = pkgs.writeShellApplication {
    name = "quickshell-session";
    runtimeInputs = [ pkgs.quickshell ];
    text = ''
      QT_SCALE_FACTOR="''${QUICKSHELL_SCALE:-1}" exec qs -n
    '';
  };
in
{
  systemd.user.services.quickshell = {
    Unit = {
      Description = "Quickshell desktop shell";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
      X-Restart-Triggers = [ "${config.xdg.configFile.quickshell.source}" ];
    };
    Service = {
      Type = "exec";
      ExecStart = "${quickshellSession}/bin/quickshell-session";
      Restart = "on-failure";
      RestartSec = "1";
    };
  };
}
