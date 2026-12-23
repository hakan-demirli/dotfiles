{
  config,
  host,
  lib,
  pkgs,
  ...
}:
let
  impermanenceEnabled = host.impermanence.enable or false;
in
{
  services.cliproxyapi = {
    enable = true;
    # v8.0.53 keeps Fable-only 429s model-scoped (router-for-me/CLIProxyAPI#7197);
    # older releases cool the whole credential and block every model on it.
    # v8.0.63 presents Claude Code 2.1.321, which Claude Fable 5.2 requires.
    package = pkgs.cliproxyapi.overrideAttrs (_: {
      version = "8.0.64";
      src = pkgs.fetchFromGitHub {
        owner = "router-for-me";
        repo = "CLIProxyAPI";
        tag = "v8.0.64";
        hash = "sha256-X/G9jGelmB0RUnc8Eyw5QdXmBVywz2610TknILzkV8c=";
      };
      vendorHash = "sha256-02Qqrs9lQ0kE+Tnk/SWvlkLXGSh8RQPxRawFZogRYNc=";
    });
    settings = {
      config-version = 8;
      server = {
        host = "";
        inherit (config.cluster.services.cliproxyapi) port;
      };
      access.api-keys = [ { _secret = config.sops.secrets."cliproxyapi/api-key".path; } ];
      management = {
        secret-key = "";
        disable-control-panel = true;
      };
      routing = {
        strategy = "fill-first";
        session-affinity = true;
        session-affinity-rebind-on = "quota";
        cooldown.save-cooldown-status = true;
      };
    };
  };

  environment.persistence = lib.mkIf impermanenceEnabled {
    "/persist/system".directories = [
      {
        directory = "/var/lib/cliproxyapi";
        inherit (config.services.cliproxyapi) user group;
        mode = "0700";
      }
    ];
  };

  sops.secrets."cliproxyapi/api-key" = { };

  systemd.services.cliproxyapi = {
    after = [ "sops-install-secrets.service" ];
    requires = [ "sops-install-secrets.service" ];
  };
}
