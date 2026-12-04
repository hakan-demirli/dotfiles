{ pkgs, ... }:
{
  services.cluster-buildbarn.toolchains.rust = toString (
    pkgs.buildEnv {
      name = "buildbarn-rust-toolchain";
      paths = [
        pkgs.bash
        pkgs.clippy
        pkgs.coreutils
        pkgs.python3
        pkgs.rustc
        pkgs.stdenv.cc
      ];
    }
  );
}
