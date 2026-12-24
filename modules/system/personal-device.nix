{ owner, ... }:
{
  services = {
    sops.bootstrap.passwordAccount = "owner";

    speechd.enable = false;
  };

  users.users.${owner.username}.extraGroups = [
    "input"
    "uinput"
  ];
}
