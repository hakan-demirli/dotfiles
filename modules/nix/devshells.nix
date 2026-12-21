{ lib, ... }:
{
  perSystem =
    { config, pkgs, ... }:
    {
      devShells.default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          nixVersions.latest
          nix-output-monitor
          nixfmt
          statix
          deadnix
          taplo
          qt6.qtdeclarative
          yj
          jq
          remarshal
          fzf
          sops
          age
          ssh-to-age
          openssh
          rsync
          nixos-rebuild
          ipmitool
          gitMinimal
        ];
      };

      checks = lib.mapAttrs' (
        name: shell: lib.nameValuePair "devshell-${name}" (shell // { ciScope = "portable"; })
      ) config.devShells;
    };
}
