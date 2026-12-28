{
  config,
  cluster,
  host,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.homepage;
  inherit (inputs.self.lib) tailnet;

  targets = {
    url = lib.mkOption {
      type = lib.types.str;
      description = "A URL that has one form only.";
    };
    service = lib.mkOption {
      type = lib.types.submodule {
        options = {
          port = lib.mkOption { type = lib.types.port; };
          path = lib.mkOption {
            type = lib.types.strMatching "/.*";
            default = "/";
          };
          site = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "The name that a reverse proxy serves the service at.";
          };
        };
      };
      description = "A service of the host of the row. The page shows it at the name or at the tailnet address of the host.";
    };
    device = lib.mkOption {
      type = lib.types.submodule {
        options = {
          fqdn = lib.mkOption { type = lib.types.str; };
          ipv4 = lib.mkOption { type = lib.types.str; };
        };
      };
      description = "A device on the LAN of a router. The page shows it at its name or at its address.";
    };
  };

  entries =
    targets: description:
    lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption { type = lib.types.str; };
            target = lib.mkOption { type = lib.types.attrTag targets; };
            kind = lib.mkOption {
              type = lib.types.enum [
                "link"
                "address"
              ];
              default = "link";
              description = "A link opens the URL. An address only shows the URL.";
            };
          };
        }
      );
      default = [ ];
      inherit description;
    };

  hostTargets = { inherit (targets) url service; };
  otherTargets = { inherit (targets) url device; };

  hostIds = lib.attrNames (
    lib.filterAttrs (
      _: host:
      !lib.elem host.state [
        "planned"
        "retired"
      ]
    ) cluster.hosts
  );

  uniqueNames = row: rowEntries: {
    assertion = lib.allUnique (map (entry: entry.name) rowEntries);
    message = "The home page row ${row} has two entries with the same name.";
  };

  sorted = lib.sort (
    a: b: if a.kind != b.kind then a.kind == "link" else lib.toLower a.name < lib.toLower b.name
  );

  fixed = entry: {
    inherit (entry) name kind;
    inherit (entry.target) url;
  };

  # The URL of a service has the name. The page makes the URL with the address
  # itself, because only Headscale knows the addresses.
  shown =
    id: entry:
    if entry.target ? service then
      let
        inherit (entry.target) service;
        authority =
          if service.site != null then service.site else "${tailnet.fqdn id}:${toString service.port}";
      in
      {
        inherit (entry) name kind;
        url = "http://${authority}${service.path}";
        service = {
          host = id;
          inherit (service) port path;
        };
      }
    else
      fixed entry;

  shownOther =
    entry:
    if entry.target ? device then
      {
        inherit (entry) name kind;
        url = "http://${entry.target.device.fqdn}";
        addressUrl = "http://${entry.target.device.ipv4}";
      }
    else
      fixed entry;

  data = pkgs.writeText "homepage-data.js" ''
    window.HOMEPAGE = ${
      builtins.toJSON {
        hosts = map (id: {
          host = id;
          entries = sorted (map (shown id) cfg.hosts.${id});
        }) ([ host.id ] ++ lib.remove host.id hostIds);
        other = sorted (map shownOther cfg.other);
      }
    };
  '';

  site = pkgs.linkFarm "homepage" {
    "index.html" = ./homepage.html;
    "style.css" = ./homepage.css;
    "script.js" = ./homepage.js;
    "data.js" = data;
  };

  runtimeDirectory = "homepage";
  addressDirectory = "/run/${runtimeDirectory}";
  addressedHosts = lib.filter (id: lib.any (entry: entry.target ? service) cfg.hosts.${id}) hostIds;
  addresses = pkgs.writeShellApplication {
    name = "homepage-addresses";
    runtimeInputs = [
      pkgs.coreutils
      config.services.headscale.package
      pkgs.jq
    ];
    text = ''
      output="$(mktemp ${addressDirectory}/addresses.js.XXXXXX)"
      trap 'rm -f "$output"' EXIT

      nodes="$(headscale nodes list --output json)"
      printf '%s' "$nodes" | jq -r --argjson hosts ${lib.escapeShellArg (builtins.toJSON addressedHosts)} '
        [
          .[]
          | select(.given_name | IN($hosts[]))
          | { key: .given_name, value: first(.ip_addresses[] | select(test("^[0-9]+[.]"))) }
        ]
        | from_entries
        | "window.HOMEPAGE_ADDRESSES = \(tojson);"
      ' > "$output"

      chmod 0644 "$output"
      mv "$output" ${addressDirectory}/addresses.js
      trap - EXIT
    '';
  };
in
{
  options.services.homepage = {
    port = lib.mkOption {
      type = lib.types.port;
      default = 8100;
    };

    hosts = lib.mkOption {
      type = lib.types.submodule {
        options = lib.genAttrs hostIds (
          host: entries hostTargets "The entries of the services that ${host} runs."
        );
      };
      default = { };
    };

    other = entries otherTargets "The entries that belong to no host, for example LAN devices and external links.";
  };

  config = {
    assertions = lib.mapAttrsToList uniqueNames cfg.hosts ++ [
      (uniqueNames "Other" cfg.other)
      {
        assertion = config.services.headscale.enable;
        message = "The home page reads the tailnet addresses of the hosts from Headscale, which this host does not run.";
      }
    ];

    services.caddy = {
      enable = true;
      virtualHosts.":${toString cfg.port}".extraConfig = ''
        root /addresses.js ${addressDirectory}
        root * ${site}
        file_server
      '';
    };

    systemd = {
      services.homepage-addresses = {
        description = "Write the tailnet addresses of the hosts for the home page";
        after = [ "headscale.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecCondition = "${config.systemd.package}/bin/systemctl is-active --quiet headscale.service";
          ExecStart = lib.getExe addresses;
          User = config.services.headscale.user;
          RuntimeDirectory = runtimeDirectory;
          RuntimeDirectoryPreserve = true;
        };
      };

      timers.homepage-addresses = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "30s";
          OnUnitActiveSec = "5m";
        };
      };
    };
  };
}
