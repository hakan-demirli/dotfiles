{ lib, ... }:
let
  root = ../../../..;

  systemDirs = [
    "system"
    "services"
    "hardware"
    "hosts"
    "deployment-roles"
  ];
in
{
  perSystem =
    { pkgs, ... }:
    {
      checks.home-boundary =
        pkgs.runCommand "check-home-boundary"
          {
            nativeBuildInputs = [ pkgs.ripgrep ];
            src = lib.fileset.toSource {
              inherit root;
              fileset = lib.fileset.unions (
                [ (root + "/modules/home") ]
                ++ map (dir: lib.fileset.fileFilter (file: file.hasExt "nix") (root + "/modules/${dir}")) systemDirs
              );
            };
            passthru.ciScope = "portable";
          }
          ''
            home="$src/modules/home"
            failed=0

            if rg -n '(^|[;&|[:space:]])(sudo|doas|pkexec)([[:space:]]|$)|/run/wrappers/bin/(sudo|doas|pkexec)' \
              "$home"; then
              echo "Home code must not perform privilege escalation." >&2
              failed=1
            fi

            if rg -n '(\.\./)+home/|modules/home/' \
              ${lib.concatMapStringsSep " " (dir: ''"$src/modules/${dir}"'') systemDirs} \
              --glob '*.nix'; then
              echo "System/admin modules must not import implementations from modules/home." >&2
              failed=1
            fi

            while IFS= read -r file; do
              dir=$(dirname "$file")
              while IFS= read -r ref; do
                [ -n "$ref" ] || continue
                case "$(realpath -m "$dir/$ref")" in
                  "$home"/*) ;;
                  *)
                    echo "Home code must not reference $ref outside modules/home: ''${file#"$src/"}" >&2
                    failed=1
                    ;;
                esac
              done < <(rg -oNP '(?<![\w./])(\.\./)+[\w./-]*' "$file" || true)
            done < <(find "$home" -name '*.nix')

            if [ "$failed" -ne 0 ]; then
              exit 1
            fi

            touch "$out"
          '';
    };
}
