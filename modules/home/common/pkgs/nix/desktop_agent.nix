{ pkgs, ... }:
let
  inherit (import ./python-tool.nix pkgs) mkPythonTool mkSessionDaemon;

  desktopAgent = mkPythonTool {
    name = "desktop-agent";
    script = ./src/desktop_agent;
    libraries = packages: [ packages.dbus-fast ];
    runtimeInputs = [ pkgs.libsecret ];
  };
in
{
  home.packages = [ desktopAgent ];

  systemd.user.services.desktop-agent = mkSessionDaemon "Ask the user for the passwords and the pairings of the system" "${desktopAgent}/bin/desktop-agent";
}
