{
  inputs,
  lib,
  pkgs,
  host,
  cluster,
  ...
}:
let
  owner = cluster.users.${host.ownership.owner}.system_account;
  userManagedHome =
    (host.impermanence.enable or false)
    && (host.impermanence.home_mode or "persist-all") == "user-managed";
  collisionResolver = pkgs.writeShellApplication {
    name = "home-generation-replay-collisions";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.findutils
    ];
    text = builtins.readFile ./home-generation-replay-collisions.sh;
  };
  upstreamReplay = pkgs.writeShellApplication {
    name = "home-generation-replay-upstream";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.findutils
    ];
    text = builtins.readFile (
      inputs.infra-lib + "/modules/system/home-storage/home-generation-replay.sh"
    );
  };
  replay = pkgs.writeShellApplication {
    name = "home-generation-replay";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      ${collisionResolver}/bin/home-generation-replay-collisions "$@"

      status=0
      ${upstreamReplay}/bin/home-generation-replay-upstream "$@" || status=$?
      if (( status == 0 )); then
        exit 0
      fi

      home=$2
      control="$home/.storage/control"
      current_target="$(readlink "$control/current" 2>/dev/null || true)"
      case "$current_target" in
        generations/*/home-storage-policy)
          generation_id="''${current_target#generations/}"
          generation_id="''${generation_id%/home-storage-policy}"
          ;;
        *) generation_id= ;;
      esac
      if [[ -n "$generation_id" && "$generation_id" != */* ]]; then
        generation="$(readlink -e "$control/generations/$generation_id" 2>/dev/null || true)"
        restored="$(readlink -e "$home/.local/state/home-manager/gcroots/current-home" 2>/dev/null || true)"
        if [[ -n "$generation" && "$restored" == "$generation" ]]; then
          echo "home-generation-replay: optional boot replay failed after restoring $generation" >&2
          exit 0
        fi
      fi
      exit "$status"
    '';
  };
in
{
  systemd.services = lib.optionalAttrs userManagedHome {
    "home-generation-replay-${owner.username}".serviceConfig.ExecStart =
      lib.mkForce "${replay}/bin/home-generation-replay ${owner.username} /home/${owner.username}";

    display-manager = {
      after = [ "home-storage-user@${toString owner.uid}.service" ];
      requires = [ "home-storage-user@${toString owner.uid}.service" ];
    };
  };
}
