{
  config,
  cluster,
  host,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.homepage;

  entries =
    description:
    lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption { type = lib.types.str; };
            url = lib.mkOption { type = lib.types.str; };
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

  data = pkgs.writeText "homepage-data.js" ''
    window.HOMEPAGE = ${
      builtins.toJSON {
        hosts = map (id: {
          host = id;
          entries = sorted cfg.hosts.${id};
        }) ([ host.id ] ++ lib.remove host.id hostIds);
        other = sorted cfg.other;
      }
    };
  '';

  site = pkgs.linkFarm "homepage" {
    "index.html" = ./homepage.html;
    "style.css" = ./homepage.css;
    "script.js" = ./homepage.js;
    "data.js" = data;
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
        options = lib.genAttrs hostIds (host: entries "The entries of the services that ${host} runs.");
      };
      default = { };
    };

    other = entries "The entries that belong to no host, for example fleet-wide services and external links.";
  };

  config = {
    assertions = lib.mapAttrsToList uniqueNames cfg.hosts ++ [ (uniqueNames "Other" cfg.other) ];

    services.caddy = {
      enable = true;
      virtualHosts.":${toString cfg.port}".extraConfig = ''
        root * ${site}
        file_server
      '';
    };
  };
}
