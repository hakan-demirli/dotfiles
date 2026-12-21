{
  address,
  listenAddress,
  port,
}:
{
  config,
  lib,
  pkgs,
  inputs,
  facts,
  ...
}:
let
  supportedMajorVersion = "2";
  opencodePackage = pkgs.opencode;

  urlOf = host: "http://${if lib.hasInfix ":" host then "[${host}]" else host}:${toString port}";
  serverUrl = urlOf address;
  listenUrl = urlOf listenAddress;

  serviceEnvFile = "${config.home.homeDirectory}/.config/secrets/environment";
  commonServiceEnv = [
    "PATH=${config.home.homeDirectory}/.local/bin:${config.home.profileDirectory}/bin:/run/current-system/sw/bin"
  ];

  opencodeConfigDir = ../../config/opencode;
  opencodeCliSettings = opencodeConfigDir + "/cli.json";
  proxyUrl = (import ../../lib.nix).serviceUrl inputs "cliproxyapi";
  proxyApiKey = lib.optionalAttrs (config.sops.secrets ? "cliproxyapi/api-key") {
    apiKey = "{file:${config.sops.secrets."cliproxyapi/api-key".path}}";
  };
  opencodeSettings = (pkgs.formats.json { }).generate "opencode.json" (
    lib.recursiveUpdate (lib.importJSON (opencodeConfigDir + "/opencode.json")) {
      providers = {
        proxy-anthropic.settings = proxyApiKey // {
          baseURL = "${proxyUrl}/v1";
        };
        proxy-openai.settings = proxyApiKey // {
          baseURL = "${proxyUrl}/v1";
        };
        proxy-google.settings = proxyApiKey // {
          baseURL = "${proxyUrl}/v1beta";
        };
      };
    }
  );
  opencodeConfigEntries = lib.mapAttrsToList (name: _type: {
    inherit name;
    path = if name == "opencode.json" then opencodeSettings else opencodeConfigDir + "/${name}";
  }) (removeAttrs (builtins.readDir opencodeConfigDir) [ "cli.json" ]);
  opencodeConfig = pkgs.linkFarm "opencode-config" opencodeConfigEntries;

  requireServerPassword = pkgs.writeShellApplication {
    name = "opencode-require-server-password";
    text = ''
      if [[ -z "''${OPENCODE_SERVER_PASSWORD:-}" ]]; then
        echo "opencode-serve: OPENCODE_SERVER_PASSWORD is unset, refusing to serve unauthenticated on ${listenUrl}" >&2
        exit 1
      fi
    '';
  };

  renewServer = pkgs.writeShellApplication {
    name = "opencode-serve-renew";
    runtimeInputs = [
      opencodePackage
      pkgs.coreutils
      pkgs.jq
      pkgs.systemd
    ];
    text = ''
      server() {
        systemctl --user show --property MainPID --value opencode-serve.service
      }

      api() {
        opencode api --server ${lib.escapeShellArg serverUrl} get "$1"
      }

      # An agent that waits for a command in the background is not active, but it needs the server.
      idle() {
        local agents commands
        agents=$(api /api/session/active | jq '.data | length') || return 1
        commands=$(api /api/experimental/job | jq '[.data[] | select(.status == "running")] | length') || return 1
        (( agents + commands == 0 ))
      }

      # A restart stops every agent that runs, and the agent does not continue by itself.
      stale=$(server)
      quiet=0
      while [[ "$(server)" == "$stale" ]] && (( quiet < 3 )); do
        if idle; then
          quiet=$((quiet + 1))
        else
          quiet=0
        fi
        sleep 10
      done

      if [[ "$(server)" == "$stale" ]]; then
        systemctl --user restart opencode-serve.service
      fi
    '';
  };
in
{
  assertions = [
    {
      assertion = lib.versions.major opencodePackage.version == supportedMajorVersion;
      message = "opencode ${opencodePackage.version} is not major version ${supportedMajorVersion}. A major release breaks the plugin and server APIs, so review opencode.json and the plugins before raising supportedMajorVersion.";
    }
  ];

  home = {
    packages = [ opencodePackage ];
    sessionVariables = lib.optionalAttrs ((import ../../lib.nix).allowsPersonalData facts) {
      OPENCODE_URL = serverUrl;
    };

    activation.configureOpencodeCli = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run install -d -m 700 ${lib.escapeShellArg "${config.xdg.configHome}/opencode"}
      if [[ ! -v DRY_RUN ]]; then
        settings=${lib.escapeShellArg "${config.xdg.configHome}/opencode/cli.json"}
        previous="$settings"
        if [[ ! -f "$previous" ]]; then
          previous=${pkgs.writeText "opencode-empty-cli.json" "{}"}
        fi
        next="$(mktemp "$settings.XXXXXX")"
        if ${pkgs.jq}/bin/jq -s '.[0] * .[1]' "$previous" ${opencodeCliSettings} > "$next"; then
          chmod 600 "$next"
          mv -f "$next" "$settings"
        else
          rm -f "$next"
          exit 1
        fi
      fi
    '';
  };

  xdg.configFile.opencode = lib.mkIf (opencodeConfigEntries != [ ]) {
    source = opencodeConfig;
    recursive = true;
  };

  systemd.user.services = lib.mkIf ((import ../../lib.nix).allowsPersonalData facts) {
    opencode-serve = {
      Unit = {
        Description = "OpenCode node server on ${listenUrl}";
        Wants = [ "sops-nix.service" ];
        After = [ "sops-nix.service" ];
        X-Restart-Triggers = [ "${opencodeConfig}" ];
        X-SwitchMethod = "reload";
      };
      Service = {
        Type = "simple";
        EnvironmentFile = serviceEnvFile;
        Environment = commonServiceEnv;
        ExecStartPre = "${requireServerPassword}/bin/opencode-require-server-password";
        ExecStart = "${opencodePackage}/bin/opencode serve --hostname ${listenAddress} --port ${toString port}";
        ExecReload = "${pkgs.systemd}/bin/systemctl --user start --no-block opencode-serve-renew.service";
        Restart = "always";
        RestartSec = 10;
        RestartSteps = 5;
        RestartMaxDelaySec = 300;
      };
      Install.WantedBy = [ "default.target" ];
    };

    opencode-serve-renew = {
      Unit = {
        Description = "Restart the OpenCode server when no agent runs";
        X-SwitchMethod = "keep-old";
      };
      Service = {
        Type = "exec";
        EnvironmentFile = serviceEnvFile;
        ExecStart = "${renewServer}/bin/opencode-serve-renew";
      };
    };
  };
}
