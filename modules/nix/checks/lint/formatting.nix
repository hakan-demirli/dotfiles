{ lib, ... }:
let
  root = ../../../..;

  filesOfInclude =
    pattern:
    let
      extension = builtins.match "\\*\\.([^/*]+)" pattern;
      directory = builtins.match "([^*]+)/\\*\\*" pattern;
    in
    if extension != null then
      lib.fileset.fileFilter (file: file.hasExt (lib.head extension)) root
    else if directory != null then
      root + "/${lib.head directory}"
    else
      throw "checks.formatting: no file set for the treefmt include ${pattern}";
in
{
  perSystem =
    { config, pkgs, ... }:
    {
      checks.formatting =
        pkgs.runCommand "check-formatting"
          {
            nativeBuildInputs = [ config.formatter ];
            src = lib.fileset.toSource {
              inherit root;
              fileset = lib.fileset.unions (
                # prettier skips the files that a .gitignore names.
                [ (lib.fileset.fileFilter (file: file.name == ".gitignore") root) ]
                ++ map filesOfInclude (
                  lib.concatMap (formatter: formatter.includes) (
                    lib.attrValues config.formatter.config.settings.formatter
                  )
                )
              );
            };
            passthru.ciScope = "portable";
          }
          ''
            cp -r $src ./src
            chmod -R +w ./src
            cd ./src

            echo "Running treefmt --ci ..."
            treefmt --ci -v

            touch $out
          '';
    };
}
