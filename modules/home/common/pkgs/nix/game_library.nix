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

  # The hosts of the cluster that stream with Sunshine. A headless host streams
  # its games only, as it has no desktop.
  streamingHosts =
    lib.mapAttrsToList
      (id: host: {
        inherit id;
        address = tailnet.fqdn id;
        desktop = (host.labels.sunshine or "false") == "true";
      })
      (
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

  home = config.home.homeDirectory;
  data = "${config.xdg.dataHome}/game-library";
  program = name: "/run/current-system/sw/bin/${name}";
  steamPicture = file: "https://shared.steamstatic.com/store_item_assets/steam/apps/{id}/${file}";

  # Every emulated system has a folder of games in ~/Games.
  systems = [
    {
      id = "switch";
      title = "Nintendo Switch";
      extensions = [
        "nsp"
        "xci"
        "nca"
        "nro"
        "nso"
      ];
      emulator = [
        (program "eden")
        "-f"
        "-g"
      ];
    }
    {
      id = "ps2";
      title = "PlayStation 2";
      extensions = [
        "iso"
        "chd"
        "cso"
        "zso"
        "gz"
        "bin"
        "elf"
      ];
      # Batch mode quits the emulator with the game.
      emulator = [
        (program "armsx2")
        "-batch"
        "-fullscreen"
        "--"
      ];
    }
  ];

  # The emulators themselves, for their settings, firmware and installed games.
  programs =
    lib.mapAttrsToList
      (title: name: {
        inherit title;
        command = [ (program name) ];
      })
      {
        Eden = "eden";
        ARMSX2 = "armsx2";
        Vita3K = "Vita3K";
      };

  streamGame = pkgs.writeShellApplication {
    name = "stream-game";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.moonlight-qt
      pkgs.openssh
      pkgs.systemd
    ];
    text = ''
      usage() {
        echo "Usage: stream-game start HOST TITLE | stop HOST" >&2
        exit 2
      }
      (($# >= 2)) || usage
      action=$1
      id=$2
      case $id in
        ${lib.concatMapStrings (host: ''
          ${host.id}) host=${host.address} ;;
        '') streamingHosts}
        *)
          echo "error: $id is not a streaming host." >&2
          exit 2
          ;;
      esac
      remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" "$@"; }
      # The home screen shows the status lines on the card of the game, and the
      # last error line when the stream does not start.
      status() { echo "status: $1"; }
      fail() {
        echo "error: $1" >&2
        exit 1
      }

      # The host stops in a unit of its own, so the game is over when the stream
      # ends and not when the host has stopped.
      stop="stream-stop-$id.service"
      case $action in
        stop)
          (($# == 2)) || usage
          exec systemd-run --user --collect --quiet --unit="$stop" \
            ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" rd-stop.sh
          ;;
        start)
          (($# == 3)) || usage
          title=$3
          ;;
        *) usage ;;
      esac

      # A host that still stops would stop the new stream too.
      while systemctl --user --quiet is-active "$stop"; do
        sleep 0.2
      done

      status "Waking $id"
      remote rd-start.sh > /dev/null || fail "$id did not answer."

      # Moonlight streams from paired hosts only. It asks the host to pair and
      # ends when the host has accepted the PIN.
      if ! moonlight list "$host" > /dev/null 2>&1; then
        status "Pairing with $id"
        pin=$(shuf -i 1000-9999 -n 1)
        moonlight pair "$host" --pin "$pin" > /dev/null 2>&1 &
        pairing=$!
        if ! remote rd-pair.sh "$pin" ${facts.id} > /dev/null; then
          kill "$pairing" 2> /dev/null || true
          fail "$id did not accept the pairing."
        fi
        wait "$pairing" || fail "Moonlight could not pair with $id."
      fi

      status "Connecting to $id"
      if [[ $title == Desktop ]]; then
        moonlight stream "$host" "$title" --absolute-mouse > /dev/null 2>&1 || true
      else
        moonlight stream "$host" "$title" --quit-after > /dev/null 2>&1 || true
      fi
    '';
  };

  gameLibrary = pkgs.writeShellApplication {
    name = "game-library";
    runtimeInputs = [
      pkgs.openssh
      pkgs.python3
    ];
    text = ''
      export GAME_LIBRARY_CONFIG=${
        pkgs.writeText "game-library.json" (
          builtins.toJSON {
            library = "${data}/library.json";
            # The pictures from Steam, in one folder for each app. They come
            # again when they are gone.
            pictures = "${data}/pictures";
            # The Steam app of each title: the ones that the user chose, and
            # the ones that the search found.
            matches = "${data}/steam.json";
            games = "${home}/Desktop/Games";
            shell = lib.getExe pkgs.bash;
            stream = lib.getExe streamGame;
            # Steam answers with the details of the app that has this id.
            steam = "https://store.steampowered.com/api/appdetails?appids={id}";
            # Steam answers with the apps that are like this title, with their
            # names in one language and from one store, so the answer is the
            # same in every place.
            search = "https://store.steampowered.com/api/storesearch/?term={title}&l=english&cc=US";
            # Steam has the wide picture and the logo of an app in two sizes or
            # in one. The first address that answers gives the picture.
            hero = map steamPicture [
              "library_hero_2x.jpg"
              "library_hero.jpg"
            ];
            logo = map steamPicture [
              "logo_2x.png"
              "logo.png"
            ];
            systems = map (system: system // { directory = "${home}/Games/${system.id}"; }) systems;
            inherit programs;
            hosts = streamingHosts;
          }
        )
      }
      exec python3 ${../bin/game_library.py} "$@"
    '';
  };
in
{
  home.packages = [ gameLibrary ];

  # The home screen reads the library that this unit writes: at the start of
  # the session and when a game ends.
  systemd.user.services.game-library = {
    Unit.Description = "List the games of this device and of the streaming hosts for the home screen";
    Service = {
      Type = "oneshot";
      ExecStart = "${lib.getExe gameLibrary} sync";
    };
  };
}
