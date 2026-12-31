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
        desktop = host.remote_desktop == "desktop";
      })
      (
        lib.filterAttrs (
          id: host:
          id != facts.id
          && host.state != "retired"
          && (inventory.hostToCluster.${id} or null) == facts.cluster
          && host.remote_desktop != null
        ) inventory.hosts
      );

  home = config.home.homeDirectory;
  data = "${config.xdg.dataHome}/game-library";
  program = name: "/run/current-system/sw/bin/${name}";
  steamPictures = "https://shared.steamstatic.com/store_item_assets";
  nintendoGames = "https://searching.nintendo-europe.com/en/select?wt=json&fl=fs_id,title,date_from,system_names_txt,image_url_h2x1_s,image_url_h16x9_s,image_url_sq_s";
  thumbnails = "libretro-thumbnails";
  urlJson = value: lib.escapeURL (builtins.toJSON value);

  # The PC games have a folder here, and each emulated system has one next to it.
  games = "${home}/Desktop/Games";
  systems = map (
    system:
    system
    // {
      directory = "${games}/${system.id}";
      emulator = [ (program (lib.head system.emulator)) ] ++ lib.tail system.emulator;
    }
  ) (import ./game_systems.nix);

  # An app without gamepad input starts with the controls of a mouse and a keyboard.
  desktopApps = [
    {
      title = "Firefox";
      command = [ (lib.getExe config.programs.firefox.finalPackage) ];
      icon = "public";
      controls = "desktop";
    }
    {
      title = "Terminal";
      command = [ (program "kitty") ];
      icon = "terminal";
      controls = "desktop";
    }
  ];

  # The emulators themselves, for their settings, firmware and installed games.
  emulators =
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
      pkgs.glib
      pkgs.jq
      pkgs.moonlight-qt
      pkgs.openssh
      pkgs.systemd
      pkgs.tailscale
    ];
    text = ''
      usage() {
        echo "Usage: stream-game start HOST TITLE | stop HOST | share HOST" >&2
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
      remote() {
        ssh -o BatchMode=yes -o Compression=no -o ConnectTimeout=10 \
          -o ServerAliveInterval=5 -o ServerAliveCountMax=3 "$host" "$@"
      }
      # The game draws on the host, so its MangoHud takes the settings of this
      # device, and its screen the refresh rate. $1 runs on the host before that.
      share() {
        local rate
        rate=$(hyprctl monitors -j | jq '.[0].refreshRate | round')
        { cat ${data}/mangohud.conf 2> /dev/null || echo no_display; } \
          | remote "$1 && { rd-hud.sh; rd-rate.sh $rate; true; }"
      }
      # The home screen shows the status lines on the card of the game, and the
      # last error line when the stream does not start or the connection is lost.
      exec {home}>&1
      status() { echo "status: $1" >&"$home"; }
      # The exit status of a stream that did not reach its host or lost it. The
      # host can have the game open, so only the user ends it then.
      lost=75
      fail() {
        echo "error: $1" >&2
        exit "$lost"
      }

      # The host stops in a unit of its own, so the game is over when the stream
      # ends and not when the host has stopped.
      stop="stream-stop-$id.service"
      case $action in
        stop)
          (($# == 2)) || usage
          # systemd gives the exit status of the stream to its release command.
          # A lost host keeps the game, so the next stream goes back to it. The
          # home screen ends a stream with SIGUSR1 when the user leaves it: that
          # also ends Moonlight, which would end the game if it could end itself.
          case ''${EXIT_STATUS:-} in
            "$lost" | USR1) exit 0 ;;
          esac
          exec systemd-run --user --collect --quiet --unit="$stop" \
            ssh -o BatchMode=yes -o ConnectTimeout=10 "$host" rd-stop.sh
          ;;
        share)
          (($# == 2)) || usage
          share true
          exit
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

      wake() { share "rd-start.sh > /dev/null"; }

      status "Waking $id"
      wake || fail "$id did not answer."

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
        option=--absolute-mouse
      else
        option=--quit-after
      fi
      # The host is in the network of this device when they talk over private addresses.
      nearby() {
        tailscale status --json \
          | jq -e --arg name "$host." 'any(.Peer[]; .DNSName == $name
            and (.CurAddr | test("^(10|192[.]168|172[.](1[6-9]|2[0-9]|3[01]))[.]|^[[]f[de]")))' > /dev/null
      }
      # The data rate in kbit/s: in the network of the host the most that the video
      # decoder keeps up with at 120 frames a second, and half of what another
      # network carries now, which leaves room for its bad moments.
      bitrate() {
        local most=100000 least=5000 bytes rate
        if nearby; then
          echo "$most"
          return
        fi
        status "Measuring the network"
        bytes=$(remote "timeout 1 cat /dev/urandom" 2> /dev/null | wc -c) || true
        # The first packets can go over a relay until the devices find each other.
        if nearby; then
          echo "$most"
          return
        fi
        rate=$((bytes * 8 / 1000 / 2))
        echo "$((rate < least ? least : rate > most ? most : rate))"
      }
      # The frame rate of a stream is only its limit: the host sends a frame when
      # its screen has a new one, and that screen follows the panel.
      frames=$(hyprctl monitors -j | jq '[.[0].availableModes[] | capture("@(?<rate>[0-9.]+)").rate | tonumber] | max | round')

      # Streams until the stream ends, and fails when it lost the host. Moonlight
      # shows a message and waits then, but its log tells why the connection
      # ended: 0 is the end that the user or the host asked for. No stream
      # survives the sleep of this device, so its end does not wait for Moonlight.
      stream() {
        local line code rate moonlight result=0
        rate=$(bitrate)
        while true; do
          # shellcheck disable=SC2086
          code=0
          IFS= read -r ''${limit:+-t "$limit"} line || code=$?
          if ((code > 128)); then
            line=late
          elif ((code > 0)); then
            break
          fi
          case $line in
            "moonlight "*) moonlight=''${line#moonlight } ;;
            *"Video stream is "*) limit= ;;
            *"Connection terminated: 0") ;;
            *"Connection terminated: "* | *"PrepareForSleep (false,)" | late)
              limit=
              if ((result == 0)); then
                result=1
                status "Reconnecting to $id"
                # Moonlight would end the game of the host if it could end itself.
                kill -KILL "$moonlight" 2> /dev/null || true
              fi
              ;;
          esac
        done < <(
          gdbus monitor --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 2> /dev/null &
          monitor=$!
          moonlight stream "$host" "$title" "$option" --fps "$frames" --bitrate "$rate" 2>&1 > /dev/null &
          echo "moonlight $!"
          wait "$!" || true
          kill "$monitor"
        )
        return "$result"
      }
      # The network of this device needs some time after its sleep.
      reach() {
        local deadline=$((SECONDS + 120))
        until wake 2> /dev/null; do
          ((SECONDS < deadline)) || return 1
          sleep 1
        done
      }

      # The seconds without a line in which a stream that starts again gives up.
      # The home screen has its own limit for the first start.
      limit=
      drops=0
      started=$SECONDS
      until stream; do
        if ((SECONDS - started > 60)); then
          drops=0
        fi
        if ((++drops > 5)) || ! reach; then
          fail "The connection to $id was lost."
        fi
        limit=20
        started=$SECONDS
      done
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
            # The pictures from the stores, in one folder for each game of
            # a store. They come again when they are gone.
            pictures = "${data}/pictures";
            # The game of each store for a title: the ones that the user
            # chose, and the ones that the searches found.
            matches = "${data}/matches.json";
            games = "${games}/pc";
            shell = lib.getExe pkgs.bash;
            stream = lib.getExe streamGame;
            # A store gets one request in this number of seconds, and a sync
            # asks the stores about this number of new games. The stores do
            # not tell their limits, so these are far below what they accept.
            pace = 1;
            budget = 50;
            steam = {
              # Steam answers with the apps that are like this title, with
              # their names in one language and from one store, so the answer
              # is the same in every place.
              search = "https://store.steampowered.com/api/storesearch/?term={title}&l=english&cc=US";
              # Steam answers with the names and the pictures of these apps.
              items = "https://api.steampowered.com/IStoreBrowseService/GetItems/v1?input_json={input}";
              picture = "${steamPictures}/{path}";
              # The Steam client gets the info of an app, which tells the
              # files of its logo, from one of these servers over a web
              # socket.
              servers = "https://api.steampowered.com/ISteamDirectory/GetCMListForConnect/v1/?cellid=0&format=json";
              socket = "wss://{endpoint}/cmsocket/";
              # Without the info, an app has its logo here in two sizes, in
              # one or not at all. The first address that answers gives the
              # picture.
              logo = map (file: "${steamPictures}/steam/apps/{id}/${file}") [
                "logo_2x.png"
                "logo.png"
              ];
            };
            nintendo = {
              search = "${nintendoGames}&q={title}&fq=type:GAME&rows=10";
              games = "${nintendoGames}&q=*&fq=fs_id:({ids})&rows={count}";
              # The store has no logos. The thumbnails of RetroArch have the
              # logos of the games of the old systems, in one repository for
              # each system. The store gives a system this name.
              thumbnails = {
                "Nintendo Entertainment System" = "Nintendo_-_Nintendo_Entertainment_System";
                "Super Nintendo Entertainment System" = "Nintendo_-_Super_Nintendo_Entertainment_System";
                "Nintendo 64" = "Nintendo_-_Nintendo_64";
                "Nintendo GameCube" = "Nintendo_-_GameCube";
                "Wii" = "Nintendo_-_Wii";
                "Wii U" = "Nintendo_-_Wii_U";
                "Game Boy" = "Nintendo_-_Game_Boy";
                "Game Boy Color" = "Nintendo_-_Game_Boy_Color";
                "Game Boy Advance" = "Nintendo_-_Game_Boy_Advance";
                "Nintendo DS" = "Nintendo_-_Nintendo_DS";
                "Nintendo 3DS" = "Nintendo_-_Nintendo_3DS";
              };
              names = "https://api.github.com/repos/${thumbnails}/{system}/git/trees/master?recursive=1";
              logo = "https://raw.githubusercontent.com/${thumbnails}/{system}/master/{path}";
            };
            playstation = {
              search = "https://store.playstation.com/store/api/chihiro/00_09_000/tumbler/US/en/999/{title}?suggested_size=5&mode=game";
              # The store answers a question that it knows by this number.
              product = "https://web.np.playstation.com/api/graphql/v1/op?operationName=metGetProductById&variables=${
                lib.replaceStrings [ (lib.escapeURL "{id}") ] [ "{id}" ] (urlJson {
                  productId = "{id}";
                })
              }&extensions=${
                urlJson {
                  persistedQuery = {
                    version = 1;
                    sha256Hash = "a128042177bd93dd831164103d53b73ef790d56f51dae647064cb8f9d9fc9d1a";
                  };
                }
              }";
              headers = {
                content-type = "application/json";
                x-psn-store-locale-override = "en-US";
              };
            };
            gog = {
              search = "https://catalog.gog.com/v1/catalog?query=like:{title}&limit=10&productType=in:game,pack";
              game = "https://api.gog.com/v2/games/{id}";
            };
            programs = desktopApps ++ emulators;
            inherit systems;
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
