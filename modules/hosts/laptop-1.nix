{
  pkgs,
  lib,
  inputs,
  owner,
  ...
}:
let
  transferInbox = "/persist/home/${owner.username}/paths/Downloads/Inbox";
  transferSources = map inputs.self.lib.tailnet.fqdn [
    "vps-oracle-0"
    "server-dev-1"
  ];
in
{
  imports = [
    ../services/wifi-profiles.nix
    inputs.infra-lib.nixosModules.system-intel
    "${inputs.infra-lib}/modules/services/fprintd.nix"
    "${inputs.infra-lib}/modules/services/desktop/tablet.nix"
  ];

  time.timeZone = "Europe/Istanbul";

  services = {
    openssh.enable = lib.mkForce false;

    wifiProfiles.enable = true;

    # The shell selects the exit node without the password of an administrator.
    tailscale.extraSetFlags = [ "--operator=${owner.username}" ];

    rsyncd = {
      enable = true;
      socketActivated = true;
      settings = {
        globalSection = {
          uid = owner.username;
          gid = "users";
          "use chroot" = true;
          "max connections" = 4;
          "reverse lookup" = true;
        };
        sections.inbox = {
          path = transferInbox;
          comment = "Write-only file inbox for trusted tailnet nodes";
          "read only" = false;
          "write only" = true;
          list = false;
          "hosts allow" = lib.concatStringsSep " " transferSources;
          "hosts deny" = "*";
          "incoming chmod" = "Du=rwx,Dgo=,Fu=rw,Fgo=";
          "munge symlinks" = true;
          "refuse options" = "delete delete-before delete-during delete-delay delete-after delete-excluded";
          timeout = 600;
        };
      };
    };

    slurm-client.enable = true;
    logind.settings.Login = {
      HandleLidSwitch = "suspend-then-hibernate";
      HandleLidSwitchExternalPower = "suspend-then-hibernate";
      HandleLidSwitchDocked = "ignore";
    };
  };

  systemd = {
    sockets.rsync = {
      after = [ "tailscaled.service" ];
      before = [ "shutdown.target" ];
      conflicts = [ "shutdown.target" ];
      requires = [ "tailscaled.service" ];
      unitConfig = {
        DefaultDependencies = false;
        RequiresMountsFor = [ transferInbox ];
      };
      socketConfig.BindToDevice = "tailscale0";
    };

    tmpfiles.rules = [
      "d ${transferInbox} 0700 ${owner.username} users -"
    ];

  };

  environment.etc."libinput/local-overrides.quirks".text = ''
    [ELAN2513 Metapen MCP2 Stylus Pressure]
    MatchName=ELAN2513:00 04F3:4302 Stylus
    MatchBus=i2c
    AttrPressureRange=40:10
  '';

  boot = {
    kernelParams = [ "video.brightness_switch_enabled=0" ];
    kernelPackages = pkgs.linuxPackages_latest;
    supportedFilesystems = [
      "ntfs"
      "xfs"
    ];
  };
}
