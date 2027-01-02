{ config, lib, ... }:
let
  normalUsers = lib.filter (user: user.isNormalUser) (lib.attrValues config.users.users);
  systemctl = "${lib.getExe' config.systemd.package "systemctl"} --user --machine=%i@.host";
in
{
  systemd.services = {
    fleet-upgrade.onSuccess = map (user: "fleet-home-upgrade@${user.name}.service") normalUsers;

    "fleet-home-upgrade@" = {
      description = "Run the Home Manager upgrade of %i after the fleet upgrade";
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        ExecCondition = "${systemctl} list-unit-files fleet-home-upgrade.service";
        ExecStart = "${systemctl} start fleet-home-upgrade.service";
      };
    };
  };
}
