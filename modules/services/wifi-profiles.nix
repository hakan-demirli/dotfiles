{
  config,
  lib,
  pkgs,
  inputs,
  host,
  owner,
  ...
}:
let
  cfg = config.services.wifiProfiles;
  metricsDirectory = "/var/lib/prometheus-node-exporter-textfiles";
  exportMetrics = config.services.prometheus.exporters.node.enable;
  wifiNetworks = lib.fileset.toSource {
    root = ./.;
    fileset = ./wifi_networks.py;
  };

  # An encrypted document still shows the names of its fields, so an enterprise
  # network that does not check its server fails the build, not the boot.
  sopsFile =
    pkgs.runCommand "wifi-networks.yaml"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.remarshal
        ];
        document = builtins.path {
          path = cfg.sopsFile;
          name = "wifi-networks-unchecked.yaml";
        };
      }
      ''
        remarshal -if yaml -of json "$document" | python3 ${wifiNetworks}/wifi_networks.py
        cp "$document" "$out"
      '';

  installProfiles = pkgs.writeShellApplication {
    name = "install-wifi-profiles";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.networkmanager
      pkgs.python3
      pkgs.remarshal
      pkgs.sops
    ];
    text = ''
      set -euo pipefail
      umask 077

      key_file=${lib.escapeShellArg cfg.keyFile}
      sops_file=${lib.escapeShellArg sopsFile}
      output_dir=${lib.escapeShellArg cfg.profilesDirectory}

      if [[ ! -s "$key_file" ]]; then
        echo "wifi-profiles: identity is missing: $key_file" >&2
        exit 1
      fi

      staging="$RUNTIME_DIRECTORY/staging"
      rm -rf "$staging"
      mkdir -p "$staging"
      trap 'rm -rf "$staging"' EXIT

      SOPS_AGE_KEY_FILE="$key_file" sops --decrypt "$sops_file" \
        | remarshal -if yaml -of json > "$staging/networks.json"

      managed=$(PYTHONPATH=${wifiNetworks} python3 ${./wifi-profiles.py} \
        --networks "$staging/networks.json" \
        --out-dir "$staging/profiles" 2>&1 >/dev/null \
        | grep -E '^[0-9a-f-]{36}$' || true)

      install -d -m 0700 "$output_dir"
      for f in "$staging/profiles"/*.nmconnection; do
        uuid="$(basename "$f" .nmconnection)"
        install -m 0600 "$f" "$output_dir/wifi-profiles-$uuid.nmconnection"
      done

      for existing in "$output_dir"/wifi-profiles-*.nmconnection; do
        [[ -e $existing ]] || continue
        uuid="$(basename "$existing" .nmconnection)"
        uuid="''${uuid#wifi-profiles-}"
        grep -qxF "$uuid" <<< "$managed" || rm -f "$existing"
      done

      nmcli connection reload
    '';
  };

  untracked = pkgs.writeShellApplication {
    name = "wifi-untracked";
    runtimeInputs = [
      pkgs.networkmanager
      pkgs.python3
    ];
    text = ''
      exec python3 ${./wifi-untracked.py} "$@"
    '';
  };
in
{
  options.services.wifiProfiles = {
    enable = lib.mkEnableOption "sops-backed NetworkManager Wi-Fi profiles";

    sopsFile = lib.mkOption {
      type = lib.types.path;
      default = inputs.self + /secrets/wifi/networks.yaml;
      defaultText = lib.literalExpression "inputs.self + /secrets/wifi/networks.yaml";
      description = "Canonical Wi-Fi document. Networks are enumerated from it.";
    };

    keyFile = lib.mkOption {
      type = lib.types.str;
      default = "/home/${owner.username}/.config/sops/age/wifi.key";
      defaultText = lib.literalExpression ''"/home/''${owner.username}/.config/sops/age/wifi.key"'';
      description = "age identity able to decrypt sopsFile. It defaults to the key of the host owner.";
    };

    profilesDirectory = lib.mkOption {
      type = lib.types.str;
      default = "/run/NetworkManager/system-connections";
      description = "Where rendered profiles are installed.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ untracked ];

    systemd = {
      services = {
        wifi-profiles = {
          description = "Install SOPS-backed NetworkManager profiles";
          wantedBy = [ "multi-user.target" ];
          requires = [ "NetworkManager.service" ];
          after = [ "NetworkManager.service" ];
          restartTriggers = [ sopsFile ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            RuntimeDirectory = "wifi-profiles";
            RuntimeDirectoryMode = "0700";
            ExecStart = lib.getExe installProfiles;
          };
        };

        wifi-untracked-metrics = lib.mkIf exportMetrics {
          description = "Export Wi-Fi networks that the SOPS document does not declare";
          wantedBy = [ "wifi-profiles.service" ];
          after = [ "wifi-profiles.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${lib.getExe untracked} --host ${host.id} --metrics ${metricsDirectory}/fleet-wifi-untracked.prom";
          };
        };
      };

      timers.wifi-untracked-metrics = lib.mkIf exportMetrics {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "5m";
          OnCalendar = "weekly";
          Persistent = true;
        };
      };
    };
  };
}
