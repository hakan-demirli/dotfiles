{ config, lib, ... }:
let
  farm = config.services.cluster-nix-farm;
  secret = name: config.sops.secrets."nix-farm/${name}".path;
  # The cache index reads its secrets as its own user.
  cacheIndexOwner = lib.mkIf farm.scheduler.enable config.services.niks3.user;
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
    cache = {
      apiTokenFile = secret "cache-token";
      signKeyFile = lib.mkIf farm.scheduler.enable config.sops.secrets."nix-serve-key".path;
    };
  };

  nix.custom.farmCache = farm.cacheUrl;
}
