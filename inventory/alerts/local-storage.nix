{
  groups = [
    {
      name = "local-storage";
      interval = "1m";
      rules = [
        {
          alert = "LocalStorageDiskMissing";
          expr = "fleet_local_storage_disk_present == 0";
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "{{ $labels.host }} does not see its disk {{ $labels.disk }}";
            description = "The host runs without /scratch. Check that the disk is seated and has power. Check: lsblk, journalctl -k -g nvme";
          };
        }

        {
          alert = "LocalStorageNotMounted";
          expr = "fleet_local_storage_mounted == 0 unless on (host) fleet_local_storage_disk_present == 0";
          for = "10m";
          labels.severity = "critical";
          annotations = {
            summary = "{{ $labels.host }} did not mount {{ $labels.mountpoint }}";
            description = "Every declared disk is attached, but the path is not mounted. Check: systemctl status scratch.mount";
          };
        }
      ];
    }
  ];
}
