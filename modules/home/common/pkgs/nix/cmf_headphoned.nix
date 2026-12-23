{ pkgs, ... }:
let
  inherit (import ./python-tool.nix pkgs) mkPythonTool mkDaemon;

  cmfHeadphoned = mkPythonTool {
    name = "cmf-headphoned";
    script = ../bin/cmf_headphoned.py;
    libraries = packages: [ packages.dbus-fast ];
  };
in
{
  home.packages = [ cmfHeadphoned ];

  systemd.user.services.cmf-headphoned = mkDaemon "CMF Headphone Pro battery and noise control" "${cmfHeadphoned}/bin/cmf-headphoned";
}
