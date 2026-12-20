{
  config,
  inputs,
  lib,
  pkgs,
  host,
  ...
}:
let
  sopsFiles = {
    fleet = builtins.path {
      path = inputs.self + /secrets/system.yaml;
      name = "system.yaml";
    };
    host = builtins.path {
      path = inputs.self + "/secrets/hosts/${host.id}.yml";
      name = "${host.id}.yml";
    };
  };
  tailscaleSopsFile = builtins.path {
    path = inputs.self + /secrets/bootstrap/tailscale.yaml;
    name = "tailscale.yaml";
  };

  cfg = config.services.sops;
  personalKeyPath = "/root/.ssh/id_ed25519_proton";
  hostKeyFile =
    (lib.findFirst (key: key.type == "ed25519")
      (throw "services.sops: host '${host.id}' has no ed25519 SSH host key to decrypt its secrets")
      config.services.openssh.hostKeys
    ).path;
  identityFile =
    {
      fleet = cfg.ageKeyFile;
      host = hostKeyFile;
    }
    .${cfg.scope};
  tailscaleAuthKeyPath = "/run/tailscale-bootstrap/preauth-key";

  installTailscaleBootstrap = pkgs.writeShellApplication {
    name = "install-tailscale-bootstrap-secret";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.sops
    ];
    text = ''
      key_file=${lib.escapeShellArg cfg.bootstrap.tailscaleKeyFile}
      output_file=${lib.escapeShellArg tailscaleAuthKeyPath}
      rm -f "$output_file"

      if [[ ! -s "$key_file" ]]; then
        echo "warning: optional Tailscale bootstrap key is missing: $key_file" >&2
        echo "warning: automatic Headscale enrollment is disabled" >&2
        exit 0
      fi

      staged="$(mktemp "$(dirname "$output_file")/.preauth-key.XXXXXX")"
      trap 'rm -f "$staged"' EXIT

      if ! SOPS_AGE_KEY_FILE="$key_file" sops --decrypt \
        --extract ${lib.escapeShellArg ''["headscale"]["bootstrap-preauth-key"]''} \
        ${tailscaleSopsFile} > "$staged"; then
        echo "warning: optional Tailscale bootstrap secret could not be decrypted" >&2
        echo "warning: automatic Headscale enrollment is disabled" >&2
        exit 0
      fi

      if [[ ! -s "$staged" ]]; then
        echo "warning: optional Headscale bootstrap preauth key is empty" >&2
        echo "warning: automatic Headscale enrollment is disabled" >&2
        exit 0
      fi

      chmod 0400 "$staged"
      mv -f "$staged" "$output_file"
      trap - EXIT
    '';
  };
in
{
  imports = [ ./bootstrap-authentication.nix ];

  options.services.sops = {
    scope = lib.mkOption {
      type = lib.types.enum [
        "fleet"
        "host"
      ];
      default = inputs.self.lib.secretScope host;
      readOnly = true;
      description = ''
        Which secrets the host decrypts. It follows the ownership class of the host.

        "fleet"
            secrets/system.yaml with the shared system identity at ageKeyFile.
            It holds the personal SSH key and every fleet service secret.

        "host"
            Only secrets/hosts/<id>.yml, with the ed25519 SSH host key.
            A host that may not hold personal data, such as a borrowed
            host, must not hold the shared identity.
      '';
    };
    ageKeyFile = lib.mkOption {
      type = lib.types.str;
      default = "/persist/system/var/lib/sops-nix/key.txt";
    };
    bootstrap.tailscaleKeyFile = lib.mkOption {
      type = lib.types.str;
      default = "/persist/system/var/lib/sops-nix/bootstrap-tailscale.key";
      description = "Optional age identity used only for the Headscale bootstrap preauth key.";
    };
  };

  config = {
    sops = {
      defaultSopsFile = sopsFiles.${cfg.scope};
      defaultSopsFormat = "yaml";
      age =
        {
          fleet.keyFile = cfg.ageKeyFile;
          host.sshKeyPaths = [ hostKeyFile ];
        }
        .${cfg.scope};
      useSystemdActivation = true;

      secrets =
        lib.optionalAttrs config.services.munge.enable {
          "munge-key" = {
            owner = "munge";
            group = "munge";
            path = "/etc/munge/munge.key";
            mode = "0400";
          };
        }
        // lib.optionalAttrs (cfg.scope == "fleet") {
          "ssh/id_ed25519_proton" = {
            owner = "root";
            path = personalKeyPath;
            mode = "0600";
          };
        };
    };

    system.activationScripts.warnMissingSopsKey = lib.mkIf (cfg.scope == "fleet") (
      lib.stringAfter [ "specialfs" ] ''
        if [[ ! -s ${lib.escapeShellArg cfg.ageKeyFile} ]]; then
          echo "warning: SOPS age key ${cfg.ageKeyFile} is missing. Run: nix run path:.#deploy-system-secrets" >&2
        fi
      ''
    );

    services.tailscale = {
      useAuthKey = lib.mkForce false;
      authKeyFile = tailscaleAuthKeyPath;
    };

    systemd.services = {
      sops-install-secrets.unitConfig.AssertFileNotEmpty = identityFile;

      tailscale-bootstrap-secret = {
        description = "Decrypt the optional Headscale bootstrap preauth key";
        wantedBy = [ "multi-user.target" ];
        before = [ "tailscaled-autoconnect.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          RuntimeDirectory = "tailscale-bootstrap";
          RuntimeDirectoryMode = "0700";
          ExecStart = "${installTailscaleBootstrap}/bin/install-tailscale-bootstrap-secret";
          StandardOutput = "journal+console";
          StandardError = "journal+console";
        };
      };

      tailscaled-autoconnect = {
        requires = [ "tailscale-bootstrap-secret.service" ];
        after = [ "tailscale-bootstrap-secret.service" ];
        unitConfig.ConditionPathExists = tailscaleAuthKeyPath;
      };
    };

    systemd.tmpfiles.rules =
      {
        fleet = [ "d /root/.ssh 0700 root root -" ];
        host = [
          "r ${cfg.ageKeyFile}"
          "r ${personalKeyPath}"
        ];
      }
      .${cfg.scope};
  };
}
