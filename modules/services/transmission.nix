{
  config,
  cluster,
  host,
  inputs,
  lib,
  ...
}:
let
  inherit (inputs.self.lib) transmission;
  owner = cluster.users.${host.ownership.owner}.system_account.username;
  inherit (config.services.transmission.settings) rpc-port;
  # Downloads are personal data. infra:services/transmission has no enable option, so the import decides.
  enabled = lib.elem host.id transmission.hosts;
  scratch = ((host.local_storage or null).scratch.disk or null) != null;
  scratchDir = "/scratch/transmission";
in
{
  imports = lib.optional enabled "${inputs.infra-lib}/modules/services/transmission.nix";

  config = lib.optionalAttrs enabled {
    # The service sees only the directories that it gets. With this one, a
    # torrent can have the scratch disk as its destination.
    systemd = lib.mkIf scratch {
      tmpfiles.rules = [ "d ${scratchDir} 2770 transmission transmission -" ];
      services.transmission = {
        unitConfig.RequiresMountsFor = [ "/scratch" ];
        serviceConfig.BindPaths = [ scratchDir ];
      };
    };

    assertions = [
      {
        assertion = rpc-port == transmission.port;
        message = "The home page links to Transmission on port ${toString transmission.port}, but this host serves it on port ${toString rpc-port}.";
      }
    ];

    services = {
      transmission-cluster = {
        openPeerPorts = false;
        rpcWhitelist = "127.0.0.1,::1,100.64.*.*";
        # The service does not start when this directory is missing. systemd
        # makes this one; nothing makes the default of the infra module.
        incompleteDir = lib.mkDefault "/var/lib/transmission/.incomplete";
      };

      transmission.settings = {
        # The desktop Transmission client of the owner uses the default peer port.
        peer-port-random-on-start = true;
        # With a directory for incomplete files, all data of a torrent goes to
        # the root disk first. A torrent for the scratch disk does not fit there.
        incomplete-dir-enabled = lib.mkIf scratch (lib.mkForce false);
      };
    };

    cluster.firewall.tailnetOnlyTCPPorts = [ transmission.port ];

    # The owner of the host reads the downloads.
    users.users.${owner}.extraGroups = [ "transmission" ];
  };
}
