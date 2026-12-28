{
  pkgs,
  system,
  inputs,
  self,
  ...
}:
{
  id,
  model,
  lan,
  ulaPrefix,
  wifi,
  segments ? [ ],
  wanBlocked ? [ ],
}:
let
  inherit (pkgs) lib;

  models = lib.mapAttrs' (
    file: _: lib.nameValuePair (lib.removeSuffix ".nix" file) (import (./model + "/${file}"))
  ) (builtins.readDir ./model);
  hardware = models.${model};

  facts = self.lib.inventory.hosts.${id};
  network = self.lib.inventory.networks.${lan};
  subnetRoutes = self.lib.inventory.subnetRoutes.${id} or [ ];
  hostname =
    if facts.hostname == null then
      throw "${id}: inventory hostname must be set before generating firmware"
    else
      facts.hostname;

  openwrtPkgs = inputs.nixpkgs-openwrt.legacyPackages.${system};
  openwrtSource = openwrtPkgs.callPackage ./nix/openwrt-source.nix { };
  touchscreenUi = if hardware.touchscreen then inputs.nur.packages.${system}.router-ui else null;
  firmware = openwrtPkgs.callPackage ./nix/firmware.nix {
    inherit id openwrtSource touchscreenUi;
    model = hardware;
    otherModels = lib.attrValues (removeAttrs models [ model ]);
  };

  authorizedKeys = pkgs.writeText "${id}-authorized-keys" (
    lib.concatStringsSep "\n" self.lib.kexecRootKeys + "\n"
  );

  mkConfigOverlay =
    args:
    import ./nix/config-overlay.nix (
      {
        inherit
          pkgs
          id
          hostname
          ulaPrefix
          wifi
          segments
          wanBlocked
          subnetRoutes
          touchscreenUi
          ;
        model = hardware;
        lan = network;
        tailscaleLoginServer = facts.labels.tailscale_login_server;
        inherit (self.lib) syslog;
      }
      // args
    );

  config-overlay = mkConfigOverlay { bootstrap = false; };
  config-overlay-bootstrap = mkConfigOverlay { bootstrap = true; };

  firmware-flash = pkgs.writeShellApplication {
    name = "${id}-firmware-flash";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.openssh
    ];
    text = ''
      export ROUTER_ID=${id}
      export ROUTER_BOARD=${hardware.board}
      export ROUTER_DEFAULT_IP=${network.gateway_v4}
      export ROUTER_EXPECTED_REVISION=${openwrtSource.upstreamVersion}
      export ROUTER_EXPECTED_BUILD_ID=${firmware.buildId}
    ''
    + builtins.readFile ./nix/flash.bash;
  };

  config = pkgs.writeShellApplication {
    name = "${id}-config";
    runtimeInputs = [
      pkgs.age
      pkgs.coreutils
      pkgs.gnutar
      pkgs.gzip
      pkgs.openssl
      pkgs.openssh
      pkgs.python3
      pkgs.remarshal
      pkgs.sops
    ];
    text = ''
      export ROUTER_ID=${id}
      export ROUTER_DEFAULT_IP=${network.gateway_v4}
      export ROUTER_OVERLAY=${config-overlay}
      export ROUTER_OVERLAY_BOOTSTRAP=${config-overlay-bootstrap}
      export ROUTER_SECRETS=${config-overlay.secrets}
      export ROUTER_TOUCHSCREEN=${if hardware.touchscreen then "1" else "0"}
      export ROUTER_WIFI_TO_UCI=${./nix/wifi-to-uci.py}
      export ROUTER_WIFI_NETWORKS=${
        lib.fileset.toSource {
          root = ../../services;
          fileset = ../../services/wifi_networks.py;
        }
      }
      export ROUTER_RESOLVE_SECRETS=${./nix/resolve-secrets.py}
      export ROUTER_AUTHORIZED_KEYS=${authorizedKeys}
    ''
    + builtins.readFile ./nix/config.bash;
  };
in
{
  packages = {
    inherit
      firmware
      config-overlay
      config-overlay-bootstrap
      ;
    openwrt-source = openwrtSource;
  }
  // lib.optionalAttrs (touchscreenUi != null) { router-ui = touchscreenUi; };

  externalBuilds.firmware = openwrtPkgs.writeShellApplication {
    name = "build-firmware";
    text = ''
      exec ${openwrtPkgs.lib.getExe firmware} --output "''${CI_OUTPUT_DIR:?}"
    '';
  };

  apps = {
    firmware-flash = {
      type = "app";
      program = "${firmware-flash}/bin/${id}-firmware-flash";
      meta.description = "Verify and flash a sysupgrade image onto ${id}";
    };
    config = {
      type = "app";
      program = "${config}/bin/${id}-config";
      meta.description = "Converge ${id} onto the configuration in this repository";
    };
  };

  lib = {
    inherit mkConfigOverlay;
  };

  meta = {
    kind = facts.hardware.os;
    hardware = facts.hardware.chassis;
    hardware_soc = facts.hardware.cpu_model;
    inherit hostname;
    needsRelaxedSandbox = false;
    lan_ip = network.gateway_v4;
    lan_cidr = network.prefix_v4;
    lan_devices = lib.concatMap (
      segment:
      map (host: {
        inherit (host) name ipv4;
        fqdn = "${host.name}.lan";
      }) (lib.filter (host: host ? lanAccess) (segment.hosts or [ ]))
    ) segments;
    tailscale_tag = facts.labels.tailscale_tag;
    tailscale_login_server = facts.labels.tailscale_login_server;
  };
}
