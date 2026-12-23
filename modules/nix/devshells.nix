_: {
  perSystem =
    { pkgs, ... }:
    {
      devshell = {
        ciScope = "portable";

        packages = with pkgs; [
          qt6.qtdeclarative
          yj
          remarshal
          fzf
          sops
          age
          ssh-to-age
          openssh
          rsync
          nixos-rebuild
          ipmitool
        ];
      };
    };
}
