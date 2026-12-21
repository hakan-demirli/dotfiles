{
  config,
  lib,
  cluster,
  inputs,
  host ? null,
  ...
}:
let
  cfg = config.nix.custom;

  deployPlan = inputs.self.lib.intent.deployPlan;
  deployController = if host == null then null else deployPlan.controller;
  deployCacheKey =
    if deployController == null then
      null
    else
      cluster.hosts.${deployController}.labels.nix_cache_public_key or null;
  useDeployCache =
    deployController != null
    && host.id != deployController
    && (deployPlan.hosts.${host.id}.cache or false);

  hwGpu = if host == null then null else (host.hardware.gpu or null);
  hasNvidiaFromInventory = hwGpu != null && (builtins.match ".*nvidia.*" hwGpu) != null;

  labels = if host == null then { } else (host.labels or { });
  hasTailscaleAuthorityFromInventory = (labels.tailscale_authority or "false") == "true";
in
{
  options.nix.custom = {
    allowUnfree = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Allow unfree packages.";
    };
    cudaSupport = lib.mkEnableOption "CUDA support in nixpkgs.config";
    rocmSupport = lib.mkEnableOption "ROCm support in nixpkgs.config";
    hasNvidia = lib.mkOption {
      type = lib.types.bool;
      default = hasNvidiaFromInventory;
      description = ''
        Host has an NVIDIA GPU. Enables nixos-cuda / ai / numtide
        substituters. Defaults to true when host.hardware.gpu
        contains "nvidia".
      '';
    };
    hasTailscaleAuthority = lib.mkOption {
      type = lib.types.bool;
      default = hasTailscaleAuthorityFromInventory;
      description = ''
        Host has full authority on the fleet tailnet -- i.e. it can
        reach the tailnet binary cache at 100.64.0.1:5101. Defaults to
        true when host.labels.tailscale_authority == "true".
      '';
    };
    trustedUsers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "root" ];
      description = ''
        Extra trusted users (added on top of "root"). cluster-users.nix
        already grants individual humans access. This option is for any
        non-inventory users that should be trusted for nix daemon ops.
      '';
    };
    farmCache = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Binary cache of the build farm on a host that is a member of the
        farm. A member reads the cache through its own storage node, not
        through the tailnet address, and asks it before every other cache:
        the answer is local, and a build of the farm is in no other cache.
      '';
    };
    excludeSubstituters = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Substring filter applied to the substituter URL list. Use to
        avoid self-substitution on the host that runs the cache server.
      '';
    };
  };

  config = {
    assertions = [
      {
        assertion =
          !cfg.hasTailscaleAuthority
          || cfg.farmCache != null
          || lib.any (lib.hasInfix "100.64.0.1:5101") config.nix.settings.substituters;
        message = "nix.custom.hasTailscaleAuthority=true requires the tailnet cache substituter.";
      }
      {
        assertion =
          !cfg.hasTailscaleAuthority
          || lib.elem "binary-cache-key:YUqGpOpjoO0zIREJVH0PAdjy9L3DWi917Z8/eFqQqy8=" config.nix.settings.trusted-public-keys;
        message = "nix.custom.hasTailscaleAuthority=true requires the tailnet cache public key.";
      }
      {
        assertion = deployController == null || deployCacheKey != null;
        message = "deploy controller '${toString deployController}' requires labels.nix_cache_public_key.";
      }
    ];

    nixpkgs.config = {
      inherit (cfg) allowUnfree cudaSupport rocmSupport;

      allowUnfreePredicate = lib.mkIf cfg.allowUnfree (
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
        ) (lib.lists.toList (p.meta.license or [ ]))
      );
    };

    nix = {
      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 7d";
      };

      settings = {
        trusted-users = lib.unique ([ "root" ] ++ cfg.trustedUsers);

        download-buffer-size = 8 * 1024 * 1024 * 1024;

        substituters = lib.mkForce (
          let
            base = [
              "https://cache.nixos.org?priority=10"
              "https://nix-community.cachix.org"
            ];
            nvidia = lib.optionals cfg.hasNvidia [
              "https://ai.cachix.org"
              "https://cache.nixos-cuda.org"
              "https://numtide.cachix.org"
            ];
            tailnet = lib.optionals (cfg.hasTailscaleAuthority && cfg.farmCache == null) [
              "http://100.64.0.1:5101?priority=60"
            ];
            farm = lib.optional (cfg.farmCache != null) "${cfg.farmCache}?priority=5";
            deploy = lib.optionals useDeployCache [
              "http://${inputs.self.lib.tailnet.fqdn deployController}:5101?priority=50"
            ];
          in
          lib.filter (
            s: !(lib.lists.any (excluded: lib.strings.hasInfix excluded s) cfg.excludeSubstituters)
          ) (base ++ nvidia ++ tailnet ++ farm ++ deploy)
        );

        trusted-public-keys = lib.mkForce (
          let
            base = [
              "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
              "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
            ];
            nvidia = lib.optionals cfg.hasNvidia [
              "ai.cachix.org-1:N9dzRK+alWwoKXQlnn0H6aUx0lU/mspIoz8hMvGvbbc="
              "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
              "numtide.cachix.org-1:2ps1kLBUWjxIneOy1Ik6cQjb41X0iXVXeHigGmycPPE="
            ];
            tailnet = lib.optionals (cfg.hasTailscaleAuthority || cfg.farmCache != null) [
              "binary-cache-key:YUqGpOpjoO0zIREJVH0PAdjy9L3DWi917Z8/eFqQqy8="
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
