{ lib, ... }:
let
  inherit (import ../lib/first-lines.nix { inherit lib; }) root files;

  shellShebang = "#!(/usr/bin/env[[:space:]]+(bash|sh)|/bin/(ba)?sh)([[:space:]].*)?";

  scripts = lib.fileset.unions (
    [
      (lib.fileset.fileFilter (
        file: file.type == "regular" && (file.hasExt "sh" || file.hasExt "bash")
      ) root)
    ]
    ++ map (file: file.path) (lib.filter (file: builtins.match shellShebang file.line != null) files)
  );
in
{
  perSystem =
    { pkgs, ... }:
    {
      checks.shellcheck =
        pkgs.runCommand "shellcheck-all"
          {
            nativeBuildInputs = [ pkgs.shellcheck ];
            src = lib.fileset.toSource {
              inherit root;
              fileset = scripts;
            };
            passthru.ciScope = "portable";
          }
          ''
            cd $src
            find . -type f | sort > "$TMPDIR/scripts.txt"

            echo "Running shellcheck on:"
            cat "$TMPDIR/scripts.txt"
            xargs -d '\n' -a "$TMPDIR/scripts.txt" shellcheck --

            touch $out
          '';
    };
}
