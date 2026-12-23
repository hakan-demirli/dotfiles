{ cluster, host, ... }:
let
  ownerUsername = cluster.users.${host.ownership.owner}.system_account.username;
in
{
  services = {
    sops.bootstrap.passwordAccount = "owner";

    speechd.enable = false;
  };

  users.users.${ownerUsername}.extraGroups = [
    "input"
    "uinput"
  ];
}
