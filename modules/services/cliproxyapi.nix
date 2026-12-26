{
  config,
  pkgs,
  ...
}:
{
  services.cliproxyapi = {
    enable = true;
    package = pkgs.cliproxyapi.overrideAttrs (_: {
      version = "8.1.37";
      src = pkgs.fetchFromGitHub {
        owner = "router-for-me";
        repo = "CLIProxyAPI";
        tag = "v8.1.37";
        hash = "sha256-n90NfraLyOCEDotLa46YsgDRjtdFd9+BRGrRn1OQk2g=";
      };
      vendorHash = "sha256-0Z+YLc70yYGHhsEqqLoHCsZe5n9lIFLiRQ+yzejqDfg=";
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

  system.impermanence.persistentDirs = [
    {
      directory = "/var/lib/cliproxyapi";
      inherit (config.services.cliproxyapi) user group;
      mode = "0700";
    }
  ];

  sops.secrets."cliproxyapi/api-key" = { };

  systemd.services.cliproxyapi = {
    after = [ "sops-install-secrets.service" ];
    requires = [ "sops-install-secrets.service" ];
  };
}
