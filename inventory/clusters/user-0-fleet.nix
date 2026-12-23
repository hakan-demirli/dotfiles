{
  id = "user-0-fleet";
  description = "Slurm cluster spanning the machines owned and operated by user-0";
  kind = "single-user";
  state = "active";

  lifecycle.created_at = "2025-01-01";

  ownership = {
    class = "personal";
    team = "team-user-0";
  };

  scheduler = {
    kind = "slurm";
    controllers = [ "vps-oracle-0" ];
    partitions.laptops = {
      nodes = [ "laptop-0" ];
      default = false;
      max_time = "01:00:00";
    };
    partitions.servers = {
      nodes = [
        "server-dev-1"
        "server-dev-2"
        "server-dev-3"
        "server-dev-4"
        "server-dev-5"
      ];
      default = true;
      max_time = "24:00:00";
    };
  };

  remote_execution = {
    scheduler = "vps-oracle-0";
    storage = [
      "server-dev-1"
      "server-dev-3"
    ];
    storage_size_gib = 256;
    action_memory_gib = 16;
  };

  nix_farm = {
    scheduler = "vps-oracle-0";
    builders = [
      "server-dev-1"
      "server-dev-2"
      "server-dev-3"
      "server-dev-4"
      "server-dev-5"
    ];
    # The dev servers with the most free disk space.
    storage = [
      "server-dev-1"
      "server-dev-4"
      "server-dev-5"
    ];
    systems = [
      "x86_64-linux"
      "i686-linux"
      "aarch64-linux"
      "riscv64-linux"
    ];
    cache_public_key = "binary-cache-key:YUqGpOpjoO0zIREJVH0PAdjy9L3DWi917Z8/eFqQqy8=";
  };

  members = {
    hosts = [
      "handheld-0"
      "laptop-0"
      "laptop-1"
      "server-dev-1"
      "server-dev-2"
      "server-dev-3"
      "server-dev-4"
      "server-dev-5"
      "vps-oracle-0"
    ];
    deployment_roles = [ ];
  };

  access = {
    users = [ ];
    teams = [
      {
        team = "team-user-0";
        unix_tier = "admin";
        can_submit_to = [ ];
      }
    ];
  };

  network = {
    intra_cluster = "mesh";
    egress = {
      clusters = [ ];
      internet = true;
    };
    ingress = {
      clusters = [ ];
      public = [ ];
    };
    services = {
      buildbarn-scheduler = {
        port = 8982;
        role = "controller";
      };
      buildbarn-scheduler-workers = {
        port = 8983;
        role = "controller";
      };
      # The scheduler on the controller reads actions from the storage hosts.
      buildbarn-storage = {
        port = 8981;
        role = "compute";
      };
      cliproxyapi = {
        port = 8317;
        role = "controller";
      };
      forgejo = {
        port = 3001;
        role = "controller";
      };
      nixbot = {
        port = 8010;
        role = "controller";
      };
      # Caddy serves the home.arpa names here and keeps port 80 public for ACME.
      tailnet-sites = {
        port = 80;
        role = "controller";
        firewall = "public";
      };
      # Hosts outside the farm read the farm cache here.
      nix-cache = {
        port = 5101;
        role = "controller";
      };
      nix-farm-scheduler = {
        port = 50052;
        role = "controller";
      };
      nix-farm-cache-index = {
        port = 5751;
        role = "controller";
      };
      nix-farm-storage-control = {
        port = 3901;
        role = "controller";
      };
      nix-farm-agents = {
        port = 8011;
        role = "controller";
      };
      nix-farm-builder = {
        port = 50052;
        role = "compute";
      };
      nix-farm-storage = {
        port = 3901;
        role = "compute";
      };
      nix-farm-storage-admin = {
        port = 3903;
        role = "compute";
      };
      ntfy = {
        port = 8111;
        role = "controller";
      };
      opencode = {
        port = 4096;
        role = "compute";
      };
      syslog = {
        port = 5514;
        role = "controller";
        clients = [
          "cluster-router-0"
          "cluster-router-1"
        ];
      };
    };
  };

  keys = {
    ssh = [ ];
    age = [ ];
  };
}
