{ lib, pkgs, ... }:
let
  sleepReport = pkgs.writeShellApplication {
    name = "sleep-report";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      exec python3 ${./sleep-report.py} "$@"
    '';
  };
in
{
  environment.etc."systemd/system-sleep/sleep-report".source = lib.getExe sleepReport;
}
