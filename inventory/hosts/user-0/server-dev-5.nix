{
  id = "server-dev-5";
  deployment_roles = [ "server-dev" ];
  topology_roles = [ "compute" ];
  state = "provisioned";
  slurm_features = [
    "intel"
    "workstation"
  ];
  slurm_weight = 100;
  system_reserved.memory_mib = 8192;
  nix_builds = {
    jobs = 2;
    memory_mib = 2048;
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
    chassis = "HP Pro Tower 400 G9 PCI Desktop PC";
    cpu_vendor = "intel";
    cpu_sockets = 1;
    cpu_cores_per_socket = 8;
    cpu_threads_per_core = 2;
    cpu_efficiency_cores_per_socket = 4;
    cpu_model = "12th Gen Intel(R) Core(TM) i7-12700";
    ram_mib = 24576;
    arch = "x86_64-linux";
  };

  disko = {
    root_disk = "/dev/disk/by-id/nvme-SAMSUNG_MZVLQ512HBLU-00BH1_S671NX8TC80443";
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

  keys.age = [ "age1km5maygx5d2yhjh3jz05n4ypq3sz78rx4ntr532kpza6u3drnpkqq48r7h" ];

  labels = {
    tailscale_authority = "true";
    ssh_host_ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINFcHZ77Xht6PMdPFF13/QwPHitoYJxeYK4cx+TRqyKK";
  };

  monitoring = {
    enabled = true;
    exporters = [
      "node"
      "smartctl"
    ];
  };
}
