{
  config,
  facts,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (inputs.self.lib) inventory tailnet;

  metafile = import ./pegasus-metafile.nix {
    inherit lib;
    inherit (pkgs) bash;
  };

  streamingHosts = lib.attrNames (
    lib.filterAttrs (
      id: host:
      id != facts.id
      && host.state != "retired"
      && (inventory.hostToCluster.${id} or null) == facts.cluster
      && lib.elem (host.labels.sunshine or "false") [
        "true"
        "headless"
      ]
    ) inventory.hosts
  );

  stream =
    id:
    pkgs.writeShellApplication {
      name = "stream-${id}";
      runtimeInputs = [
        pkgs.moonlight-qt
        pkgs.openssh
      ];
      text = ''
        host=${tailnet.fqdn id}
        ssh -o ConnectTimeout=10 "$host" rd-start.sh
        moonlight || true
        ssh -o ConnectTimeout=10 "$host" rd-stop.sh
      '';
    };

  streamingMetafile = ''
    collection: Streaming
    launch: systemd-run --user --scope --collect --quiet --slice=app.slice --description={file.basename} -- "{file.path}"
  ''
  + lib.concatMapStrings (id: ''

    game: ${id}
    file: ${lib.getExe (stream id)}
  '') streamingHosts;
in
{
  home.packages = [ pkgs.pegasus-frontend ];

  # The launcher is the home screen of the handheld, so it comes back when it exits.
  systemd.user.services.pegasus = {
    Unit = {
      Description = "Pegasus game launcher";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      Type = "exec";
      ExecStart = lib.getExe pkgs.pegasus-frontend;
      Restart = "always";
      RestartSec = "1";
    };
  };

  xdg.configFile = {
    "pegasus-frontend/metafiles/games.metadata.pegasus.txt".text =
      metafile "${config.home.homeDirectory}/Desktop/Games";
  }
  // lib.optionalAttrs (streamingHosts != [ ]) {
    "pegasus-frontend/metafiles/streaming.metadata.pegasus.txt".text = streamingMetafile;
  };
}
