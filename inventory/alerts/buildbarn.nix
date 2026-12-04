let
  inherit (import ./_templates.nix) host;
in
{
  groups = [
    {
      name = "buildbarn";
      interval = "1m";
      rules = [
        {
          alert = "BuildbarnServiceDown";
          expr = ''max by (instance, name) (node_systemd_unit_state{name=~"buildbarn-(storage|frontend|scheduler|router|toolchains|runner|worker)[.]service", state="active"}) == 0'';
          for = "5m";
          labels.severity = "critical";
          annotations = {
            summary = "{{ $labels.name }} on ${host} is not active";
            description = "Remote builds on the host fail or fall back to local builds. Check: journalctl -u {{ $labels.name }}";
          };
        }

        {
          alert = "BuildbarnAffinityGcFailed";
          expr = ''max by (instance) (node_systemd_unit_state{name="buildbarn-affinity-gc.service", state="failed"}) == 1'';
          for = "1h";
          labels.severity = "warning";
          annotations = {
            summary = "Affinity state cleanup failed on ${host}";
            description = "Unused rustc incremental directories are not deleted and fill the disk. Check: journalctl -u buildbarn-affinity-gc";
          };
        }
      ];
    }
  ];
}
