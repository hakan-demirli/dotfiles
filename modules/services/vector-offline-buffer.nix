{
  lib,
  pkgs,
  host,
  ...
}:
{
  services.vector.settings.sinks.victorialogs = {
    buffer = {
      type = "disk";
      max_size = 1024 * 1024 * 1024;
      when_full = "block";
    };
    request = lib.mkForce {
      timeout_secs = 10;
      retry_initial_backoff_secs = 1;
      retry_max_duration_secs = 60;
    };
    retry_strategy.type = "all";
  };

  system.impermanence.persistentDirs = lib.optionals (host.impermanence.enable or false) [
    "/var/lib/private/vector"
  ];

  system.activationScripts = lib.mkIf (host.impermanence.enable or false) {
    vectorStateDirectory = {
      deps = [ "createPersistentStorageDirs" ];
      text = ''
        ${pkgs.coreutils}/bin/mkdir -p /var/lib/private /persist/system/var/lib/private
        ${pkgs.coreutils}/bin/chmod 0700 /var/lib/private /persist/system/var/lib/private
      '';
    };
  };

  systemd.services.vector.serviceConfig.KillSignal = "SIGQUIT";
}
