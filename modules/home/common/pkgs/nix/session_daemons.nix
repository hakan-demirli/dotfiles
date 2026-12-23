{ pkgs, ... }:
let
  inherit (import ./python-tool.nix pkgs) mkPythonTool mkSessionDaemon;

  autoRefresh = mkPythonTool {
    name = "auto_refresh";
    script = ../bin/auto_refresh.py;
  };
  batteryStatus = mkPythonTool {
    name = "battery-status";
    script = ../bin/battery_status.py;
  };
  orientationWatcher = mkPythonTool {
    name = "orientation-watcher";
    script = ../bin/orientation_watcher.py;
    runtimeInputs = [
      pkgs.coreutils
      pkgs.iio-sensor-proxy
    ];
  };
  tabletModeApply = pkgs.writeShellApplication {
    name = "tablet_mode_apply.sh";
    runtimeInputs = [
      pkgs.libnotify
      pkgs.quickshell
    ];
    text = builtins.readFile ../bin/tablet_mode_apply.sh;
  };
  tabletModeWatcher = mkPythonTool {
    name = "tablet-mode-watcher";
    script = ../bin/tablet_mode_watcher.py;
    runtimeInputs = [ tabletModeApply ];
  };
in
{
  home.packages = [ autoRefresh ];

  systemd.user.services = {
    auto-refresh = mkSessionDaemon "Set the refresh rate of the built-in display" "${autoRefresh}/bin/auto_refresh";
    battery-status = mkSessionDaemon "Record the battery level" "${batteryStatus}/bin/battery-status collect";
    orientation-watcher = mkSessionDaemon "Turn the display with the device" "${orientationWatcher}/bin/orientation-watcher";
    tablet-mode-watcher = mkSessionDaemon "Follow the tablet mode of the hinge" "${tabletModeWatcher}/bin/tablet-mode-watcher";
  };
}
