{ inputs, lib, ... }:
{
  services = {
    openssh.settings.PermitRootLogin = lib.mkForce "no";
    tailscale.loginServerHost = inputs.self.lib.tailnet.loginServer;
  };
}
