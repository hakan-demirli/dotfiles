{
  pkgs,
  self,
  ...
}:
let
  facts = self.lib.inventory.hosts.kvm-desk-0;

  authorizedKeys = pkgs.writeText "kvm-desk-0-authorized-keys" (
    pkgs.lib.concatStringsSep "\n" self.lib.kexecRootKeys + "\n"
  );

  mkConfigOverlay =
    args:
    import ./nix/config-overlay.nix (
      {
        inherit pkgs;
        tailscaleLoginServer = facts.labels.tailscale_login_server;
        inherit (facts) hostname;
      }
      // args
    );

  config-overlay = mkConfigOverlay { };

  config = pkgs.writeShellApplication {
    name = "kvm-desk-0-config";
    runtimeInputs = [
      pkgs.age
      pkgs.coreutils
      pkgs.gnutar
      pkgs.gzip
      pkgs.mkpasswd
      pkgs.openssl
      pkgs.openssh
      pkgs.python3
      pkgs.remarshal
      pkgs.sops
    ];
    text = ''
      export K0_DEFAULT_HOST=${self.lib.tailnet.fqdn facts.id}
      export K0_OVERLAY=${config-overlay}
      export K0_AUTHORIZED_KEYS=${authorizedKeys}
    ''
    + builtins.readFile ./nix/config.bash;
  };
in
{
  packages = {
    inherit config-overlay;
  };

  apps.config = {
    type = "app";
    program = "${config}/bin/kvm-desk-0-config";
    meta.description = "Converge kvm-desk-0 onto the configuration in this repository";
  };

  lib = {
    inherit mkConfigOverlay;
  };

  meta = {
    kind = facts.hardware.os;
    hardware = facts.hardware.chassis;
    hardware_soc = facts.hardware.cpu_model;
    needsRelaxedSandbox = false;
    lan_ip = facts.labels.lan_ip;
    lan_cidr = facts.labels.lan_cidr;
    tailscale_tag = facts.labels.tailscale_tag;
    tailscale_login_server = facts.labels.tailscale_login_server;
    controls_host = facts.labels.controls_host;
    firmware_version = facts.labels.firmware_version;
    kvm_framework = facts.labels.kvm_framework;
  };
}
