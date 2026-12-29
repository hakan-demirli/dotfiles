{
  config,
  lib,
  host,
  ...
}:
let
  farm = config.services.cluster-nix-farm;
  secret = name: config.sops.secrets."nix-farm/${name}".path;
  # The cache index reads its secrets as its own user.
  cacheIndexOwner = lib.mkIf farm.scheduler.enable config.services.niks3.user;
  # Behind a home internet line, a short build waits longer for its inputs than it runs.
  homeBuilders = [
    "server-dev-1"
    "server-dev-3"
  ];
in
{
  sops.secrets = {
    "nix-farm/ca-cert" = { };
    "nix-farm/ca-key" = { };
    "nix-farm/storage-environment" = { };
    "nix-farm/cache-token".owner = cacheIndexOwner;
    "nix-serve-key" = lib.mkIf farm.scheduler.enable { owner = cacheIndexOwner; };
  };

  services.cluster-nix-farm = {
    ca = {
      certFile = secret "ca-cert";
      keyFile = secret "ca-key";
    };
    storage.environmentFile = secret "storage-environment";
    builder.buildSecondsLeast = lib.mkIf (lib.elem host.id homeBuilders) 60;
    cache = {
      apiTokenFile = secret "cache-token";
      signKeyFile = lib.mkIf farm.scheduler.enable config.sops.secrets."nix-serve-key".path;
    };
  };

  nix.custom.farmCache = farm.cacheUrl;
}
