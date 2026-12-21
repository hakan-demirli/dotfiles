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
in
{
  imports = lib.optional enabled "${inputs.infra-lib}/modules/services/transmission.nix";

  config = lib.optionalAttrs enabled {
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

      # The desktop Transmission client of the owner uses the default peer port.
      transmission.settings.peer-port-random-on-start = true;
    };

    cluster.firewall.tailnetOnlyTCPPorts = [ transmission.port ];

    # The owner of the host reads the downloads.
    users.users.${owner}.extraGroups = [ "transmission" ];
  };
}
