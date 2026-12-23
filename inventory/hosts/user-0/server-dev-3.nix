{
  id = "server-dev-3";
  deployment_roles = [
    "server-dev"
    "fleet-deploy-controller"
  ];
  topology_roles = [ "compute" ];
  state = "provisioned";
  slurm_features = [
    "amd"
    "workstation"
  ];
  slurm_weight = 100;
  system_reserved.memory_mib = 8192;
  nix_builds = {
    jobs = 8;
    memory_mib = 4096;
    evaluation_memory_mib = 24576;
  };
  remote_execution_worker = {
    slots = 24;
    cache_gib = 32;
  };

  location.kind = "workstation";

  ownership = {
    class = "personal";
    owner = "user-0";
    operator = "user-0";
    custodian = "user-0";
  };

  hardware = {
    chassis = "Framework Desktop";
    cpu_vendor = "amd";
    cpu_sockets = 1;
    cpu_cores_per_socket = 16;
    cpu_threads_per_core = 2;
    cpu_model = "AMD Ryzen AI MAX+ 395 with Radeon 8060S";
    ram_mib = 131072;
    arch = "x86_64-linux";
    gpu = "amd";
  };

  disko = {
    root_disk = "/dev/disk/by-id/nvme-WD_BLACK_SN850X_4000GB_2548GE400033";
    layout = "btrfs-lvm";
    managed = true;
    swap_size = "32G";
  };

  local_storage = {
    scratch = {
      disk = "/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_with_Heatsink_1TB_S6WSNS0TA15950R";
      extra_disks = [
        "/dev/disk/by-id/nvme-Samsung_SSD_980_PRO_with_Heatsink_1TB_S6WSNS0RC07102M"
      ];
    };
    persistent_tmp = [ "opencode" ];
  };

  impermanence = {
    enable = true;
    rollback_backend = "btrfs";
    home_mode = "user-managed";
    persisted_paths = [
      "/var/lib/libvirt"
      "/var/log"
    ];
  };

  labels = {
    tailscale_authority = "true";
    sunshine = "headless";
    ssh_host_ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN4qFJ/vk+RG3CoCjSzvQLARdYKs+W4Ax3sU71HqdTTZ";
    nixos_hardware = "framework/desktop/amd-ai-max-300-series";
    nix_cache_public_key = "fleet-deploy-cache-1:AUwjF2bmOUGf3avvHUkJ6mKafc6O76ir5tCSWAxrIP4=";
  };

  deploy.controller = true;
  deploy.hold.reason = "local storage moves /tmp at the next reboot";

  monitoring = {
    enabled = true;
    exporters = [
      "node"
      "smartctl"
    ];
  };
}
