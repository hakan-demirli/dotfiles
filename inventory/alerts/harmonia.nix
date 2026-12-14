let
  inherit (import ./_templates.nix) host;
  narRequests =
    selector:
    ''sum by (instance) (increase(harmonia_http_requests_total{job="harmonia",path=~"/nar/.+"${selector}}[6h]))'';
  missingNars = narRequests '',status="404"'';
in
{
  groups = [
    {
      name = "harmonia";
      interval = "60s";
      rules = [
        {
          alert = "HarmoniaNarMissing";
          expr = ''
            ${missingNars} > 20
            and ${missingNars} > 0.05 * ${narRequests ""}
          '';
          for = "30m";
          labels.severity = "warning";
          annotations = {
            summary = "The binary cache on ${host} misses NARs";
            description = "{{ humanize $value }} NAR requests in 6 hours, over 5% of all, got 404. The clients know these paths from the narinfo, but the cache does not have the NAR. Nix then builds the path or fails. Check the garbage collection on the cache host.";
          };
        }
      ];
    }
  ];
}
