{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (inputs.self.lib) intent;

  desired = pkgs.writeText "headscale-tags.json" (
    builtins.toJSON {
      tags = lib.filterAttrs (_: tags: tags != [ ]) intent.hostPolicyTags;
      inherit (intent.tags) exitNode;
    }
  );

  applyTags = pkgs.writeShellApplication {
    name = "headscale-tags";
    runtimeInputs = [
      config.services.headscale.package
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      nodes="$(headscale nodes list --output json)"

      # A node that waits for its promotion has only the tag of the bootstrap.
      # Its name is what it says about itself, so an administrator promotes it.
      jq -r --slurpfile desired ${desired} '
        .[]
        | (.given_name // .name) as $host
        | (.tags // []) as $current
        | select($current - ["tag:bootstrap"] != [])
        | ($desired[0].tags[$host] // empty) as $tags
        | select(($current | sort) != ($tags | sort))
        | [.id, $host, ($tags | join(","))]
        | @tsv
      ' <<< "$nodes" | while IFS=$'\t' read -r id host tags; do
        echo "$host: $tags"
        headscale nodes tag --identifier "$id" --tags "$tags"
      done

      # Headscale approves a route when a node offers it, not when the node
      # gets the tag that allows it.
      headscale nodes list --output json | jq -r --slurpfile desired ${desired} '
        .[]
        | select((.tags // []) | index($desired[0].exitNode))
        | (.approved_routes // []) as $approved
        | (.available_routes // []) as $available
        | ($available | map(select(. == "0.0.0.0/0" or . == "::/0"))) as $exit
        | select($exit - $approved != [])
        | [.id, (.given_name // .name), ($approved + $exit | unique | join(","))]
        | @tsv
      ' | while IFS=$'\t' read -r id host routes; do
        echo "$host: routes $routes"
        headscale nodes approve-routes --identifier "$id" --routes "$routes"
      done
    '';
  };
in
{
  systemd.services.headscale-tags = {
    description = "Give the tailnet nodes the tags of the inventory";
    wantedBy = [ "multi-user.target" ];
    requires = [ "headscale.service" ];
    after = [ "headscale.service" ];
    restartTriggers = [ desired ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = lib.getExe applyTags;
      User = config.services.headscale.user;
      Group = config.services.headscale.group;
      # The socket of Headscale appears after its service has started.
      Restart = "on-failure";
      RestartSec = 5;
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
    };
  };
}
