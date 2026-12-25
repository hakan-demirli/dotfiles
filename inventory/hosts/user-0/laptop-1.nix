{
  id = "laptop-1";
  deployment_roles = [ "laptop" ];
  topology_roles = [ "admin-client" ];
  state = "provisioned";
  location.kind = "laptop";

  ownership = {
    class = "personal";
    owner = "user-0";
    operator = "user-0";
    custodian = "user-0";
  };

  hardware = {
    cpu_vendor = "intel";
    cpu_sockets = 1;
    cpu_cores_per_socket = 4;
    cpu_threads_per_core = 1;
    cpu_efficiency_cores_per_socket = 4;
    cpu_model = "Intel(R) Core(TM) Ultra 7 258V";
    ram_mib = 32768;
    arch = "x86_64-linux";
    mainboard = "hp-omnibook-ultra-flip-14";
    fingerprint_reader = true;
    tablet_mode = true;
    backlight = "intel_backlight";
  };

  disko = {
    root_disk = "/dev/disk/by-id/nvme-PC_SN8000S_SDEPNRG-2T00-1006_25290K800525";
    layout = "btrfs-lvm";
    managed = true;
    swap_size = "32G";
    installer.enable = true;
  };

  impermanence = {
    enable = true;
    rollback_backend = "btrfs";
    home_mode = "user-managed";
    persisted_paths = [
      "/var/lib/libvirt"
      "/var/log"
      "/var/lib/bluetooth"
      "/var/lib/systemd/backlight"
      "/var/lib/fprint"
    ];
  };

  hibernation = true;

  labels = {
    tailscale_authority = "true";
    vendor = "hp";
  };

  monitoring = {
    enabled = true;
    always_on = false;
    exporters = [
      "node"
      "smartctl"
    ];
  };
}
