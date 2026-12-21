{
  id = "server-dev-2";
  deployment_roles = [ "server-dev" ];
  topology_roles = [ "compute" ];
  state = "provisioned";
  slurm_features = [
    "intel"
    "workstation"
    "fpga-vivado"
  ];
  slurm_weight = 100;
  system_reserved.memory_mib = 8192;
  nix_builds = {
    jobs = 4;
    memory_mib = 16384;
    evaluation_memory_mib = 16384;
  };
  remote_execution_worker = {
    slots = 12;
    cache_gib = 12;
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
    cpu_vendor = "intel";
    cpu_sockets = 1;
    cpu_cores_per_socket = 8;
    cpu_threads_per_core = 2;
    cpu_efficiency_cores_per_socket = 4;
    cpu_model = "12th Gen Intel(R) Core(TM) i7-12700";
    ram_mib = 65536;
    arch = "x86_64-linux";
  };

  disko = {
    root_disk = "/dev/disk/by-id/nvme-SK_hynix_BC711_HFM512GD3JX013N_FYC6N012211306C69";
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

  keys.age = [ "age126dktgp2f8928dkfgeg7shkwj7syuu4q2h0m79j87vujm46gcupqqvxz4d" ];

  labels = {
    tailscale_authority = "true";
    ssh_host_ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFMzzmhlvCbmbpDDLdmFFCLWztz51qwdDS5IgrkIyEgO";
  };

  monitoring = {
    enabled = true;
    exporters = [
      "node"
      "smartctl"
    ];
  };
}
