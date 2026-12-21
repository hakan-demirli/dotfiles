{
  id = "server-dev-4";
  deployment_roles = [ "server-dev" ];
  topology_roles = [ "compute" ];
  state = "provisioned";
  slurm_features = [
    "intel"
    "workstation"
  ];
  slurm_weight = 100;
  system_reserved.memory_mib = 4096;
  nix_builds = {
    jobs = 2;
    memory_mib = 8192;
    evaluation_memory_mib = 16384;
  };
  remote_execution_worker = {
    slots = 8;
    cache_gib = 32;
    affinity = false;
  };

  location.kind = "workstation";

  ownership = {
    class = "borrowed";
    owner = "user-0";
    operator = "user-0";
    custodian = "user-0";
  };

  hardware = {
    chassis = "ASRock Z890 Taichi OCF";
    cpu_vendor = "intel";
    cpu_sockets = 1;
    cpu_cores_per_socket = 6;
    cpu_threads_per_core = 1;
    cpu_efficiency_cores_per_socket = 8;
    cpu_model = "Intel(R) Core(TM) Ultra 5 245K";
    ram_mib = 32768;
    arch = "x86_64-linux";
  };

  disko = {
    root_disk = "/dev/disk/by-id/nvme-KINGSTON_SNV3S1000G_50026B73841F9FA7";
    layout = "btrfs-lvm";
    managed = true;
    swap_size = "32G";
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

  keys.age = [ "age1n363hv8cp5qs6yzfexweymht863a5acp0aeyuv7jxy2wunqvs53qqc373p" ];

  labels = {
    tailscale_authority = "true";
    ssh_host_ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF1xVeN9lusxogc2Wcrtb5rNqPcxUgwNWWZpzJ0EVcb0";
  };

  monitoring = {
    enabled = true;
    exporters = [
      "node"
      "smartctl"
    ];
  };
}
