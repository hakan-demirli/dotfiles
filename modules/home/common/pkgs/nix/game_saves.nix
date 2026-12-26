{
  remote,
  onCalendar ? "*:0/30",
}:
{
  config,
  facts,
  lib,
  pkgs,
  ...
}:
let
  gameSaves = pkgs.writeShellApplication {
    name = "game-saves";
    runtimeInputs = [
      pkgs.git
      pkgs.libnotify
      pkgs.python3
      config.homeSops.bootstrap
    ];
    text = ''
      exec python3 ${../bin/game_saves.py} \
        --games ${lib.escapeShellArg "${config.home.homeDirectory}/Desktop/Games"} \
        --remote ${lib.escapeShellArg remote} \
        --device ${lib.escapeShellArg facts.id} \
        --left-out ${./src/game_saves_left_out} \
        --eden ${lib.escapeShellArg "${config.xdg.dataHome}/eden"} \
        --cards ${lib.escapeShellArg "${config.xdg.configHome}/ARMSX2/memcards"}
    '';
  };
in
{
  home.packages = [ gameSaves ];

  systemd.user = {
    # game-run starts this before and after a game. The timer is for a game that
    # ended without it, and for a device that had no network.
    services.game-saves = {
      Unit = {
        Description = "Exchange the saves of the games with the other devices";
        Wants = [ "sops-nix.service" ];
        After = [ "sops-nix.service" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = "${gameSaves}/bin/game-saves";
        TimeoutStartSec = 300;
      };
    };
    timers.game-saves = {
      Unit.Description = "Timer for game-saves";
      Timer = {
        OnStartupSec = "1min";
        OnCalendar = onCalendar;
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };
}
