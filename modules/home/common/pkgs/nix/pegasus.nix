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
        pkgs.coreutils
        pkgs.libnotify
        pkgs.moonlight-qt
        pkgs.openssh
      ];
      text = ''
        host=${tailnet.fqdn id}
        remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" "$@"; }
        fail() {
          notify-send --app-name=Streaming "Streaming from ${id} failed" "$1"
          exit 1
        }

        notify-send --app-name=Streaming "Starting ${id}"
        remote rd-start.sh > /dev/null || fail "${id} could not start its remote desktop."
        trap 'remote rd-stop.sh > /dev/null' EXIT

        # Moonlight lists the apps of paired hosts only.
        if ! moonlight list "$host" > /dev/null 2>&1; then
          pin=$(shuf -i 1000-9999 -n 1)
          moonlight pair "$host" --pin "$pin" > /dev/null 2>&1 &
          pairing=$!
          if ! remote rd-pair.sh "$pin" ${facts.id} > /dev/null; then
            kill "$pairing" 2> /dev/null || true
            fail "${id} did not accept the pairing."
          fi
          wait "$pairing" || fail "Moonlight could not pair with ${id}."
        fi

        moonlight > /dev/null 2>&1 || true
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
