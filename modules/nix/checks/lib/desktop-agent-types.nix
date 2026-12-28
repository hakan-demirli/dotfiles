{ pkgs }:
pkgs.runCommand "desktop-agent-types"
  {
    nativeBuildInputs = [
      (pkgs.python3.withPackages (packages: [
        packages.dbus-fast
        packages.mypy
      ]))
    ];
    src = ../../../home/common/pkgs/nix/src/desktop_agent;
  }
  ''
    cd "$src"
    mypy --strict --cache-dir "$TMPDIR/cache" --python-executable "$(command -v python3)" ./*.py
    touch "$out"
  ''
