{
  config,
  facts,
  inputs,
  lib,
  ...
}:
let
  host = inputs.self.lib.inventory.hosts.${facts.id} or null;
  scratch = ((host.local_storage or null).scratch.disk or null) != null;
  user = "/scratch/${config.home.username}";
  folders = [ "pc" ] ++ map (system: system.id) (import ../pkgs/nix/game_systems.nix);
in
{
  # The games of a streaming host fill its scratch disk, not the disk of the home.
  config = lib.mkIf (scratch && facts.remoteDesktop != null) {
    home = {
      file = lib.listToAttrs (
        map (
          folder:
          lib.nameValuePair "Desktop/Games/${folder}" {
            source = config.lib.file.mkOutOfStoreSymlink "${user}/Games/${folder}";
          }
        ) folders
      );

      activation.makeGameFolders = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        if [[ -d ${user} ]]; then
          run mkdir -p ${lib.escapeShellArgs (map (folder: "${user}/Games/${folder}") folders)}
        fi
      '';
    };
  };
}
