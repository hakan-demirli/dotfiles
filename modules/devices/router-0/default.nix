args:
import ../_openwrt-router args {
  id = "router-0";
  model = "gl-be10000";
  lan = "router-0-lan";
  ulaPrefix = "fdd5:202d:8fc::/48";

  # A new SSID makes every client pair again and must change
  # secrets/wifi/networks.yaml too.
  wifi = {
    country = "DE";
    ssid = "r00";
  };

  segments = [
    {
      name = "iot";
      label = "IoT";
      gateway = "192.168.70.1";
      internet = false;
      hosts = [
        {
          name = "plug-0";
          ipv4 = "192.168.70.2";
          mac.path = [
            "iot"
            "devices"
            "plug_0_mac"
          ];
          lanAccess = {
            name = "Shelly-Web";
            ports = [
              80
              443
            ];
          };
        }
        {
          name = "bulb-0";
          ipv4 = "192.168.70.3";
          mac.path = [
            "iot"
            "devices"
            "bulb_0_mac"
          ];
          lanAccess = {
            name = "Shelly-Bulb-Web";
            ports = [
              80
              443
            ];
          };
        }
      ];
    }
    {
      name = "guest";
      label = "Guest";
      gateway = "192.168.71.1";
      internet = true;
    }
  ];

  wanBlocked = [
    {
      name = "switch-0";
      mac = {
        source = "secrets/switch-0/deploy.yaml";
        path = [ "switchMac" ];
      };
    }
  ];
}
