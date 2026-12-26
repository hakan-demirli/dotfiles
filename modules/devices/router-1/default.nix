args:
import ../_openwrt-router args {
  id = "router-1";
  model = "gl-mt3600be";
  lan = "router-1-lan";
  ulaPrefix = "fd62:1f87:3636::/48";

  wifi = {
    country = "DE";
    ssid = "r01";
  };
}
