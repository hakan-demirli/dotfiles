{
  config,
  host,
  inputs,
  lib,
  ...
}:
let
  inherit (inputs.self.lib) tailnet tailnetZone;
  inherit (config.services.tailnet-sites) sites;
  tailnetAddress = tailnet.addresses.${host.id};
  nixbotSite = "ci.${tailnetZone}";
in
{
  options.services.tailnet-sites.sites = lib.mkOption {
    type = lib.types.attrsOf lib.types.port;
    readOnly = true;
    description = "Names that this host serves to the tailnet, each with the local port that answers it.";
  };

  config.services = {
    tailnet-sites.sites = {
      ${tailnetZone} = config.services.homepage.port;
      ${inputs.self.lib.forge.site} = config.cluster.services.forgejo.port;
      ${nixbotSite} = config.cluster.services.nixbot.port;
    };

    headscale.settings.dns = {
      extra_records = lib.mapAttrsToList (name: _: {
        inherit name;
        type = "A";
        value = tailnetAddress;
      }) sites;
      # Clients route each listed name to Tailscale, ahead of a network that claims the zone.
      search_domains = lib.attrNames sites;
    };

    # The public listener also carries these names; only tailnet peers are served.
    caddy.virtualHosts =
      lib.mapAttrs' (
        name: port:
        lib.nameValuePair "http://${name}" {
          extraConfig = ''
            @outside not remote_ip 100.64.0.0/10 fd7a:115c:a1e0::/48
            abort @outside
            ${
              # nixbot refuses a click on a page that did not come from its own address.
              if name == nixbotSite then
                "redir http://${tailnet.fqdn host.id}:${toString port}{uri}"
              else
                "reverse_proxy 127.0.0.1:${toString port}"
            }
          '';
        }
      ) sites
      // {
        # Hosts outside the farm read the farm cache at the tailnet address.
        "http://${tailnetAddress}:${toString config.cluster.services.nix-cache.port}" = {
          serverAliases = [
            "http://${tailnet.fqdn host.id}:${toString config.cluster.services.nix-cache.port}"
          ];
          extraConfig = ''
            reverse_proxy ${lib.removePrefix "http://" config.services.cluster-nix-farm.cacheUrl} {
              header_up Host localhost
            }
          '';
        };
      };
  };
}
