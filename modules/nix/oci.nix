{ inputs, lib, ... }:
{
  perSystem =
    { pkgs, ... }:
    let
      ociHosts = lib.filterAttrs (
        hostId: host: host.oci != null && builtins.hasAttr hostId inputs.self.nixosConfigurations
      ) inputs.self.lib.inventory.hosts;

      mkSecurityListApp =
        hostId: host:
        let
          launcher = inputs.infra-lib.lib.mkOciSecurityList {
            inherit pkgs hostId;
            inherit (host) oci;
            ingressRules = inputs.self.nixosConfigurations.${hostId}.config.cluster.oci.ingressRules;
          };
        in
        lib.nameValuePair "${hostId}-security-list" {
          type = "app";
          program = "${launcher}/bin/${hostId}-security-list";
          meta.description = "Show or apply the difference between the OCI security list of ${hostId} and its NixOS firewall";
        };
    in
    {
      apps = lib.mapAttrs' mkSecurityListApp ociHosts;
    };
}
