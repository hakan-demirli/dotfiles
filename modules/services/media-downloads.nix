{ owner, ... }:
let
  home = "/home/${owner.username}";
  downloadDir = "${home}/Downloads";
  incompleteDir = "${downloadDir}/.incomplete";
  mediaDir = "${downloadDir}/media";
in
{
  services.transmission-cluster = { inherit downloadDir incompleteDir; };

  systemd.tmpfiles.rules = [
    "d ${downloadDir} 0755 ${owner.username} users -"
    "d ${incompleteDir} 0755 ${owner.username} users -"
    "d ${mediaDir} 0755 ${owner.username} users -"
    "a+ ${home} - - - - u:transmission:x,m::x"
    "a+ ${downloadDir} - - - - u:transmission:rwx,m::rwx"
    "A+ ${incompleteDir} - - - - u:transmission:rwx,m::rwx"
    "a+ ${incompleteDir} - - - - d:u:transmission:rwx,d:m::rwx"
    "a+ ${home} - - - - u:jellyfin:x,m::x"
    "a+ ${downloadDir} - - - - u:jellyfin:rx,m::rwx"
    "A+ ${mediaDir} - - - - u:jellyfin:rX,m::r-x"
  ];
}
