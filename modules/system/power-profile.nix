{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.powerProfile;

  modes = [
    "turbo"
    "balanced"
    "silent"
  ];

  mkRootScript =
    args:
    pkgs.writeShellApplication (
      args
      // {
        inheritPath = false;
        bashOptions = [
          "nounset"
          "pipefail"
        ];
      }
    );

  backend = mkRootScript {
    name = "power-profile-backend";
    inherit (cfg) runtimeInputs;
    text = builtins.readFile cfg.backend;
  };

  forgetProfile = mkRootScript {
    name = "power-profile-forget";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      if [[ -e /run/power-profile/state ]]; then
        printf 'unknown\n' > /run/power-profile/state
      fi
    '';
  };

  powerProfile = mkRootScript {
    name = "power-profile";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.util-linux
    ];
    runtimeEnv.POWER_PROFILE_BACKEND = lib.getExe backend;
    text = builtins.readFile ./power-profile.sh;
  };
in
{
  options.hardware.powerProfile = {
    backend = lib.mkOption {
      type = lib.types.path;
      description = ''
        Board script behind power-profile. It implements `apply MODE`,
        `status`, `rpm`, `commands`, `run COMMAND...` and `help`, and may
        implement `state`, which prints the board state as one JSON object.
        power-profile holds the lock and runs it as root, except for state,
        rpm, commands and help. For state and run, POWER_PROFILE_MODE holds
        the last applied profile: turbo, balanced, silent, stock or unknown.
        power-profile itself sets the charge limit of any battery with
        charge_control_end_threshold.
      '';
    };

    runtimeInputs = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = "Packages on the PATH of the board script. It inherits no other PATH.";
    };

    passwordlessCommands = lib.mkOption {
      type = lib.types.listOf (lib.types.strMatching "^[a-z][a-z0-9-]*$");
      default = [ ];
      description = ''
        Board commands that wheel users may run with any arguments and
        without a password. The board script must reject arguments it does
        not expect.
      '';
    };
  };

  config = {
    environment.systemPackages = [ powerProfile ];

    security.sudo.extraRules = [
      {
        groups = [ "wheel" ];
        commands =
          map
            (command: {
              command = "${lib.getExe powerProfile} ${command}";
              options = [
                "NOPASSWD"
                "NOSETENV"
              ];
            })
            (
              [ "status" ]
              ++ modes
              ++ map (command: "${command} *") ([ "charge-limit" ] ++ cfg.passwordlessCommands)
            );
      }
    ];

    systemd.tmpfiles.rules = [ "d /run/power-profile 0755 root root -" ];

    services.udev.extraRules = lib.mkIf config.services.tlp.enable ''
      SUBSYSTEM=="power_supply", ATTR{type}=="Mains", ACTION=="change", RUN+="${lib.getExe forgetProfile}"
    '';
  };
}
