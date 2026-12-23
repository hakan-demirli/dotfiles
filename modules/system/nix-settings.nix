{
  config,
  lib,
  cluster,
  inputs,
  host,
  ...
}:
let
  cfg = config.nix.custom;

  inherit (inputs.self.lib) nixCache;
  inherit (inputs.infra-lib.lib) ports;

  deployPlan = inputs.self.lib.intent.deployPlan;
  deployController = deployPlan.controller;
  deployCacheKey =
    if deployController == null then
      null
    else
      cluster.hosts.${deployController}.labels.nix_cache_public_key or null;
  useDeployCache =
    deployController != null
    && host.id != deployController
    && (deployPlan.hosts.${host.id}.cache or false);

  hasNvidia = inputs.infra-lib.lib.hardware.hasNvidia host.hardware;
  hasTailscaleAuthority = (host.labels.tailscale_authority or "false") == "true";
in
{
  options.nix.custom.farmCache = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = ''
      Binary cache of the build farm on a host that is a member of the
      farm. A member reads the cache through its own storage node, not
      through the tailnet address, and asks it before every other cache:
      the answer is local, and a build of the farm is in no other cache.
    '';
  };

  config = {
    assertions = [
      {
        assertion = deployController == null || deployCacheKey != null;
        message = "deploy controller '${toString deployController}' requires labels.nix_cache_public_key.";
      }
    ];

    nixpkgs.config = {
      allowUnfree = true;

      allowUnfreePredicate =
        p:
        builtins.all (
          license:
          license.free
          || builtins.elem (license.shortName or "unknown") [
            "CUDA EULA"
            "cuDNN EULA"
            "cuTENSOR EULA"
            "NVidia OptiX EULA"
            "unfree"
          ]
        ) (lib.lists.toList (p.meta.license or [ ]));
    };

    nix = {
      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 7d";
      };

      settings = {
        trusted-users = [ "root" ];

        download-buffer-size = 8 * 1024 * 1024 * 1024;

        substituters = lib.mkForce (
          let
            base = [
              "https://cache.nixos.org?priority=10"
              "https://nix-community.cachix.org"
            ];
            nvidia = lib.optionals hasNvidia [
              "https://ai.cachix.org"
              "https://cache.nixos-cuda.org"
              "https://numtide.cachix.org"
            ];
            tailnet = lib.optionals (hasTailscaleAuthority && cfg.farmCache == null) [
              "http://${nixCache.address}?priority=60"
            ];
            farm = lib.optional (cfg.farmCache != null) "${cfg.farmCache}?priority=5";
            deploy = lib.optionals useDeployCache [
              "http://${inputs.self.lib.tailnet.fqdn deployController}:${toString ports.nixCache}?priority=50"
            ];
          in
          base ++ nvidia ++ tailnet ++ farm ++ deploy
        );

        trusted-public-keys = lib.mkForce (
          let
            base = [
              "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
              "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
            ];
            nvidia = lib.optionals hasNvidia [
              "ai.cachix.org-1:N9dzRK+alWwoKXQlnn0H6aUx0lU/mspIoz8hMvGvbbc="
              "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
              "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE="
            ];
            tailnet = lib.optionals (hasTailscaleAuthority || cfg.farmCache != null) [
              nixCache.publicKey
            ];
            deploy = lib.optional useDeployCache deployCacheKey;
          in
          base ++ nvidia ++ tailnet ++ deploy
        );

        experimental-features = [
          "nix-command"
          "flakes"
        ];
        auto-optimise-store = true;
        keep-outputs = true;
        keep-derivations = true;
        fallback = true;
        connect-timeout = 5;
      };
    };
  };
}
