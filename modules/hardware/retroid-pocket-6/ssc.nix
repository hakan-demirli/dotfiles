{ kernelBuild, firmware }:
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  hexagonrpc = pkgs.callPackage ./ssc/hexagonrpc/package.nix { };
  libssc = pkgs.callPackage ./ssc/libssc/package.nix { };
  registry = pkgs.callPackage ./ssc/registry/package.nix {
    inherit firmware;
    deviceTree = "${config.hardware.deviceTree.package}/${config.hardware.deviceTree.name}";
  };
  inputplumber = kernelBuild.callPackage ./inputplumber/package.nix {
    inherit libssc;
    inherit (pkgs) glib;
  };

  fastrpcDevice = "${utils.escapeSystemdPath "/dev/fastrpc-adsp"}.device";
  sensorsProcess = pkgs.writeShellApplication {
    name = "hexagonrpcd-adsp-sensorspd";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      hexagonrpc
    ];
    text = ''
      cp -R --no-preserve=mode,ownership ${registry}/. "$RUNTIME_DIRECTORY"
      find "$RUNTIME_DIRECTORY" -exec touch -h -d @0 {} +
      exec hexagonrpcd -f /dev/fastrpc-adsp -d adsp -s -R "$RUNTIME_DIRECTORY"
    '';
  };

  busctl = "${config.systemd.package}/bin/busctl";
  inputManager = "org.shadowblip.InputPlumber /org/shadowblip/InputPlumber/Manager org.shadowblip.InputManager";
in
{
  services = {
    inputplumber.package = inputplumber;
    udev.extraRules = ''
      SUBSYSTEM=="misc", KERNEL=="fastrpc-adsp", TAG+="systemd"
    '';
  };

  environment.systemPackages = [ libssc ];

  systemd.services = {
    hexagonrpcd-adsp-sensorspd = {
      description = "Serve the files of the ADSP sensors process through FastRPC";
      wantedBy = [ fastrpcDevice ];
      bindsTo = [ fastrpcDevice ];
      after = [ fastrpcDevice ];
      serviceConfig = {
        ExecStart = lib.getExe sensorsProcess;
        RuntimeDirectory = "hexagonrpcd-adsp-sensorspd";
      };
    };

    inputplumber.environment = {
      INPUTPLUMBER_FASTRPC = "1";
      SUSPEND_TARGET_DEVICES_ON_SLEEP = "0";
    };

    inputplumber-suspend = {
      description = "Suspend the InputPlumber source devices across system sleep";
      before = [ "sleep.target" ];
      wantedBy = [ "sleep.target" ];
      unitConfig.StopWhenUnneeded = true;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "-${busctl} --timeout=5 call ${inputManager} HookSleep";
        ExecStop = "${busctl} --timeout=5 call ${inputManager} HookWake";
      };
    };
  };
}
