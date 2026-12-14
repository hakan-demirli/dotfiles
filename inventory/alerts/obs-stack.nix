let
  inherit (import ./_templates.nix) host;
in
{
  groups = [
    {
      name = "obs-stack";
      interval = "60s";
      rules = [
        {
          alert = "VictoriaMetricsDataGrowingFast";
          expr = ''
            sum by (instance) (deriv(vm_data_size_bytes{job="victoriametrics"}[6h])) * 7 * 24 * 3600
            > sum by (instance) (vm_free_disk_space_bytes{job="victoriametrics"})
          '';
          for = "1h";
          labels.severity = "warning";
          annotations = {
            summary = "VictoriaMetrics on ${host} will fill the disk within 7 days";
            description = "Lower the retention or filter ingest.";
          };
        }

        {
          alert = "ScrapeFailingSustained";
          expr = ''
            (
              rate(vm_promscrape_scrapes_failed_total[15m])
              /
              (rate(vm_promscrape_scrapes_total[15m]) > 0)
            ) > 0.5
          '';
          for = "30m";
          labels.severity = "warning";
          annotations = {
            summary = "Scrapes failing for {{ $labels.job }}";
            description = "Over half of the scrapes fail.";
          };
        }

        {
          alert = "ServiceMetricsDown";
          expr = ''up{job=~"harmonia|victorialogs|victoriametrics"} == 0'';
          for = "15m";
          labels.severity = "warning";
          annotations = {
            summary = "{{ $labels.job }} on ${host} does not answer scrapes";
            description = "Its alerts and dashboard panels get no data. Check the service and the tailnet path from VictoriaMetrics.";
          };
        }

        {
          alert = "VictoriaLogsIngestSurge";
          expr = ''
            sum by (instance) (rate(vl_rows_ingested_total{job="victorialogs"}[6h]))
            > 5 * median_over_time(sum by (instance) (rate(vl_rows_ingested_total{job="victorialogs"}[6h]))[30d:6h])
          '';
          for = "1h";
          labels.severity = "warning";
          annotations = {
            summary = "VictoriaLogs on ${host} receives five times more log lines than usual";
            description = "A unit probably logs in a loop. Find it with the LogsQL query: _time:1h | stats by (host, unit) count() rows | sort by (rows desc) | limit 10";
          };
        }

        {
          alert = "Watchdog";
          expr = "vector(1)";
          for = "0m";
          labels.severity = "none";
          annotations = {
            summary = "vmalert alive";
            description = "Always fires. If it stops, alerting is broken.";
          };
        }

        {
          alert = "NoAlertsFiringWhenExpected";
          expr = ''absent(ALERTS{alertname="Watchdog"})'';
          for = "5m";
          labels.severity = "warning";
          annotations = {
            summary = "Alerting is broken";
            description = "The Watchdog alert is missing. Check vmalert and VictoriaMetrics.";
          };
        }
      ];
    }
  ];
}
