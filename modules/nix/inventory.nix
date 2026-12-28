{ inputs, lib, ... }:
let
  inherit (inputs) infra-lib;

  types = infra-lib.lib.types { inherit lib; };

  inventory = infra-lib.lib.mkInventory {
    inherit lib types;
    inherit (inputs) self;
  };

  inherit (import ../home/common/lib.nix) allowsPersonalData;

  # Hosts that may hold personal data decrypt secrets/system.yaml. The others
  # decrypt only secrets/hosts/<id>.yml with their SSH host key.
  secretScope = host: if allowsPersonalData host then "fleet" else "host";

  upstreamCodegen = infra-lib.lib.mkCodegen { inherit lib inventory; };
  codegen = upstreamCodegen // {
    sopsYaml =
      args:
      upstreamCodegen.sopsYaml (
        args
        // {
          systemHosts = lib.attrNames (
            lib.filterAttrs (_: host: secretScope host == "fleet") inventory.hosts
          );
        }
      );
  };

  intent = infra-lib.lib.mkIntent { inherit lib inventory; };

  builder = infra-lib.lib.mkHost {
    inherit inputs lib inventory;
    inherit (inputs) self;
    libRoot = infra-lib;
  };

  hostFacts = infra-lib.lib.mkHostFacts inventory;
  kexecRootKeys = infra-lib.lib.mkKexecRootKeys inventory;

  # Private names served to the tailnet; home.arpa is reserved for this (RFC 8375).
  tailnetZone = "home.arpa";

  tailnet = rec {
    loginServer = "sshr.polarbearvuzi.com";
    domain = "ts.${loginServer}";
    fqdn = hostId: "${hostId}.${domain}";
    addresses.vps-oracle-0 = "100.64.0.1";
  };

  nixCache =
    let
      service = inventory.services.nix-cache;
    in
    rec {
      inherit (service) port;
      host = lib.head service.hosts;
      address = "${tailnet.addresses.${host}}:${toString port}";
      publicKey = inventory.clusters.${service.cluster}.nix_farm.cache_public_key;
    };

  deployPlan = rec {
    port = infra-lib.lib.ports.deployPlan;
    path = "/plan.json";
    url = controller: "http://${tailnet.fqdn controller}:${toString port}${path}";
  };

  forge =
    let
      service = inventory.services.forgejo;
    in
    rec {
      owner = "hakan-demirli";
      # Commit identities that GitHub links to accounts, so the mirrors show them.
      identities = {
        owner = {
          name = owner;
          email = "ehdemirli@proton.me";
        };
        bot = {
          name = "hakan-demirli-infra-dependencies[bot]";
          email = "328803426+hakan-demirli-infra-dependencies[bot]@users.noreply.github.com";
        };
      };
      # The name people use; fleet hosts keep fetching from the machine URL.
      site = "git.${tailnetZone}";
      web = "http://${site}";
      url = "http://${tailnet.fqdn (lib.head service.hosts)}:${toString service.port}";
      repository = name: "${url}/${owner}/${name}.git";
      flake = name: "git+${url}/${owner}/${name}";
      remote = name: "${web}/${owner}/${name}";
    };

  opencode =
    let
      service = inventory.services.opencode;
    in
    {
      inherit (service) port;
      # Only hosts that may hold personal data run the server.
      hosts = lib.filter (id: allowsPersonalData inventory.hosts.${id}) service.hosts;
    };

  syslog =
    let
      service = inventory.services.syslog;
    in
    {
      inherit (service) port;
      address = tailnet.addresses.${lib.head service.hosts};
      # The hosts of the client clusters send their logs to the syslog collector.
      senders = lib.concatMap (id: inventory.hostsByCluster.${id}) service.clients;
    };

  transmission = {
    # infra:services/transmission serves its web interface on this port and path.
    port = 9091;
    path = "/transmission/web/";
    # Only hosts that may hold personal data run it.
    hosts = lib.filter (
      id:
      allowsPersonalData inventory.hosts.${id}
      && lib.any (
        role: lib.elem "self:services/transmission" inventory.deploymentRoles.${role}.modules
      ) inventory.hostDeploymentRoles.${id}
    ) inventory.deployableHosts;
  };
in
{
  flake = {
    lib = {
      # The home configurations take it from here, because they do not read modules/pkgs.
      crossCompiled = import ../pkgs/cross-compiled.nix;
      inherit
        inventory
        codegen
        intent
        types
        hostFacts
        kexecRootKeys
        forge
        opencode
        syslog
        transmission
        tailnet
        tailnetZone
        nixCache
        deployPlan
        secretScope
        ;
    };

    inherit (builder) nixosConfigurations darwinConfigurations nixosModules;
  };
}
