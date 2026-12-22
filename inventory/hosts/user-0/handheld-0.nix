{
  id = "handheld-0";
  deployment_roles = [ "handheld" ];
  topology_roles = [ "external" ];
  state = "provisioned";
  location.kind = "laptop";

  ownership = {
    class = "personal";
    owner = "user-0";
    operator = "user-0";
    custodian = "user-0";
  };

  hardware = {
    cpu_vendor = "qualcomm";
    cpu_sockets = 1;
    cpu_cores_per_socket = 5;
    cpu_threads_per_core = 1;
    cpu_efficiency_cores_per_socket = 3;
    cpu_model = "Qualcomm Snapdragon 8 Gen 2 (QCS8550)";
    ram_mib = 8192;
    arch = "aarch64-linux";
    mainboard = "retroid-pocket-6";
  };

  disko = {
    root_disk = "/dev/mmcblk0";
    layout = "btrfs-single";
    managed = true;
    swap_size = "8G";
  };

  impermanence = {
    enable = true;
    rollback_backend = "btrfs";
    home_mode = "user-managed";
    persisted_paths = [
      "/var/log"
      "/var/lib/bluetooth"
      "/var/lib/systemd/backlight"
    ];
  };

  boot.efi_registration = "fallback";

  labels = {
    backlight = "ae94000.dsi.0";
    disk_image = "true";
    tailscale_authority = "true";
  };

  monitoring = {
    enabled = true;
    always_on = false;
    exporters = [ "node" ];
  };
}
