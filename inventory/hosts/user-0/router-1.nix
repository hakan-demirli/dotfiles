{
  id = "router-1";
  hostname = "router-1";
  deployment_roles = [ ];
  topology_roles = [ "external" ];
  state = "planned";

  location.kind = "network-equipment";

  ownership = {
    class = "personal";
    owner = "user-0";
    operator = "user-0";
    custodian = "user-0";
  };

  hardware = {
    cpu_vendor = "mediatek";
    cpu_sockets = 1;
    cpu_cores_per_socket = 4;
    cpu_threads_per_core = 1;
    cpu_model = "MediaTek MT7987A";
    ram_mib = 512;
    arch = "aarch64-linux";
    os = "openwrt";
    chassis = "GL.iNet GL-MT3600BE (Beryl 7)";
  };

  monitoring = {
    enabled = true;
    always_on = false;
    exporters = [ "node" ];
  };

  labels = {
    device_type = "openwrt-mt3600be";
    tailscale_tag = "tag:router";
    tailscale_login_server = "sshr.polarbearvuzi.com";
    wifi_wan = "true";
  };
}
