{
  groups = [
    {
      name = "wifi";
      interval = "5m";
      rules = [
        {
          alert = "WifiUntracked";
          expr = "last_over_time(fleet_wifi_untracked_networks[8d]) > 0";
          labels.severity = "info";
          annotations = {
            summary = "{{ $labels.host }} has {{ $value }} Wi-Fi networks that are not in the repo";
            description = "Show them with 'sudo wifi-untracked' on the host. Add them to secrets/wifi/networks.yaml or forget them on the host.";
          };
        }
      ];
    }
  ];
}
