{
  cluster,
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  inherit (inputs.self.lib) forge;
  datasource = {
    type = "prometheus";
    uid = "\${datasource}";
  };
  metricsDirectory = "/var/lib/prometheus-node-exporter-textfiles";
  provisionedHosts = lib.sort (a: b: a.id < b.id) (
    lib.filter (host: host.state == "provisioned") (lib.attrValues (cluster.hosts or { }))
  );
  boolString = value: if value then "true" else "false";
  prometheusLabel = value: lib.replaceStrings [ "\\" "\"" "\n" ] [ "\\\\" "\\\"" "\\n" ] value;
  monitoringPolicyLines = map (
    host:
    let
      enabled = host.monitoring.enabled or true;
      alwaysOn = host.monitoring.always_on or true;
      exporters = host.monitoring.exporters or [ ];
      mode =
        if !enabled then
          "disabled"
        else if alwaysOn then
          "always_on"
        else
          "optional";
      hasExporter = exporter: enabled && lib.elem exporter exporters;
    in
    ''fleet_monitoring_policy_info{host="${prometheusLabel host.id}",mode="${mode}",node="${boolString (hasExporter "node")}",smartctl="${boolString (hasExporter "smartctl")}"} 1''
  ) provisionedHosts;
  monitoringPolicyMetrics = pkgs.writeText "fleet-monitoring-policy.prom" ''
    # HELP fleet_monitoring_policy_info Inventory monitoring policy for provisioned fleet hosts.
    # TYPE fleet_monitoring_policy_info gauge
    ${lib.concatStringsSep "\n" monitoringPolicyLines}
  '';
  expectedTagLines = lib.concatMap (
    host:
    map (
      tag: ''fleet_expected_tag_info{host="${prometheusLabel host.id}",tag="${prometheusLabel tag}"} 1''
    ) (inputs.self.lib.intent.hostPolicyTags.${host.id} or [ ])
  ) provisionedHosts;
  expectedTagMetrics = pkgs.writeText "fleet-expected-tags.prom" ''
    # HELP fleet_expected_tag_info Expected headscale ACL policy tag per provisioned host.
    # TYPE fleet_expected_tag_info gauge
    ${lib.concatStringsSep "\n" expectedTagLines}
  '';
  tailnetMetricsCollector = pkgs.writeShellApplication {
    name = "collect-fleet-tailnet-metrics";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.headscale
      pkgs.jq
    ];
    text = ''
      mkdir -p ${metricsDirectory}
      output="$(mktemp ${metricsDirectory}/fleet-tailnet.prom.XXXXXX)"
      trap 'rm -f "$output"' EXIT

      nodes="$(headscale nodes list --output json)"

      {
        printf '%s\n' '# HELP fleet_tailnet_node_status Headscale node state: 1=offline, 2=online.'
        printf '%s\n' '# TYPE fleet_tailnet_node_status gauge'
        printf '%s' "$nodes" | jq -r '
          def prom_escape:
            gsub("\\\\"; "\\\\\\\\")
            | gsub("\""; "\\\"")
            | gsub("\n"; "\\n");
          .[]
          | (.given_name // .name) as $host
          | ([.ip_addresses[]? | select(test("^[0-9]+[.]"))][0] // "") as $ipv4
          | ([.tags[]?] | sort | join(",")) as $tags
          | "fleet_tailnet_node_status{host=\"\($host | prom_escape)\",ipv4=\"\($ipv4 | prom_escape)\",tags=\"\($tags | prom_escape)\"} \(if .online then 2 else 1 end)"
        '
        printf '%s\n' '# HELP fleet_tailnet_node_tag_info Headscale ACL policy tag currently on a tailnet node.'
        printf '%s\n' '# TYPE fleet_tailnet_node_tag_info gauge'
        printf '%s' "$nodes" | jq -r '
          def prom_escape:
            gsub("\\\\"; "\\\\\\\\")
            | gsub("\""; "\\\"")
            | gsub("\n"; "\\n");
          .[]
          | (.given_name // .name) as $host
          | .tags[]?
          | "fleet_tailnet_node_tag_info{host=\"\($host | prom_escape)\",tag=\"\(. | prom_escape)\"} 1"
        '
      } > "$output"

      chmod 0644 "$output"
      mv "$output" ${metricsDirectory}/fleet-tailnet.prom
      trap - EXIT
    '';
  };
  mainRevisionCollector = pkgs.writeShellApplication {
    name = "collect-dotfiles-main-revision";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.jq
    ];
    text = ''
      mkdir -p ${metricsDirectory}
      output="$(mktemp ${metricsDirectory}/fleet-main-revision.prom.XXXXXX)"
      trap 'rm -f "$output"' EXIT

      revision="$(
        curl -fsSL --connect-timeout 10 --max-time 30 \
          ${lib.escapeShellArg "${forge.url}/api/v1/repos/${forge.owner}/dotfiles/branches/main"} \
          | jq -er '.commit.id | select(test("^[0-9a-f]{40}$"))'
      )"
      shortRevision="''${revision:0:12}"

      {
        printf '%s\n' '# HELP fleet_configuration_main_info Current commit on the dotfiles main branch.'
        printf '%s\n' '# TYPE fleet_configuration_main_info gauge'
        printf 'fleet_configuration_main_info{revision="%s",short_revision="%s"} 1\n' \
          "$revision" "$shortRevision"
        printf '%s\n' '# HELP fleet_configuration_main_fetch_timestamp_seconds Last successful main-branch revision check.'
        printf '%s\n' '# TYPE fleet_configuration_main_fetch_timestamp_seconds gauge'
        printf 'fleet_configuration_main_fetch_timestamp_seconds %s\n' "$(date +%s)"
      } > "$output"

      chmod 0644 "$output"
      mv "$output" ${metricsDirectory}/fleet-main-revision.prom
      trap - EXIT
    '';
  };

  healthyThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "red";
        value = null;
      }
      {
        color = "green";
        value = 1;
      }
    ];
  };
  percentThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "green";
        value = null;
      }
      {
        color = "orange";
        value = 70;
      }
      {
        color = "red";
        value = 85;
      }
    ];
  };
  availabilityThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "red";
        value = null;
      }
      {
        color = "orange";
        value = 95;
      }
      {
        color = "green";
        value = 99;
      }
    ];
  };
  uptimeThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "orange";
        value = null;
      }
      {
        color = "green";
        value = 3600;
      }
    ];
  };
  warningThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "green";
        value = null;
      }
      {
        color = "red";
        value = 1;
      }
    ];
  };
  alertWarningThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "green";
        value = null;
      }
      {
        color = "orange";
        value = 1;
      }
    ];
  };
  neutralThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "blue";
        value = null;
      }
    ];
  };
  upMappings = [
    {
      type = "value";
      options = {
        "0" = {
          color = "red";
          index = 0;
          text = "DOWN";
        };
        "1" = {
          color = "green";
          index = 1;
          text = "UP";
        };
      };
    }
  ];
  clearMappings = [
    {
      type = "value";
      options."0" = {
        color = "green";
        index = 0;
        text = "CLEAR";
      };
    }
  ];
  targetMappings = [
    {
      type = "value";
      options = {
        "0" = {
          color = "red";
          index = 0;
          text = "DOWN";
        };
        "1" = {
          color = "gray";
          index = 1;
          text = "OFFLINE";
        };
        "2" = {
          color = "green";
          index = 2;
          text = "UP";
        };
        "3" = {
          color = "gray";
          index = 3;
          text = "N/A";
        };
      };
    }
    {
      type = "special";
      options = {
        match = "null";
        result = {
          color = "gray";
          index = 4;
          text = "N/A";
        };
      };
    }
  ];
  monitoringModeMappings = [
    {
      type = "value";
      options = {
        "0" = {
          color = "gray";
          index = 0;
          text = "DISABLED";
        };
        "1" = {
          color = "blue";
          index = 1;
          text = "OPTIONAL";
        };
        "2" = {
          color = "green";
          index = 2;
          text = "ALWAYS ON";
        };
      };
    }
  ];
  tailnetMappings = [
    {
      type = "value";
      options = {
        "0" = {
          color = "gray";
          index = 0;
          text = "NOT ENROLLED";
        };
        "1" = {
          color = "gray";
          index = 1;
          text = "OFFLINE";
        };
        "2" = {
          color = "green";
          index = 2;
          text = "ONLINE";
        };
      };
    }
  ];
  overallMappings = [
    {
      type = "value";
      options = {
        "0" = {
          color = "red";
          index = 0;
          text = "DOWN";
        };
        "1" = {
          color = "gray";
          index = 1;
          text = "OFFLINE";
        };
        "2" = {
          color = "green";
          index = 2;
          text = "UP";
        };
        "3" = {
          color = "gray";
          index = 3;
          text = "N/A";
        };
      };
    }
  ];
  notAvailableMapping = [
    {
      type = "special";
      options = {
        match = "null";
        result = {
          color = "gray";
          index = 0;
          text = "N/A";
        };
      };
    }
  ];
  freshnessMappings = [
    {
      type = "value";
      options = {
        "0" = {
          color = "blue";
          index = 0;
          text = "BEHIND";
        };
        "1" = {
          color = "orange";
          index = 1;
          text = "LOCAL / UNCOMMITTED";
        };
        "2" = {
          color = "green";
          index = 2;
          text = "CURRENT";
        };
        "3" = {
          color = "gray";
          index = 3;
          text = "UNKNOWN";
        };
        "4" = {
          color = "orange";
          index = 4;
          text = "HELD";
        };
        "5" = {
          color = "red";
          index = 5;
          text = "FAILED";
        };
      };
    }
  ];
  severityMappings = [
    {
      type = "value";
      options = {
        critical = {
          color = "red";
          index = 0;
          text = "CRITICAL";
        };
        warning = {
          color = "orange";
          index = 1;
          text = "WARNING";
        };
        info = {
          color = "blue";
          index = 2;
          text = "INFO";
        };
      };
    }
  ];
  freshnessExpression =
    {
      info,
      key,
      revisionLabel,
    }:
    let
      upgradeState = state: ''
        ${info} * on(host) group_left() max by (host) (fleet_upgrade_state{state="${state}"} == 1)
      '';
    in
    ''
      label_replace(
        (
          (${info}{revision_kind="git"} * on(revision) group_left() fleet_configuration_main_info * 2)
          or on(${key}) (${upgradeState "failed"} * 5)
          or on(${key}) (${upgradeState "held"} * 4)
          or on(${key}) (${info}{revision_kind="local"} * 0 + 1)
          or on(${key}) (${info}{revision_kind="unknown"} * 0 + 3)
          or on(${key}) (${info} * 0)
        ),
        "${revisionLabel}", "$1", "revision", "(.{1,12}).*"
      )
    '';
  configurationFreshnessExpression = ''
    ${freshnessExpression {
      info = "fleet_nixos_system_info";
      key = "host";
      revisionLabel = "deployed_revision";
    }}
    * on() group_left(main_revision)
    label_replace(fleet_configuration_main_info, "main_revision", "$1", "short_revision", "(.*)")
  '';
  homeFreshnessExpression = freshnessExpression {
    info = "fleet_home_manager_generation_info";
    key = "host, user";
    revisionLabel = "home_revision";
  };
  freshnessStatusOverrides = [
    {
      matcher = {
        id = "byName";
        options = "Status";
      };
      properties = [
        {
          id = "mappings";
          value = freshnessMappings;
        }
        {
          id = "custom.cellOptions";
          value.type = "color-text";
        }
      ];
    }
  ];

  withHost = expression: ''label_replace(${expression}, "host", "$1", "instance", "([^.:]+).*")'';
  failedUnitsExpression = withHost ''
    label_replace(node_systemd_unit_state{job="fleet-node",state="failed"} == 1, "manager", "system", "instance", ".*")
    or label_replace(fleet_user_systemd_unit_failed{job="fleet-node"}, "manager", "$1", "user", "(.*)")
  '';
  monitoringPolicyStatusExpression = ''
    label_replace(
      (
        (fleet_monitoring_policy_info{mode="disabled"} * 0)
        or (fleet_monitoring_policy_info{mode="optional"} * 0 + 1)
        or (fleet_monitoring_policy_info{mode="always_on"} * 0 + 2)
      ),
      "signal", "Policy", "host", ".*"
    )
  '';
  tailnetStatusExpression = ''
    label_replace(
      (
        (fleet_tailnet_node_status and on(host) fleet_monitoring_policy_info)
        or on(host) (fleet_monitoring_policy_info * 0)
      ),
      "signal", "Tailnet", "host", ".*"
    )
  '';
  nodeStatusExpression = ''
    label_replace(
      (
        (${withHost ''up{job="fleet-node",always_on="true"}''} * 2)
        or (${withHost ''up{job="fleet-node",always_on="false"}''} + 1)
        or on(host) (fleet_monitoring_policy_info{node="false"} * 0 + 3)
      ),
      "signal", "Node exporter", "host", ".*"
    )
  '';
  smartStatusExpression = ''
    label_replace(
      (
        (${withHost ''up{job="fleet-smartctl",always_on="true"}''} * 2)
        or (${withHost ''up{job="fleet-smartctl",always_on="false"}''} + 1)
        or on(host) (fleet_monitoring_policy_info{smartctl="false"} * 0 + 3)
      ),
      "signal", "SMART exporter", "host", ".*"
    )
  '';
  monitoringStatusExpression = ''
    (${monitoringPolicyStatusExpression})
    or (${tailnetStatusExpression})
    or (${nodeStatusExpression})
    or (${smartStatusExpression})
  '';
  diskStatusExpression = ''
    (
      (
        smartctl_device_smart_status{job="fleet-smartctl"}
        unless on(instance, device) (smartctl_device_critical_warning{job="fleet-smartctl"} > 0)
        unless on(instance, device) (
          smartctl_device_available_spare{job="fleet-smartctl"}
          <= smartctl_device_available_spare_threshold{job="fleet-smartctl"}
        )
        or (smartctl_device_critical_warning{job="fleet-smartctl"} > 0) * 0
        or (
          smartctl_device_available_spare{job="fleet-smartctl"}
          <= smartctl_device_available_spare_threshold{job="fleet-smartctl"}
        ) * 0
      )
      and on(instance) (up{job="fleet-smartctl"} == 1)
      and on(instance, device) (
        timestamp(smartctl_device_smart_status{job="fleet-smartctl"}) > time() - 300
      )
      and on(instance, device) (smartctl_device_smartctl_exit_status{job="fleet-smartctl"} % 8 == 0)
    )
    or on(instance, device) (
      max by(instance, device) (last_over_time(smartctl_device{job="fleet-smartctl"}[24h])) * 0 + 2
    )
  '';
  diskDailyWritesExpression = ''
    (
      smartctl_device_bytes_written{job="fleet-smartctl"}
      - smartctl_device_bytes_written{job="fleet-smartctl"} offset 24h
    )
    and (resets(smartctl_device_bytes_written{job="fleet-smartctl"}[24h]) == 0)
    and on(instance, device) (
      count by(instance, device) (
        count by(instance, device, serial_number) (
          last_over_time(smartctl_device{job="fleet-smartctl"}[24h])
        )
      ) == 1
    )
    and on(instance, device) ((${diskStatusExpression}) != 2)
  '';
  diskHealthExpression = ''
    label_join(
      label_replace(
        (
          label_replace((${diskStatusExpression}), "reading", "Health", "__name__", ".*")
          or label_replace(smartctl_device_temperature{job="fleet-smartctl",temperature_type="current"}, "reading", "Temp", "__name__", ".*")
          or label_replace(smartctl_device_percentage_used{job="fleet-smartctl"}, "reading", "Used", "__name__", ".*")
          or label_replace(smartctl_device_available_spare{job="fleet-smartctl"}, "reading", "Spare", "__name__", ".*")
          or label_replace(smartctl_device_media_errors{job="fleet-smartctl"}, "reading", "Errors", "__name__", ".*")
          or label_replace((${diskDailyWritesExpression}), "reading", "Writes/d", "__name__", ".*")
          or on(instance, device, reading) label_replace((${diskStatusExpression}) * 0 - 1, "reading", "Writes/d", "__name__", ".*")
        ),
        "host", "$1", "instance", "([^.:]+).*"
      ),
      "disk", " / ", "host", "device"
    )
  '';
  activeAlertAge =
    selector:
    ''(time() - ALERTS_FOR_STATE{${selector}}) * ignoring(alertstate) ALERTS{alertstate="firing",${selector}}'';
  activeAlertsExpression = ''
    sort(
      label_replace(
        label_join(
          label_replace(
            label_replace(
              label_replace(
                label_replace(
                  (
                    label_replace(${activeAlertAge ''severity=~"critical|warning|info",host=""''}, "host", "$1", "instance", "([^.:]+).*")
                    or ${activeAlertAge ''severity=~"critical|warning|info",host!=""''}
                  ),
                  "resource", "wave $1", "wave", "(.+)"
                ),
                "resource", "partition $1", "partition", "(.+)"
              ),
              "resource", "$1", "device", "(.+)"
            ),
            "resource", "$1", "mountpoint", "(.+)"
          ),
          "where", " ", "host", "resource"
        ),
        "where", "$1", "where", "\\s*(.*?)\\s*"
      )
    )
  '';

  fleetUid = "fleet-revisions";
  fleetLogsUid = "fleet-logs";
  serviceFailuresUid = "service-failures";
  tailnetAddress = inputs.self.lib.tailnet.addresses.${config.networking.hostName};
  alertmanagerUrl = "http://${tailnetAddress}:${toString config.services.cluster-alertmanager.listenPort}/";
  vmalertUrl = "http://${tailnetAddress}:${toString config.services.cluster-vmalert.listenPort}/";

  mkPanelLink =
    {
      uid,
      panel,
      title,
    }:
    {
      inherit title;
      url = "/d/${uid}?viewPanel=${toString panel}&\${__url_time_range}";
      targetBlank = false;
    };
  mkDashboardLink =
    {
      uid,
      title,
      host ? ".*",
      manager ? ".*",
      unit ? ".*",
      timeRange ? "\${__url_time_range}",
    }:
    {
      inherit title;
      url = "/d/${uid}?var-host=${host}&var-manager=${manager}&var-unit=${unit}&${timeRange}";
      targetBlank = false;
    };
  mkHostLogsLink =
    host:
    mkDashboardLink {
      uid = fleetLogsUid;
      title = "Show this host's journal";
      inherit host;
    };
  mkExploreLink = source: targets: {
    title = "Inspect the source queries in Explore";
    targetBlank = false;
    url =
      let
        variables = [
          "\${datasource}"
          "\${__from}"
          "\${__to}"
        ];
        replacements = [
          "\${datasource:percentencode}"
          "\${__from}"
          "\${__to}"
        ];
        panes = builtins.toJSON {
          A = {
            datasource = source.uid;
            queries = map (target: target // { datasource = source; }) targets;
            range = {
              from = "\${__from}";
              to = "\${__to}";
            };
          };
        };
      in
      "/explore?schemaVersion=1&panes="
      + lib.replaceStrings (map lib.escapeURL variables) replacements (lib.escapeURL panes);
  };
  mkFieldLinks = name: links: {
    matcher = {
      id = "byName";
      options = name;
    };
    properties = [
      {
        id = "links";
        value = links;
      }
    ];
  };
  mkExternalLink =
    {
      title,
      url,
    }:
    {
      inherit title url;
      targetBlank = true;
    };
  mkAlertmanagerLink =
    {
      title,
      matchers,
    }:
    mkExternalLink {
      inherit title;
      url = "${alertmanagerUrl}#/alerts?filter=${lib.escapeURL "{${matchers}}"}";
    };
  slurmAlertLinks = [
    (mkAlertmanagerLink {
      title = "Show the Slurm alerts";
      matchers = ''alertgroup="slurm"'';
    })
    (mkDashboardLink {
      uid = fleetLogsUid;
      title = "Show Slurm controller and worker messages";
      manager = "system";
      unit = lib.escapeURL "slurmctld.service|slurmdbd.service|slurmd.service";
    })
  ];
  buildbarnAlertLinks = [
    (mkAlertmanagerLink {
      title = "Show the Buildbarn alerts";
      matchers = ''alertgroup="buildbarn"'';
    })
    (mkDashboardLink {
      uid = fleetLogsUid;
      title = "Show Buildbarn scheduler, router, storage and worker messages";
      manager = "system";
      unit = lib.escapeURL "buildbarn-scheduler.service|buildbarn-router.service|buildbarn-storage.service|buildbarn-worker.service|buildbarn-runner-.+.service";
    })
  ];
  buildbarnQueued = "sum(buildbarn_builder_in_memory_build_queue_tasks_scheduled_total) - sum(buildbarn_builder_in_memory_build_queue_tasks_queued_duration_seconds_count)";
  buildbarnExecuting = "sum(buildbarn_builder_in_memory_build_queue_tasks_queued_duration_seconds_count) - sum(buildbarn_builder_in_memory_build_queue_tasks_executing_duration_seconds_count)";
  buildbarnActionCacheGets =
    codes:
    ''sum(rate(buildbarn_blobstore_blob_access_operations_duration_seconds_count{job="buildbarn-frontend",backend_type="completeness_checking",storage_type="ac",operation="Get",grpc_code=~"${codes}"}[1h]))'';
  buildbarnByHost =
    quantile: metric: selector:
    "histogram_quantile(${quantile}, sum by (le, host) (${withHost "rate(${metric}_bucket{${selector}}[5m])"}))";
  nixFarmLinks = [
    (mkDashboardLink {
      uid = fleetLogsUid;
      title = "Show scheduler, builder, cache and CI messages";
      manager = "system";
      unit = lib.escapeURL "nix-grpc-daemon.service|garage.service|niks3.service|nixbot.service|nixbot-agent.service";
    })
  ];
  nixFarmQueued = ''sum(nix_grpc_sched{job="nix-farm-daemon",kind="queued"})'';
  nixFarmRunning = ''sum(nix_grpc_sched_system{job="nix-farm-daemon",kind="running"})'';
  nixFarmSlots = ''sum(nix_grpc_sched_system{job="nix-farm-daemon",kind="slots"})'';
  nixFarmCacheRequestTime =
    endpoint:
    ''sum(rate(api_s3_request_duration_sum{job="nix-farm-storage",api_endpoint="${endpoint}"}[5m])) / sum(rate(api_s3_request_duration_count{job="nix-farm-storage",api_endpoint="${endpoint}"}[5m]))'';
  nixFarmMemoryPeak =
    quantile:
    ''histogram_quantile(${quantile}, sum by (le) (increase(nix_grpc_build_memory_peak_bytes_bucket{job="nix-farm-daemon"}[1h])))'';
  fleetDashboardLinks = [
    {
      asDropdown = false;
      icon = "dashboard";
      includeVars = false;
      keepTime = true;
      tags = [ "fleet" ];
      targetBlank = false;
      title = "Fleet dashboards";
      tooltip = "";
      type = "dashboards";
      url = "";
    }
  ];
  mkSeriesColor = name: color: {
    matcher = {
      id = "byName";
      options = name;
    };
    properties = [
      {
        id = "color";
        value = {
          mode = "fixed";
          fixedColor = color;
        };
      }
    ];
  };
  mkTarget =
    {
      expression,
      legend,
      refId,
      instant ? false,
      format ? "time_series",
    }:
    {
      inherit
        datasource
        refId
        format
        ;
      editorMode = "code";
      expr = expression;
      legendFormat = legend;
      range = !instant;
      inherit instant;
    };
  mkRow =
    {
      id,
      title,
      y,
    }:
    {
      inherit id title;
      type = "row";
      collapsed = false;
      panels = [ ];
      gridPos = {
        h = 1;
        w = 24;
        x = 0;
        inherit y;
      };
    };
  mkStat =
    {
      id,
      title,
      expression,
      x ? 0,
      y ? 0,
      w ? 4,
      unit ? "short",
      decimals ? 0,
      min ? null,
      max ? null,
      thresholds ? percentThresholds,
      mappings ? [ ],
      colorMode ? "background",
      textMode ? "auto",
      legend ? "",
      links ? [ ],
      description ? "",
    }:
    {
      inherit
        id
        title
        description
        datasource
        ;
      type = "stat";
      gridPos = {
        h = 4;
        inherit w x y;
      };
      fieldConfig = {
        defaults = {
          inherit
            unit
            decimals
            min
            max
            thresholds
            mappings
            ;
          links =
            links
            ++ lib.optionals (lib.hasInfix "{{host}}" legend) [
              (mkHostLogsLink "\${__field.labels.host:percentencode}")
            ]
            ++ [
              (mkExploreLink datasource [
                {
                  expr = expression;
                  refId = "A";
                }
              ])
            ];
        };
        overrides = [ ];
      };
      options = {
        inherit colorMode textMode;
        graphMode = "area";
        justifyMode = "auto";
        orientation = "auto";
        reduceOptions = {
          calcs = [ "lastNotNull" ];
          fields = "";
          values = false;
        };
        showPercentChange = false;
        wideLayout = true;
      };
      targets = [
        (mkTarget {
          inherit expression legend;
          refId = "A";
          instant = true;
        })
      ];
    };
  mkTimeSeries =
    {
      id,
      title,
      targets,
      x ? 0,
      y ? 0,
      w ? 24,
      unit,
      min ? null,
      max ? null,
      links ? [ ],
      overrides ? [ ],
      description ? "",
    }:
    {
      inherit
        id
        title
        description
        datasource
        targets
        ;
      type = "timeseries";
      gridPos = {
        h = 8;
        inherit w x y;
      };
      fieldConfig = {
        defaults = {
          inherit unit min max;
          links =
            links
            ++ lib.optionals (lib.any (target: lib.hasInfix "{{host}}" target.legendFormat) targets) [
              (mkHostLogsLink "\${__field.labels.host:percentencode}")
            ]
            ++ [ (mkExploreLink datasource targets) ];
          color.mode = "palette-classic";
          custom = {
            axisCenteredZero = false;
            axisColorMode = "text";
            axisLabel = "";
            axisPlacement = "auto";
            drawStyle = "line";
            fillOpacity = 18;
            gradientMode = "none";
            lineInterpolation = "smooth";
            lineWidth = 2;
            pointSize = 4;
            scaleDistribution.type = "linear";
            showPoints = "never";
            spanNulls = false;
            stacking = {
              group = "A";
              mode = "none";
            };
            thresholdsStyle.mode = "off";
          };
          thresholds = percentThresholds;
        };
        inherit overrides;
      };
      options = {
        legend = {
          calcs = [ "lastNotNull" ];
          displayMode = "table";
          placement = "bottom";
          showLegend = true;
        };
        tooltip = {
          hideZeros = false;
          mode = "multi";
          sort = "desc";
        };
      };
    };
  mkBarGauge =
    {
      id,
      title,
      expression,
      legend,
      x,
      y,
      w,
      unit ? "short",
      decimals ? null,
      min ? null,
      max ? null,
      thresholds ? percentThresholds,
      mappings ? [ ],
      displayMode ? "gradient",
      links ? [ ],
      description ? "",
    }:
    {
      inherit
        id
        title
        description
        datasource
        ;
      type = "bargauge";
      gridPos = {
        h = 8;
        inherit w x y;
      };
      fieldConfig = {
        defaults = {
          inherit
            unit
            decimals
            min
            max
            thresholds
            mappings
            ;
          links = links ++ [
            (mkHostLogsLink "\${__field.labels.host:percentencode}")
            (mkExploreLink datasource [
              {
                expr = expression;
                refId = "A";
              }
            ])
          ];
        };
        overrides = [ ];
      };
      options = {
        inherit displayMode;
        maxVizHeight = 300;
        minVizHeight = 16;
        minVizWidth = 8;
        namePlacement = "auto";
        orientation = "horizontal";
        reduceOptions = {
          calcs = [ "lastNotNull" ];
          fields = "";
          values = false;
        };
        showUnfilled = true;
        sizing = "auto";
        valueMode = "color";
      };
      targets = [
        (mkTarget {
          inherit expression legend;
          refId = "A";
          instant = true;
        })
      ];
    };
  mkTable =
    {
      id,
      title,
      description,
      expression,
      x ? 0,
      y ? 0,
      w ? 24,
      fields,
      renamedFields,
      h ? 7,
      overrides ? [ ],
      sortBy ? [ ],
      links ? [ ],
      transformations ? [ ],
      minColumnWidth ? null,
    }:
    {
      inherit
        id
        title
        description
        datasource
        ;
      type = "table";
      gridPos = {
        inherit
          h
          w
          x
          y
          ;
      };
      fieldConfig = {
        defaults = {
          links = links ++ [
            (mkExploreLink datasource [
              {
                expr = expression;
                refId = "A";
              }
            ])
          ];
        }
        // lib.optionalAttrs (minColumnWidth != null) { custom.minWidth = minColumnWidth; };
        overrides =
          overrides
          ++ lib.optionals ((renamedFields.host or "") == "Host") [
            (mkFieldLinks "Host" [ (mkHostLogsLink "\${__data.fields[\"Host\"]:percentencode}") ])
          ];
      };
      options = {
        inherit sortBy;
        cellHeight = "sm";
        showHeader = true;
        footer.show = false;
      };
      targets = [
        (mkTarget {
          inherit expression;
          legend = "__auto";
          refId = "A";
          instant = true;
          format = "table";
        })
      ];
      transformations = [
        {
          id = "labelsToFields";
          options.mode = "columns";
        }
        {
          id = "filterFieldsByName";
          options.include.names = lib.attrNames fields;
        }
        {
          id = "organize";
          options = {
            indexByName = fields;
            renameByName = renamedFields;
          };
        }
      ]
      ++ transformations;
    };
  mkAlertsTable =
    {
      id,
      y,
      h,
    }:
    mkTable {
      inherit id y h;
      title = "Active alerts";
      description = "Firing alerts, critical first. Click an alert for its details and silences.";
      expression = activeAlertsExpression;
      x = 0;
      w = 24;
      fields = {
        severity = 0;
        alertname = 1;
        where = 2;
        Value = 3;
      };
      renamedFields = {
        severity = "Severity";
        alertname = "Alert";
        where = "Where";
        Value = "Firing for";
      };
      sortBy = [
        {
          displayName = "Severity";
          desc = false;
        }
      ];
      overrides = [
        {
          matcher = {
            id = "byName";
            options = "Severity";
          };
          properties = [
            {
              id = "mappings";
              value = severityMappings;
            }
            {
              id = "custom.cellOptions";
              value = {
                mode = "basic";
                type = "color-background";
              };
            }
            {
              id = "custom.width";
              value = 110;
            }
          ];
        }
        {
          matcher = {
            id = "byName";
            options = "Alert";
          };
          properties = [
            {
              id = "links";
              value = [
                (mkExternalLink {
                  title = "Show the alert in Alertmanager";
                  url = "${alertmanagerUrl}#/alerts?filter=${lib.escapeURL "{alertname=\""}\${__value.raw}${lib.escapeURL "\"}"}";
                })
              ];
            }
          ];
        }
        {
          matcher = {
            id = "byName";
            options = "Firing for";
          };
          properties = [
            {
              id = "unit";
              value = "dtdurations";
            }
            {
              id = "decimals";
              value = 0;
            }
            {
              id = "custom.width";
              value = 200;
            }
          ];
        }
      ];
    };

  meanWindow = "5m";
  nodeHosts =
    let
      monitored = lib.filter (
        host: (host.monitoring.enabled or true) && lib.elem "node" (host.monitoring.exporters or [ ])
      ) provisionedHosts;
      alwaysOn = host: host.monitoring.always_on or true;
    in
    lib.filter alwaysOn monitored ++ lib.filter (host: !alwaysOn host) monitored;
  hslToHex =
    {
      hue,
      saturation,
      lightness,
    }:
    let
      amplitude = saturation * lib.min lightness (1 - lightness);
      channel =
        offset:
        let
          position = offset + hue / 30.0;
          wrapped = position - 12 * builtins.floor (position / 12);
          level = lightness - amplitude * lib.max (-1) (lib.min 1 (lib.min (wrapped - 3) (9 - wrapped)));
        in
        lib.fixedWidthString 2 "0" (lib.toLower (lib.toHexString (builtins.floor (level * 255 + 0.5))));
    in
    "#${
      lib.concatMapStrings channel [
        0
        8
        4
      ]
    }";
  hostColorOverrides =
    let
      firstHueAfterRed = 25;
      huesWithoutRed = 310;
      goldenRatioConjugate = 0.618033988749895;
      fraction = value: value - builtins.floor value;
    in
    lib.imap0 (index: host: {
      matcher = {
        id = "byRegexp";
        options = "/^${lib.escapeRegex host.id}( |$)/";
      };
      properties = [
        {
          id = "color";
          value = {
            mode = "fixed";
            fixedColor = hslToHex {
              hue = firstHueAfterRed + huesWithoutRed * fraction (index * goldenRatioConjugate);
              saturation = 0.7;
              lightness = 0.6 + 0.1 * lib.mod index 3;
            };
          };
        }
      ];
    }) nodeHosts;
  hostStateExpression = ''
    sort_by_label(
      label_replace(max by (host) (${withHost ''up{job="fleet-node",always_on="true"}''}) - 1, "group", "1", "host", ".*")
      or label_replace(1 - max by (host) (${withHost ''up{job="fleet-node",always_on="false"}''}), "group", "2", "host", ".*"),
      "group", "host"
    )
  '';
  hostStateMappings = [
    {
      type = "value";
      options = {
        "-1" = {
          color = "#d0283c";
          index = 0;
          text = "down";
        };
        "0" = {
          color = "#2b2f36";
          index = 1;
          text = "online";
        };
        "1" = {
          color = "#17191d";
          index = 2;
          text = "offline";
        };
      };
    }
  ];
  missingTagsExpression = ''
    (fleet_expected_tag_info unless on(host, tag) fleet_tailnet_node_tag_info)
    and on() (count(fleet_tailnet_node_tag_info) > 0)
  '';
  unexpectedTagsExpression = "fleet_tailnet_node_tag_info unless on(host, tag) fleet_expected_tag_info";
  mkFinding =
    {
      name,
      labels,
      expression,
    }:
    ''
      label_join(
        label_replace(label_replace((${expression}) * 0, "alertname", "${name}", "", ""), "severity", "warning", "", ""),
        "where", " ", ${lib.concatMapStringsSep ", " (label: ''"${label}"'') labels}
      )
    '';
  warningsExpression = ''
    label_join(
      (${activeAlertsExpression})
      or ${
        mkFinding {
          name = "unit failed";
          labels = [
            "host"
            "name"
          ];
          expression = failedUnitsExpression;
        }
      }
      or ${
        mkFinding {
          name = "tailnet tag missing";
          labels = [
            "host"
            "tag"
          ];
          expression = missingTagsExpression;
        }
      }
      or ${
        mkFinding {
          name = "tailnet tag not in inventory";
          labels = [
            "host"
            "tag"
          ];
          expression = unexpectedTagsExpression;
        }
      },
      "what", " ", "alertname", "where"
    )
  '';
  hostStates =
    lib.recursiveUpdate
      (mkStat {
        id = 74;
        title = "";
        expression = hostStateExpression;
        legend = "{{host}}";
        thresholds = neutralThresholds;
        mappings = hostStateMappings;
        colorMode = "background_solid";
        textMode = "value_and_name";
      })
      {
        transparent = true;
        options = {
          graphMode = "none";
          justifyMode = "center";
          wideLayout = false;
          text = {
            titleSize = 13;
            valueSize = 14;
          };
        };
      };
  warnings =
    let
      table = mkTable {
        id = 75;
        title = "";
        description = "";
        expression = warningsExpression;
        fields = {
          severity = 0;
          what = 1;
          Value = 2;
        };
        renamedFields = { };
        sortBy = [
          {
            displayName = "severity";
            desc = false;
          }
          {
            displayName = "what";
            desc = false;
          }
        ];
        links = [
          (mkExternalLink {
            title = "Show the alerts in Alertmanager";
            url = "${alertmanagerUrl}#/alerts";
          })
          (mkDashboardLink {
            uid = serviceFailuresUid;
            title = "Show failed units and failure messages";
            timeRange = "from=now-30d&to=now";
          })
        ];
        overrides = [
          {
            matcher = {
              id = "byName";
              options = "severity";
            };
            properties = [
              {
                id = "mappings";
                value = map (
                  mapping:
                  mapping
                  // {
                    options = lib.mapAttrs (_: option: option // { text = lib.toLower option.text; }) mapping.options;
                  }
                ) severityMappings;
              }
              {
                id = "custom.cellOptions";
                value.type = "color-text";
              }
              {
                id = "custom.width";
                value = 75;
              }
            ];
          }
          {
            matcher = {
              id = "byName";
              options = "Value";
            };
            properties = [
              {
                id = "unit";
                value = "dtdurations";
              }
              {
                id = "decimals";
                value = 0;
              }
              {
                id = "mappings";
                value = [
                  {
                    type = "value";
                    options."0" = {
                      index = 0;
                      text = " ";
                    };
                  }
                ];
              }
              {
                id = "color";
                value = {
                  mode = "fixed";
                  fixedColor = "#8e9099";
                };
              }
              {
                id = "custom.cellOptions";
                value.type = "color-text";
              }
              {
                id = "custom.align";
                value = "right";
              }
              {
                id = "custom.wrapText";
                value = false;
              }
              {
                id = "custom.width";
                value = 105;
              }
            ];
          }
        ];
      };
    in
    lib.recursiveUpdate table {
      options.showHeader = false;
      fieldConfig = {
        defaults = {
          links = [ ];
          noValue = "no warnings";
          custom = {
            align = "left";
            wrapText = true;
          };
        };
        overrides = table.fieldConfig.overrides ++ [
          (mkFieldLinks "severity" table.fieldConfig.defaults.links)
        ];
      };
    };
  mkHostGraph =
    {
      id,
      title,
      expression,
      unit,
      max ? null,
      softMax ? null,
      decimals ? null,
      description ? "",
    }:
    lib.recursiveUpdate
      (mkTimeSeries {
        inherit
          id
          title
          unit
          max
          description
          ;
        min = 0;
        overrides = hostColorOverrides;
        targets = [
          (mkTarget {
            inherit expression;
            legend = "{{host}}";
            refId = "A";
          })
        ];
      })
      {
        fieldConfig.defaults = {
          inherit decimals;
          custom = lib.optionalAttrs (softMax != null) { axisSoftMax = softMax; };
        };
        options = {
          legend = {
            calcs = [ "last" ];
            sortBy = "Last";
            sortDesc = true;
          };
          tooltip.hideZeros = true;
        };
      };
  resourceGraphs = [
    (mkHostGraph {
      id = 76;
      title = "CPU";
      unit = "percent";
      max = 100;
      decimals = 0;
      expression = withHost ''(1 - sum by(instance) (rate(node_cpu_seconds_total{job="fleet-node",mode="idle"}[${meanWindow}])) / sum by(instance) (rate(node_cpu_seconds_total{job="fleet-node"}[${meanWindow}]))) * 100'';
    })
    (mkHostGraph {
      id = 77;
      title = "Memory";
      unit = "percent";
      max = 100;
      decimals = 0;
      expression = withHost ''(1 - avg_over_time(node_memory_MemAvailable_bytes{job="fleet-node"}[${meanWindow}]) / node_memory_MemTotal_bytes{job="fleet-node"}) * 100'';
    })
    (mkHostGraph {
      id = 78;
      title = "Root Filesystem";
      unit = "percent";
      max = 100;
      decimals = 0;
      expression = withHost ''(1 - avg_over_time(node_filesystem_avail_bytes{job="fleet-node",mountpoint="/"}[${meanWindow}]) / node_filesystem_size_bytes{job="fleet-node",mountpoint="/"}) * 100'';
    })
    (mkHostGraph {
      id = 79;
      title = "Network";
      description = "Receive plus transmit.";
      unit = "Bps";
      softMax = 10000000;
      expression = withHost ''sum by(instance) (rate(node_network_receive_bytes_total{job="fleet-node",device!~"lo|veth.*|docker.*|virbr.*"}[${meanWindow}])) + sum by(instance) (rate(node_network_transmit_bytes_total{job="fleet-node",device!~"lo|veth.*|docker.*|virbr.*"}[${meanWindow}]))'';
    })
    (mkHostGraph {
      id = 80;
      title = "Disk I/O";
      description = "Read plus write. Device-mapper, loop, and zram devices are excluded to avoid double counting.";
      unit = "Bps";
      softMax = 10000000;
      expression = withHost ''sum by(instance) (rate(node_disk_read_bytes_total{job="fleet-node",device!~"dm-.*|loop.*|zram.*"}[${meanWindow}])) + sum by(instance) (rate(node_disk_written_bytes_total{job="fleet-node",device!~"dm-.*|loop.*|zram.*"}[${meanWindow}]))'';
    })
  ];
  workGraphs = [
    (mkHostGraph {
      id = 81;
      title = "CPU Pressure";
      description = "Share of the time in which at least one task was ready to run but waited for a CPU.";
      unit = "percent";
      softMax = 10;
      expression = withHost ''rate(node_pressure_cpu_waiting_seconds_total{job="fleet-node"}[${meanWindow}]) * 100'';
    })
    (mkHostGraph {
      id = 94;
      title = "I/O Pressure";
      description = "Share of the time in which at least one task waited for I/O, most often a disk.";
      unit = "percent";
      softMax = 10;
      expression = withHost ''rate(node_pressure_io_waiting_seconds_total{job="fleet-node"}[${meanWindow}]) * 100'';
    })
    (mkHostGraph {
      id = 82;
      title = "Slurm CPUs";
      description = "CPUs that Slurm gives to jobs on each node.";
      unit = "short";
      softMax = 8;
      decimals = 0;
      expression = ''label_replace(max by (node) (avg_over_time(slurm_node_cpus_alloc[${meanWindow}])), "host", "$1", "node", "(.+)")'';
    })
    (mkHostGraph {
      id = 83;
      title = "Farm Builds";
      unit = "short";
      softMax = 4;
      decimals = 0;
      expression = "sum by (host) (${withHost ''avg_over_time(nix_grpc_inflight{job="nix-farm-daemon",kind="build_slot"}[${meanWindow}])''})";
    })
    (mkHostGraph {
      id = 84;
      title = "Farm Build Memory";
      unit = "bytes";
      softMax = 4294967296;
      expression = "sum by (host) (${withHost ''avg_over_time(nix_grpc_build_memory_held_bytes{job="nix-farm-daemon"}[${meanWindow}])''})";
    })
    (mkHostGraph {
      id = 85;
      title = "Buildbarn Actions";
      description = "Actions that run at the same time on each worker host.";
      unit = "short";
      softMax = 4;
      expression = "sum by (host) (${withHost ''rate(buildbarn_builder_build_executor_duration_seconds_sum{job="buildbarn-worker",stage="Running"}[${meanWindow}])''})";
    })
  ];

  batteryHistory = "30d";
  batteryWindow = "10m";
  batteryInfo =
    selector: ''node_power_supply_info{job="fleet-node",type="Battery",scope!="Device"${selector}}'';
  discharging = batteryInfo '',status="Discharging"'';
  knownBatteries = "max by (instance, power_supply) (last_over_time(${batteryInfo ""}[${batteryHistory}]))";
  batteryValue = metric: ''node_power_supply_${metric}{job="fleet-node"}'';
  batteryLast = metric: "last_over_time(${batteryValue metric}[${batteryHistory}])";
  batteryFall = metric: "(-deriv(${batteryValue metric}[${batteryWindow}]) * 3600)";
  batteryPower = ''
    (${batteryFall "charge_ampere"} * avg_over_time(${batteryValue "voltage_volt"}[${batteryWindow}]))
    or ${batteryFall "energy_watthour"}
  '';
  batteryDrain = ''
    (${batteryFall "charge_ampere"} * 100 / ${batteryValue "charge_full"})
    or (${batteryFall "energy_watthour"} * 100 / ${batteryValue "energy_full"})
  '';
  onBattery = expression: "(${expression}) and on(instance, power_supply) ${discharging}";
  batteryState = ''
    max by (instance, power_supply) (
      (${discharging} * 0)
      or (${batteryInfo '',status="Not charging"''} * 0 + 1)
      or (${batteryInfo '',status="Charging"''} * 0 + 2)
      or (${batteryInfo '',status="Full"''} * 0 + 3)
      or (${batteryInfo ""} * 0 + 4)
    )
    or on(instance, power_supply) (${knownBatteries} * 0 - 1)
  '';
  batteryStateMappings = [
    {
      type = "value";
      options = {
        "-1" = {
          color = "gray";
          index = 0;
          text = "OFFLINE";
        };
        "0" = {
          color = "orange";
          index = 1;
          text = "DISCHARGING";
        };
        "1" = {
          color = "blue";
          index = 2;
          text = "NOT CHARGING";
        };
        "2" = {
          color = "green";
          index = 3;
          text = "CHARGING";
        };
        "3" = {
          color = "green";
          index = 4;
          text = "FULL";
        };
        "4" = {
          color = "gray";
          index = 5;
          text = "UNKNOWN";
        };
      };
    }
  ];
  batteryLevelThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "red";
        value = null;
      }
      {
        color = "orange";
        value = 15;
      }
      {
        color = "green";
        value = 30;
      }
    ];
  };
  batteryHealthThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "red";
        value = null;
      }
      {
        color = "orange";
        value = 70;
      }
      {
        color = "green";
        value = 80;
      }
    ];
  };
  batteryTemperatureThresholds = {
    mode = "absolute";
    steps = [
      {
        color = "green";
        value = null;
      }
      {
        color = "orange";
        value = 40;
      }
      {
        color = "red";
        value = 45;
      }
    ];
  };
  sleepReportsLink = mkPanelLink {
    uid = sleepUid;
    panel = sleepReportsPanel;
    title = "Show the sleep reports";
  };
  mkBatteryTable =
    {
      id,
      title,
      description,
      readings,
    }:
    let
      expression = ''
        label_join(
          ${withHost ''
            (
              ${lib.concatMapStringsSep "\nor " (
                reading: ''label_replace(${reading.expression}, "reading", "${reading.name}", "", "")''
              ) readings}
            )
            and on(instance, power_supply) ${knownBatteries}
          ''},
          "battery", " / ", "host", "power_supply"
        )
      '';
    in
    {
      inherit
        id
        title
        description
        datasource
        ;
      type = "table";
      gridPos = {
        h = 8;
        w = 24;
        x = 0;
        y = 0;
      };
      fieldConfig = {
        defaults = {
          links = [
            sleepReportsLink
            (mkExploreLink datasource [
              {
                expr = expression;
                refId = "A";
              }
            ])
          ];
          noValue = "N/A";
          mappings = notAvailableMapping;
          custom = {
            align = "center";
            minWidth = 50;
          };
        };
        overrides = [
          {
            matcher = {
              id = "byName";
              options = "Battery";
            };
            properties = [
              {
                id = "custom.align";
                value = "left";
              }
              {
                id = "custom.minWidth";
                value = 200;
              }
            ];
          }
        ]
        ++ map (reading: {
          matcher = {
            id = "byName";
            options = reading.name;
          };
          properties = [
            {
              id = "description";
              value = reading.description;
            }
            {
              id = "unit";
              value = reading.unit;
            }
            {
              id = "decimals";
              value = reading.decimals or 0;
            }
          ]
          ++ lib.optionals (reading ? mappings) [
            {
              id = "mappings";
              value = reading.mappings ++ notAvailableMapping;
            }
          ]
          ++ lib.optionals (reading ? thresholds) [
            {
              id = "thresholds";
              value = reading.thresholds;
            }
          ]
          ++ lib.optionals (reading ? mappings || reading ? thresholds) [
            {
              id = "custom.cellOptions";
              value.type = "color-text";
            }
          ];
        }) readings;
      };
      options = {
        cellHeight = "sm";
        showHeader = true;
        footer.show = false;
      };
      targets = [
        (mkTarget {
          inherit expression;
          legend = "__auto";
          refId = "A";
          instant = true;
          format = "table";
        })
      ];
      transformations = [
        {
          id = "labelsToFields";
          options.mode = "columns";
        }
        {
          id = "groupingToMatrix";
          options = {
            columnField = "reading";
            rowField = "battery";
            valueField = "Value";
            emptyValue = "null";
          };
        }
        {
          id = "organize";
          options = {
            indexByName = {
              "battery\\reading" = 0;
            }
            // lib.listToAttrs (lib.imap1 (index: reading: lib.nameValuePair reading.name index) readings);
            renameByName."battery\\reading" = "Battery";
          };
        }
      ];
    };
  batteries = mkBatteryTable {
    id = 86;
    title = "Batteries";
    description = "Each battery of the fleet. A device that sleeps or is off the tailnet shows OFFLINE with its last values. Power, drain and time left come from the fall of the charge that the fuel gauge counts over ${batteryWindow}, not from the current at the scrape, which the scrape itself raises.";
    readings = [
      {
        name = "Level";
        description = "Charge as a share of the full charge.";
        expression = batteryLast "capacity";
        unit = "percent";
        thresholds = batteryLevelThresholds;
      }
      {
        name = "State";
        description = "State that the battery reports. NOT CHARGING means external power that holds the charge at its limit.";
        expression = batteryState;
        unit = "none";
        mappings = batteryStateMappings;
      }
      {
        name = "Power";
        description = "Power out of the battery while it discharges, or into it while it charges. Mean of the last ${batteryWindow}.";
        expression = "abs(${batteryPower})";
        unit = "watt";
        decimals = 2;
      }
      {
        name = "Drain";
        description = "Share of the full charge that the battery loses in one hour at the power of the last ${batteryWindow}.";
        expression = onBattery batteryDrain;
        unit = sleepDrainUnit;
        decimals = 1;
      }
      {
        name = "Time left";
        description = "Time until the battery is empty at the power of the last ${batteryWindow}.";
        expression = onBattery ''
          (
            (${batteryValue "charge_ampere"} * 3600 / ${batteryFall "charge_ampere"})
            or (${batteryValue "energy_watthour"} * 3600 / ${batteryFall "energy_watthour"})
          ) > 0
        '';
        unit = "dtdurations";
      }
      {
        name = "Health";
        description = "Full charge as a share of the design charge.";
        expression = ''
          (100 * ${batteryLast "charge_full"} / ${batteryLast "charge_full_design"})
          or (100 * ${batteryLast "energy_full"} / ${batteryLast "energy_full_design"})
        '';
        unit = "percent";
        thresholds = batteryHealthThresholds;
      }
      {
        name = "Cycles";
        description = "Charge cycles that the battery counts.";
        expression = batteryLast "cyclecount";
        unit = "none";
      }
      {
        name = "Temp";
        description = "Battery temperature, from batteries that report it.";
        expression = batteryValue "temp_celsius";
        unit = "celsius";
        thresholds = batteryTemperatureThresholds;
      }
      {
        name = "Updated";
        description = "Time since the last reading. A device does not report while it sleeps or is off the tailnet.";
        expression = "time() - tlast_over_time(${batteryValue "capacity"}[${batteryHistory}])";
        unit = "dtdurations";
      }
    ];
  };
  discharges =
    let
      over = function: expression: "${function}((${onBattery expression})[$__range:1m])";
    in
    mkBatteryTable {
      id = 87;
      title = "Discharge in the Time Range";
      description = "Awake time on battery in the selected time range, the share of the battery that it used, and its power. Select the range from the unplug to now to see one discharge. Sleep is not in these values: the Sleep dashboard shows it.";
      readings = [
        {
          name = "On battery";
          description = "Awake time on battery.";
          expression = "${over "count_over_time" batteryPower} * 60";
          unit = "dtdurations";
        }
        {
          name = "Used";
          description = "Share of the full charge used while awake on battery.";
          expression = "${over "sum_over_time" batteryDrain} / 60";
          unit = "percent";
          decimals = 1;
        }
        {
          name = "Energy";
          description = "Energy used while awake on battery.";
          expression = "${over "sum_over_time" batteryPower} / 60";
          unit = "watth";
          decimals = 2;
        }
        {
          name = "Average";
          description = "Mean power while awake on battery.";
          expression = over "avg_over_time" batteryPower;
          unit = "watt";
          decimals = 2;
        }
        {
          name = "Peak";
          description = "Highest ${batteryWindow} mean power while awake on battery.";
          expression = over "max_over_time" batteryPower;
          unit = "watt";
          decimals = 2;
        }
      ];
    };
  batteryGraphs = [
    (mkHostGraph {
      id = 88;
      title = "Battery Level";
      unit = "percent";
      max = 100;
      decimals = 0;
      expression = withHost "max by (instance, power_supply) (${batteryValue "capacity"} and on(instance, power_supply) ${batteryInfo ""})";
    })
    (mkHostGraph {
      id = 89;
      title = "Battery Power";
      description = "Power out of the battery while the device runs on it, mean of ${batteryWindow}. Gaps are sleep, external power, or time off the tailnet.";
      unit = "watt";
      softMax = 5;
      decimals = 2;
      expression = withHost (onBattery batteryPower);
    })
    (mkHostGraph {
      id = 90;
      title = "Battery Drain";
      description = "Share of the full charge lost in one hour while the device runs on battery, mean of ${batteryWindow}.";
      unit = sleepDrainUnit;
      softMax = 10;
      expression = withHost (onBattery batteryDrain);
    })
  ];
  batteryLoadGraphs = [
    (mkHostGraph {
      id = 91;
      title = "CPU on Battery";
      unit = "percent";
      max = 100;
      decimals = 0;
      expression = withHost ''((1 - sum by(instance) (rate(node_cpu_seconds_total{job="fleet-node",mode="idle"}[${meanWindow}])) / sum by(instance) (rate(node_cpu_seconds_total{job="fleet-node"}[${meanWindow}]))) * 100) and on(instance) ${discharging}'';
    })
    (mkHostGraph {
      id = 92;
      title = "Interrupts on Battery";
      description = "Interrupts per second. Each one wakes a CPU, so a rise at rest costs battery.";
      unit = "short";
      softMax = 5000;
      decimals = 0;
      expression = withHost ''rate(node_intr_total{job="fleet-node"}[${meanWindow}]) and on(instance) ${discharging}'';
    })
    (mkBarGauge {
      id = 93;
      title = "Busiest Interrupt Sources";
      description = "Mean interrupts per second of each source on devices with a battery, in the selected time range. A source far above the others at rest is an interrupt storm.";
      expression = "sort_desc(${withHost ''topk(12, sum by (instance, type, info, devices) (rate(node_interrupts_total{job="fleet-node"}[$__range])) and on(instance) ${knownBatteries})''})";
      legend = "{{host}}  {{info}} {{devices}}";
      x = 0;
      y = 0;
      w = 8;
      unit = "short";
      decimals = 0;
      min = 0;
      thresholds = neutralThresholds;
      displayMode = "basic";
    })
  ];

  mkElementReference = panel: {
    kind = "ElementReference";
    name = "panel-${toString panel.id}";
  };
  mkElement = panel: {
    kind = "Panel";
    spec = {
      inherit (panel) id title description;
      links = [ ];
      transparent = panel.transparent or false;
      data = {
        kind = "QueryGroup";
        spec = {
          queries = map (target: {
            kind = "PanelQuery";
            spec = {
              inherit (target) refId;
              hidden = false;
              query = {
                kind = "DataQuery";
                group = datasource.type;
                version = "v0";
                datasource.name = datasource.uid;
                spec = removeAttrs target [
                  "datasource"
                  "refId"
                ];
              };
            };
          }) panel.targets;
          transformations = map (transformation: {
            kind = "Transformation";
            group = transformation.id;
            spec.options = transformation.options;
          }) (panel.transformations or [ ]);
          queryOptions = { };
        };
      };
      vizConfig = {
        kind = "VizConfig";
        group = panel.type;
        version = "";
        spec = {
          inherit (panel) options fieldConfig;
        };
      };
    };
  };
  mkGridTab = title: panels: {
    inherit title panels;
    layout = {
      kind = "GridLayout";
      spec.items = map (panel: {
        kind = "GridLayoutItem";
        spec = {
          inherit (panel.gridPos) x y;
          width = panel.gridPos.w;
          height = panel.gridPos.h;
          element = mkElementReference panel;
        };
      }) panels;
    };
  };
  mkLine =
    {
      panels,
      height,
      minWidth,
      fit ? false,
    }:
    {
      kind = "RowsLayoutRow";
      spec = {
        title = "";
        hideHeader = true;
        collapse = false;
        layout = {
          kind = "AutoGridLayout";
          spec = {
            maxColumnCount = lib.length panels;
            columnWidthMode = "custom";
            columnWidth = minWidth;
            rowHeightMode = "custom";
            rowHeight = height;
            fillScreen = false;
            items = map (panel: {
              kind = "AutoGridLayoutItem";
              spec = {
                element = mkElementReference panel;
              }
              // lib.optionalAttrs fit { fitContent = true; };
            }) panels;
          }
          // lib.optionalAttrs fit {
            fitContent = true;
            minHeightMode = "none";
            matchRowHeights = false;
          };
        };
      };
    };
  mkLinesTab = title: lines: {
    inherit title;
    panels = lib.concatMap (line: line.panels) lines;
    layout = {
      kind = "RowsLayout";
      spec.rows = map mkLine lines;
    };
  };
  fleetTabs = [
    (mkLinesTab "Overview" [
      {
        panels = [ hostStates ];
        height = 56;
        minWidth = 300;
      }
      {
        panels = [ warnings ];
        height = 150;
        minWidth = 300;
        fit = true;
      }
      {
        panels = resourceGraphs;
        height = 314;
        minWidth = 200;
      }
      {
        panels = workGraphs;
        height = 314;
        minWidth = 200;
      }
    ])
    (mkGridTab "Health" [
      {
        id = 28;
        title = "Fleet Connectivity And Monitoring";
        description = "Tailnet reports Headscale node state; exporter columns report metric reachability. Disabled exporters are N/A, and optional failures do not degrade fleet health.";
        type = "table";
        inherit datasource;
        gridPos = {
          h = 8;
          w = 24;
          x = 0;
          y = 0;
        };
        fieldConfig = {
          defaults.links = [
            (mkExploreLink datasource [
              {
                expr = monitoringStatusExpression;
                refId = "A";
              }
            ])
          ];
          overrides = [
            (mkFieldLinks "Host" [ (mkHostLogsLink "\${__data.fields[\"Host\"]:percentencode}") ])
            {
              matcher = {
                id = "byName";
                options = "Policy";
              };
              properties = [
                {
                  id = "mappings";
                  value = monitoringModeMappings;
                }
                {
                  id = "custom.cellOptions";
                  value.type = "color-text";
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Tailnet";
              };
              properties = [
                {
                  id = "mappings";
                  value = tailnetMappings;
                }
                {
                  id = "custom.cellOptions";
                  value.type = "color-text";
                }
              ];
            }
          ]
          ++
            map
              (name: {
                matcher = {
                  id = "byName";
                  options = name;
                };
                properties = [
                  {
                    id = "mappings";
                    value = targetMappings;
                  }
                  {
                    id = "custom.cellOptions";
                    value.type = "color-text";
                  }
                ];
              })
              [
                "Node exporter"
                "SMART exporter"
              ]
          ++ [
            {
              matcher = {
                id = "byName";
                options = "Overall";
              };
              properties = [
                {
                  id = "mappings";
                  value = overallMappings;
                }
                {
                  id = "custom.cellOptions";
                  value.type = "color-text";
                }
                {
                  id = "custom.width";
                  value = 170;
                }
              ];
            }
          ];
        };
        options = {
          cellHeight = "sm";
          showHeader = true;
          footer.show = false;
        };
        targets = [
          (mkTarget {
            expression = monitoringStatusExpression;
            legend = "__auto";
            refId = "A";
            instant = true;
            format = "table";
          })
        ];
        transformations = [
          {
            id = "labelsToFields";
            options.mode = "columns";
          }
          {
            id = "groupingToMatrix";
            options = {
              columnField = "signal";
              rowField = "host";
              valueField = "Value";
              emptyValue = "null";
            };
          }
          {
            id = "calculateField";
            options = {
              alias = "Overall";
              mode = "reduceRow";
              reduce = {
                include = [
                  "Node exporter"
                  "SMART exporter"
                ];
                reducer = "min";
                nullValueMode = "ignore";
              };
              replaceFields = false;
              timeSeries = false;
            };
          }
          {
            id = "organize";
            options = {
              indexByName = {
                "host\\signal" = 0;
                Policy = 1;
                Tailnet = 2;
                "Node exporter" = 3;
                "SMART exporter" = 4;
                Overall = 5;
              };
              renameByName = {
                "host\\signal" = "Host";
              };
            };
          }
        ];
      }
      (mkBarGauge {
        id = 29;
        title = "Availability";
        description = "Share of the time range in which the node exporter answered. Always-on hosts only.";
        expression = withHost ''avg_over_time(up{job="fleet-node",always_on="true"}[$__range]) * 100'';
        legend = "{{host}}";
        x = 0;
        y = 8;
        w = 12;
        unit = "percent";
        decimals = 2;
        min = 0;
        max = 100;
        thresholds = availabilityThresholds;
        displayMode = "basic";
      })
      (mkBarGauge {
        id = 22;
        title = "Uptime";
        description = "Time since last boot.";
        expression = withHost ''time() - node_boot_time_seconds{job="fleet-node"}'';
        legend = "{{host}}";
        x = 12;
        y = 8;
        w = 12;
        unit = "s";
        min = 0;
        thresholds = uptimeThresholds;
        displayMode = "basic";
      })
      (mkTable {
        id = 33;
        minColumnWidth = 90;
        title = "Failed Units";
        description = "Current failed system and owner user units. Click a unit for its journal, including application errors and exit results. Failure state can remain after the original event leaves this dashboard's time range.";
        expression = failedUnitsExpression;
        x = 0;
        y = 16;
        w = 24;
        fields = {
          host = 0;
          manager = 1;
          name = 2;
        };
        renamedFields = {
          host = "Host";
          manager = "Manager";
          name = "Unit";
        };
        overrides = [
          (mkFieldLinks "Unit" [
            (mkDashboardLink {
              uid = serviceFailuresUid;
              title = "Show this unit's failure messages and journal";
              host = "\${__data.fields[\"Host\"]:percentencode}";
              manager = "\${__data.fields[\"Manager\"]:percentencode}";
              unit = "\${__data.fields[\"Unit\"]:percentencode}";
              timeRange = "from=now-30d&to=now";
            })
          ])
        ];
      })
      (mkTimeSeries {
        id = 13;
        title = "Network Throughput";
        x = 0;
        y = 23;
        w = 12;
        unit = "Bps";
        min = 0;
        overrides = hostColorOverrides;
        targets = [
          (mkTarget {
            expression = withHost ''sum by(instance) (rate(node_network_receive_bytes_total{job="fleet-node",device!~"lo|veth.*|docker.*|virbr.*"}[$__rate_interval]))'';
            legend = "{{host}} receive";
            refId = "A";
          })
          (mkTarget {
            expression = withHost ''sum by(instance) (rate(node_network_transmit_bytes_total{job="fleet-node",device!~"lo|veth.*|docker.*|virbr.*"}[$__rate_interval]))'';
            legend = "{{host}} transmit";
            refId = "B";
          })
        ];
      })
      (mkTimeSeries {
        id = 14;
        title = "Physical Disk Throughput";
        x = 12;
        y = 23;
        w = 12;
        unit = "Bps";
        min = 0;
        description = "Device-mapper, loop, and zram devices are excluded to avoid double counting.";
        overrides = hostColorOverrides;
        targets = [
          (mkTarget {
            expression = withHost ''sum by(instance) (rate(node_disk_read_bytes_total{job="fleet-node",device!~"dm-.*|loop.*|zram.*"}[$__rate_interval]))'';
            legend = "{{host}} read";
            refId = "A";
          })
          (mkTarget {
            expression = withHost ''sum by(instance) (rate(node_disk_written_bytes_total{job="fleet-node",device!~"dm-.*|loop.*|zram.*"}[$__rate_interval]))'';
            legend = "{{host}} write";
            refId = "B";
          })
        ];
      })
    ])
    (mkGridTab "Storage" [
      (mkBarGauge {
        id = 16;
        title = "Filesystem Usage";
        expression = withHost ''100 * (1 - node_filesystem_avail_bytes{job="fleet-node",mountpoint=~"/|/boot|/home"} / node_filesystem_size_bytes{job="fleet-node",mountpoint=~"/|/boot|/home"})'';
        legend = "{{host}}  {{mountpoint}}";
        x = 0;
        y = 0;
        w = 8;
        unit = "percent";
        min = 0;
        max = 100;
        description = "Usage for root, boot, and dedicated home filesystems.";
      })
      {
        id = 17;
        title = "Physical Disk Health";
        description = "Physical disk health, NVMe endurance consumed, and host writes over the last 24 hours. Errors are reported media/data-integrity errors, not a NAND bad-block count. Hosts without SMART access do not appear here.";
        type = "table";
        inherit datasource;
        gridPos = {
          h = 8;
          w = 16;
          x = 8;
          y = 0;
        };
        fieldConfig = {
          defaults = {
            links = [
              (mkExploreLink datasource [
                {
                  expr = diskHealthExpression;
                  refId = "A";
                }
              ])
            ];
            decimals = 0;
            noValue = "N/A";
            mappings = notAvailableMapping;
            custom = {
              align = "center";
              minWidth = 50;
              width = 65;
            };
          };
          overrides = [
            {
              matcher = {
                id = "byName";
                options = "Host / Disk";
              };
              properties = [
                {
                  id = "custom.width";
                  value = 230;
                }
                {
                  id = "custom.align";
                  value = "left";
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Health";
              };
              properties = [
                {
                  id = "description";
                  value = "SMART status and NVMe critical warnings. FAIL also indicates spare capacity at or below the device threshold. UNKNOWN means missing, failed, or more than five-minute-old exporter data.";
                }
                {
                  id = "custom.width";
                  value = 95;
                }
                {
                  id = "mappings";
                  value = [
                    {
                      type = "value";
                      options = {
                        "0" = {
                          color = "red";
                          text = "FAIL";
                        };
                        "1" = {
                          color = "green";
                          text = "OK";
                        };
                        "2" = {
                          color = "gray";
                          text = "UNKNOWN";
                        };
                      };
                    }
                    {
                      type = "special";
                      options = {
                        match = "null";
                        result = {
                          color = "gray";
                          text = "UNKNOWN";
                        };
                      };
                    }
                  ];
                }
                {
                  id = "custom.cellOptions";
                  value.type = "color-text";
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Temp";
              };
              properties = [
                {
                  id = "description";
                  value = "Current disk temperature.";
                }
                {
                  id = "unit";
                  value = "celsius";
                }
                {
                  id = "mappings";
                  value = notAvailableMapping;
                }
                {
                  id = "thresholds";
                  value = {
                    mode = "absolute";
                    steps = [
                      {
                        color = "green";
                        value = null;
                      }
                      {
                        color = "orange";
                        value = 55;
                      }
                      {
                        color = "red";
                        value = 70;
                      }
                    ];
                  };
                }
                {
                  id = "custom.cellOptions";
                  value.type = "color-text";
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Used";
              };
              properties = [
                {
                  id = "description";
                  value = "NVMe Percentage Used: manufacturer estimate of endurance consumed, not filesystem usage. Can exceed 100%; not a failure-date prediction.";
                }
                {
                  id = "unit";
                  value = "percent";
                }
                {
                  id = "mappings";
                  value = notAvailableMapping;
                }
                {
                  id = "thresholds";
                  value = {
                    mode = "absolute";
                    steps = [
                      {
                        color = "green";
                        value = null;
                      }
                      {
                        color = "orange";
                        value = 90;
                      }
                      {
                        color = "red";
                        value = 100;
                      }
                    ];
                  };
                }
                {
                  id = "custom.cellOptions";
                  value.type = "color-text";
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Spare";
              };
              properties = [
                {
                  id = "description";
                  value = "NVMe available spare capacity. Health reports FAIL at or below this disk's manufacturer threshold.";
                }
                {
                  id = "unit";
                  value = "percent";
                }
                {
                  id = "mappings";
                  value = notAvailableMapping;
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Writes/d";
              };
              properties = [
                {
                  id = "description";
                  value = "Host bytes written over the last 24 hours, in decimal units. N/A until a full day of history exists, after a counter reset or disk replacement, or when SMART data is unavailable.";
                }
                {
                  id = "custom.width";
                  value = 90;
                }
                {
                  id = "decimals";
                  value = 1;
                }
                {
                  id = "unit";
                  value = "decbytes";
                }
                {
                  id = "mappings";
                  value = notAvailableMapping ++ [
                    {
                      type = "value";
                      options = {
                        "-1" = {
                          color = "gray";
                          text = "N/A";
                        };
                      };
                    }
                  ];
                }
              ];
            }
            {
              matcher = {
                id = "byName";
                options = "Errors";
              };
              properties = [
                {
                  id = "description";
                  value = "Lifetime NVMe media and data-integrity errors. Zero means none reported. Nonzero counts are highlighted; this is not a count of internally retired NAND blocks.";
                }
                {
                  id = "thresholds";
                  value = warningThresholds;
                }
                {
                  id = "custom.cellOptions";
                  value.type = "color-text";
                }
              ];
            }
          ];
        };
        options = {
          cellHeight = "sm";
          showHeader = true;
          footer.show = false;
        };
        targets = [
          (mkTarget {
            expression = diskHealthExpression;
            legend = "__auto";
            refId = "A";
            instant = true;
            format = "table";
          })
        ];
        transformations = [
          {
            id = "labelsToFields";
            options.mode = "columns";
          }
          {
            id = "groupingToMatrix";
            options = {
              columnField = "reading";
              rowField = "disk";
              valueField = "Value";
              emptyValue = "null";
            };
          }
          {
            id = "organize";
            options = {
              indexByName = {
                "disk\\reading" = 0;
                Health = 1;
                Temp = 2;
                Used = 3;
                Spare = 4;
                Errors = 5;
                "Writes/d" = 6;
              };
              renameByName."disk\\reading" = "Host / Disk";
            };
          }
        ];
      }
    ])
    (mkLinesTab "Battery" [
      {
        panels = [ batteries ];
        height = 150;
        minWidth = 300;
        fit = true;
      }
      {
        panels = [ discharges ];
        height = 150;
        minWidth = 300;
        fit = true;
      }
      {
        panels = batteryGraphs;
        height = 314;
        minWidth = 200;
      }
      {
        panels = batteryLoadGraphs;
        height = 314;
        minWidth = 200;
      }
    ])
    (mkGridTab "Deploy" [
      (mkTable {
        id = 26;
        minColumnWidth = 90;
        title = "Configuration Freshness";
        description = "Deployed source compared with dotfiles main.";
        expression = configurationFreshnessExpression;
        x = 0;
        y = 0;
        w = 14;
        fields = {
          host = 0;
          deployed_revision = 1;
          main_revision = 2;
          Value = 3;
          version = 4;
        };
        renamedFields = {
          host = "Host";
          deployed_revision = "Deployed source";
          main_revision = "Desired main";
          Value = "Status";
          version = "NixOS version";
        };
        overrides = freshnessStatusOverrides;
      })
      (mkTable {
        id = 48;
        minColumnWidth = 90;
        title = "Home Freshness";
        description = "Home Manager source compared with dotfiles main.";
        expression = homeFreshnessExpression;
        x = 14;
        y = 0;
        w = 10;
        fields = {
          host = 0;
          user = 1;
          home_revision = 2;
          Value = 3;
        };
        renamedFields = {
          host = "Host";
          user = "User";
          home_revision = "Home source";
          Value = "Status";
        };
        overrides = freshnessStatusOverrides;
      })
      (mkTable {
        id = 35;
        minColumnWidth = 90;
        title = "Upgrade State";
        description = "Latest fleet-upgrade run per host. held: local generation or inventory hold. waiting: the rollout has not reached the host.";
        expression = ''label_replace(fleet_upgrade_state == 1, "target", "$1", "revision", "(.{0,12}).*")'';
        x = 0;
        y = 7;
        w = 12;
        fields = {
          host = 0;
          state = 1;
          reason = 2;
          target = 3;
        };
        renamedFields = {
          host = "Host";
          state = "State";
          reason = "Reason";
          target = "Target";
        };
      })
      (mkTable {
        id = 36;
        minColumnWidth = 90;
        title = "Reboot Required";
        description = "Boot components that change at the next reboot.";
        expression = "fleet_nixos_reboot_required == 1";
        x = 12;
        y = 7;
        w = 12;
        fields = {
          host = 0;
          component = 1;
        };
        renamedFields = {
          host = "Host";
          component = "Changed component";
        };
      })
      (mkTable {
        id = 37;
        minColumnWidth = 90;
        title = "Rollout Waves";
        description = "Revision approved for each wave and the state of the gate to the next deploy revision. A wave takes a revision after the previous wave ran it without failed units for the soak time.";
        expression = ''
          label_replace(
            label_replace(fleet_deploy_wave_info, "approved", "$1", "revision", "(.{0,12}).*"),
            "next", "$1", "candidate", "(.{0,12}).*"
          )
        '';
        x = 0;
        y = 14;
        w = 24;
        fields = {
          wave = 0;
          approved = 1;
          next = 2;
          state = 3;
        };
        renamedFields = {
          wave = "Wave";
          approved = "Approved";
          next = "Next";
          state = "Gate";
        };
      })
      (mkTable {
        id = 31;
        minColumnWidth = 90;
        title = "Missing Tags";
        description = "ACL policy tags the inventory expects that headscale does not have. Promote with 'headscale nodes tag'.";
        expression = missingTagsExpression;
        x = 0;
        y = 21;
        w = 12;
        fields = {
          host = 0;
          tag = 1;
        };
        renamedFields = {
          host = "Host";
          tag = "Missing tag";
        };
      })
      (mkTable {
        id = 32;
        minColumnWidth = 90;
        title = "Unexpected Tags";
        description = "Tags headscale carries that the inventory does not list. Nodes left on tag:bootstrap appear here.";
        expression = unexpectedTagsExpression;
        x = 12;
        y = 21;
        w = 12;
        fields = {
          host = 0;
          tag = 1;
        };
        renamedFields = {
          host = "Host";
          tag = "Unexpected tag";
        };
      })
    ])
    (mkGridTab "Slurm" [
      (mkStat {
        id = 39;
        title = "Controller";
        description = "Whether the slurmctld metrics endpoint answers. Click for the Slurm alerts.";
        expression = ''max(up{job=~"fleet-slurm-.+"}) or on() vector(0)'';
        x = 0;
        y = 0;
        thresholds = healthyThresholds;
        mappings = upMappings;
        links = slurmAlertLinks;
        colorMode = "value";
      })
      (mkStat {
        id = 40;
        title = "Nodes Down";
        description = "Nodes that slurmctld marks down. Run 'sinfo -R' for the reason. Click for the Slurm alerts.";
        expression = "max(slurm_nodes_down)";
        x = 4;
        y = 0;
        thresholds = warningThresholds;
        mappings = clearMappings;
        links = slurmAlertLinks;
        colorMode = "value";
      })
      (mkStat {
        id = 41;
        title = "Not Responding";
        description = "Nodes whose slurmd does not answer slurmctld. Click for the Slurm alerts.";
        expression = "max(slurm_nodes_noresp)";
        x = 8;
        y = 0;
        thresholds = warningThresholds;
        mappings = clearMappings;
        links = slurmAlertLinks;
        colorMode = "value";
      })
      (mkStat {
        id = 42;
        title = "Drained";
        description = "Nodes that accept no new jobs. Run 'sinfo -R' for the reason. Click for the Slurm alerts.";
        expression = "max(slurm_nodes_drain)";
        x = 12;
        y = 0;
        thresholds = alertWarningThresholds;
        mappings = clearMappings;
        links = slurmAlertLinks;
        colorMode = "value";
      })
      (mkStat {
        id = 43;
        title = "Jobs Running";
        expression = "max(slurm_jobs_running)";
        x = 16;
        y = 0;
        colorMode = "none";
        links = [
          (mkPanelLink {
            uid = fleetUid;
            panel = 46;
            title = "Show job history";
          })
        ];
      })
      (mkStat {
        id = 44;
        title = "Jobs Pending";
        expression = "max(slurm_jobs_pending)";
        x = 20;
        y = 0;
        colorMode = "none";
        links = [
          (mkPanelLink {
            uid = fleetUid;
            panel = 46;
            title = "Show job history";
          })
        ];
      })
      (mkTimeSeries {
        id = 45;
        title = "Slurm Nodes";
        description = "Node states over time. A node can be counted in more than one state, for example down and not responding.";
        x = 0;
        y = 4;
        w = 12;
        unit = "short";
        min = 0;
        overrides = [
          (mkSeriesColor "Idle" "blue")
          (mkSeriesColor "Busy" "green")
          (mkSeriesColor "Down" "red")
          (mkSeriesColor "Drained" "orange")
          (mkSeriesColor "Not responding" "dark-red")
        ];
        targets = [
          (mkTarget {
            expression = "max(slurm_nodes_idle)";
            legend = "Idle";
            refId = "A";
          })
          (mkTarget {
            expression = "max(slurm_nodes_alloc) + max(slurm_nodes_mixed)";
            legend = "Busy";
            refId = "B";
          })
          (mkTarget {
            expression = "max(slurm_nodes_down)";
            legend = "Down";
            refId = "C";
          })
          (mkTarget {
            expression = "max(slurm_nodes_drain)";
            legend = "Drained";
            refId = "D";
          })
          (mkTarget {
            expression = "max(slurm_nodes_noresp)";
            legend = "Not responding";
            refId = "E";
          })
        ];
      })
      (mkTimeSeries {
        id = 46;
        title = "Slurm Jobs";
        x = 12;
        y = 4;
        w = 12;
        unit = "short";
        min = 0;
        overrides = [
          (mkSeriesColor "Running" "green")
          (mkSeriesColor "Pending" "blue")
        ];
        targets = [
          (mkTarget {
            expression = "max(slurm_jobs_running)";
            legend = "Running";
            refId = "A";
          })
          (mkTarget {
            expression = "max(slurm_jobs_pending)";
            legend = "Pending";
            refId = "B";
          })
        ];
      })
    ])
    (mkGridTab "Buildbarn" [
      (mkStat {
        id = 50;
        title = "Scheduler";
        description = "Whether the bb_scheduler metrics endpoint answers. Without it, builds run locally. Click for the Buildbarn alerts.";
        expression = ''max(up{job="buildbarn-scheduler"}) or on() vector(0)'';
        x = 0;
        y = 0;
        thresholds = healthyThresholds;
        mappings = upMappings;
        links = buildbarnAlertLinks;
        colorMode = "value";
      })
      (mkStat {
        id = 51;
        title = "Workers Up";
        description = "Worker hosts whose metrics endpoint answers. Click for the Buildbarn alerts.";
        expression = ''sum(up{job="buildbarn-worker"}) or on() vector(0)'';
        x = 4;
        y = 0;
        colorMode = "none";
        links = buildbarnAlertLinks;
      })
      (mkStat {
        id = 52;
        title = "Actions Queued";
        description = "Actions that wait for a free worker slot. A queue that stays above zero means the workers need more slots.";
        expression = buildbarnQueued;
        x = 8;
        y = 0;
        colorMode = "none";
        links = [
          (mkPanelLink {
            uid = fleetUid;
            panel = 56;
            title = "Show queue history";
          })
        ];
      })
      (mkStat {
        id = 53;
        title = "Actions Running";
        expression = buildbarnExecuting;
        x = 12;
        y = 0;
        colorMode = "none";
        links = [
          (mkPanelLink {
            uid = fleetUid;
            panel = 56;
            title = "Show queue history";
          })
        ];
      })
      (mkStat {
        id = 54;
        title = "Action Cache Hits";
        description = "Action cache lookups of clients in the last hour that found a result. Affinity actions, such as incremental compiles, are never cached.";
        expression = "${buildbarnActionCacheGets "OK"} / ${buildbarnActionCacheGets "OK|NotFound"}";
        x = 16;
        y = 0;
        unit = "percentunit";
        colorMode = "none";
      })
      (mkStat {
        id = 55;
        title = "CAS Retention";
        description = "Age of the oldest data in the CAS of the storage host that keeps the least. Short retention means the CAS is too small.";
        expression = ''min(time() - buildbarn_blobstore_old_current_new_location_blob_map_last_removed_old_block_insertion_time_seconds{job="buildbarn-storage",storage_type="cs"})'';
        x = 20;
        y = 0;
        unit = "s";
        colorMode = "none";
      })
      (mkTimeSeries {
        id = 56;
        title = "Buildbarn Actions";
        x = 0;
        y = 4;
        w = 12;
        unit = "short";
        min = 0;
        overrides = [
          (mkSeriesColor "Queued" "orange")
          (mkSeriesColor "Running" "green")
        ];
        targets = [
          (mkTarget {
            expression = buildbarnQueued;
            legend = "Queued";
            refId = "A";
          })
          (mkTarget {
            expression = buildbarnExecuting;
            legend = "Running";
            refId = "B";
          })
        ];
      })
      (mkTimeSeries {
        id = 57;
        title = "Queue Wait";
        description = "Time from submission to the start on a worker.";
        x = 12;
        y = 4;
        w = 12;
        unit = "s";
        min = 0;
        targets = [
          (mkTarget {
            expression = "histogram_quantile(0.5, sum by (le) (rate(buildbarn_builder_in_memory_build_queue_tasks_queued_duration_seconds_bucket[5m])))";
            legend = "p50";
            refId = "A";
          })
          (mkTarget {
            expression = "histogram_quantile(0.95, sum by (le) (rate(buildbarn_builder_in_memory_build_queue_tasks_queued_duration_seconds_bucket[5m])))";
            legend = "p95";
            refId = "B";
          })
        ];
      })
      (mkTimeSeries {
        id = 58;
        title = "Action Time by Host";
        description = "95th percentile of the time that actions run on each worker host, without input and output transfer.";
        x = 0;
        y = 12;
        w = 12;
        unit = "s";
        min = 0;
        overrides = hostColorOverrides;
        targets = [
          (mkTarget {
            expression =
              buildbarnByHost "0.95" "buildbarn_builder_build_executor_duration_seconds"
                ''job="buildbarn-worker",stage="Running"'';
            legend = "{{host}}";
            refId = "A";
          })
        ];
      })
      (mkTimeSeries {
        id = 59;
        title = "Action Peak Memory by Host";
        description = "95th percentile of the peak resident memory of actions on each worker host. Compare it with the free memory of the host to size the worker slots.";
        x = 12;
        y = 12;
        w = 12;
        unit = "bytes";
        min = 0;
        overrides = hostColorOverrides;
        targets = [
          (mkTarget {
            expression =
              buildbarnByHost "0.95" "buildbarn_builder_build_executor_posix_maximum_resident_set_size"
                ''job="buildbarn-worker"'';
            legend = "{{host}}";
            refId = "A";
          })
        ];
      })
    ])
    (mkGridTab "Farm" [
      (mkStat {
        id = 61;
        title = "Scheduler";
        description = "Whether a scheduler leads the farm. Without it, no Nix build of the CI starts.";
        expression = ''max(nix_grpc_sched{job="nix-farm-daemon",kind="leader"}) or on() vector(0)'';
        x = 0;
        y = 0;
        thresholds = healthyThresholds;
        mappings = upMappings;
        links = nixFarmLinks;
        colorMode = "value";
      })
      (mkStat {
        id = 62;
        title = "Builders Up";
        description = "Builders that the scheduler gives builds to.";
        expression = ''max(nix_grpc_sched{job="nix-farm-daemon",kind="workers"}) or on() vector(0)'';
        x = 4;
        y = 0;
        colorMode = "none";
        links = nixFarmLinks;
      })
      (mkStat {
        id = 63;
        title = "Builds Queued";
        description = "Builds that wait for a free slot on a builder. A queue that stays above zero means the builders need more slots.";
        expression = nixFarmQueued;
        x = 8;
        y = 0;
        colorMode = "none";
        links = [
          (mkPanelLink {
            uid = fleetUid;
            panel = 67;
            title = "Show queue history";
          })
        ];
      })
      (mkStat {
        id = 64;
        title = "Builds Running";
        expression = nixFarmRunning;
        x = 12;
        y = 0;
        colorMode = "none";
        links = [
          (mkPanelLink {
            uid = fleetUid;
            panel = 67;
            title = "Show queue history";
          })
        ];
      })
      (mkStat {
        id = 65;
        title = "Build Slots";
        description = "Builds that all builders can run at the same time.";
        expression = nixFarmSlots;
        x = 16;
        y = 0;
        colorMode = "none";
        links = nixFarmLinks;
      })
      (mkStat {
        id = 66;
        title = "Cache Size";
        description = "Size of the store paths in the cache of the farm, before compression.";
        expression = ''max(niks3_cache_logical_bytes{job="nix-farm-cache-index"})'';
        x = 20;
        y = 0;
        unit = "bytes";
        colorMode = "none";
        links = nixFarmLinks;
      })
      (mkTimeSeries {
        id = 67;
        title = "Nix Farm Builds";
        x = 0;
        y = 4;
        w = 12;
        unit = "short";
        min = 0;
        links = nixFarmLinks;
        overrides = [
          (mkSeriesColor "Queued" "orange")
          (mkSeriesColor "Running" "green")
        ];
        targets = [
          (mkTarget {
            expression = nixFarmQueued;
            legend = "Queued";
            refId = "A";
          })
          (mkTarget {
            expression = nixFarmRunning;
            legend = "Running";
            refId = "B";
          })
          (mkTarget {
            expression = nixFarmSlots;
            legend = "Slots";
            refId = "C";
          })
        ];
      })
      (mkTimeSeries {
        id = 68;
        title = "Builder Time by Step";
        description = "Seconds in each second that all builders spend to get the inputs (substitute), to build, and to publish the outputs. When substitute or publish is above build, the cache holds the farm back.";
        x = 12;
        y = 4;
        w = 12;
        unit = "s";
        min = 0;
        links = nixFarmLinks;
        targets = [
          (mkTarget {
            expression = ''sum by (phase) (rate(nix_grpc_phase_seconds_sum{job="nix-farm-daemon",method="BuildDerivation"}[5m]))'';
            legend = "{{phase}}";
            refId = "A";
          })
        ];
      })
      (mkTimeSeries {
        id = 69;
        title = "Builds Running by Host";
        x = 0;
        y = 12;
        w = 12;
        unit = "short";
        min = 0;
        links = nixFarmLinks;
        overrides = hostColorOverrides;
        targets = [
          (mkTarget {
            expression = "sum by (host) (${withHost ''nix_grpc_inflight{job="nix-farm-daemon",kind="build_slot"}''})";
            legend = "{{host}}";
            refId = "A";
          })
        ];
      })
      (mkTimeSeries {
        id = 70;
        title = "Cache Request Time";
        description = "Mean time of one request to the storage of the cache. Writes of seconds mean that the storage hosts hold the farm back.";
        x = 12;
        y = 12;
        w = 12;
        unit = "s";
        min = 0;
        links = nixFarmLinks;
        targets = [
          (mkTarget {
            expression = nixFarmCacheRequestTime "PutObject";
            legend = "Write of a small object";
            refId = "A";
          })
          (mkTarget {
            expression = nixFarmCacheRequestTime "UploadPart";
            legend = "Write of a part of a large object";
            refId = "B";
          })
          (mkTarget {
            expression = nixFarmCacheRequestTime "GetObject";
            legend = "Read";
            refId = "C";
          })
        ];
      })
      (mkTimeSeries {
        id = 71;
        title = "Build Memory Peak";
        description = "Most memory that the unit of one build held, over the builds of the last hour. A build slot is sized for the largest builds; a median far below it means that many more small builds fit on a builder.";
        x = 0;
        y = 20;
        w = 12;
        unit = "bytes";
        min = 0;
        links = nixFarmLinks;
        targets = [
          (mkTarget {
            expression = nixFarmMemoryPeak "0.5";
            legend = "p50";
            refId = "A";
          })
          (mkTarget {
            expression = nixFarmMemoryPeak "0.95";
            legend = "p95";
            refId = "B";
          })
          (mkTarget {
            expression = nixFarmMemoryPeak "1";
            legend = "max";
            refId = "C";
          })
        ];
      })
      (mkTimeSeries {
        id = 72;
        title = "Build Memory Held by Host";
        description = "Memory that the rooms give the running builds of each builder together. A room is a Slurm job: the scheduler asks for it with the memory that builds of the name needed before.";
        x = 12;
        y = 20;
        w = 12;
        unit = "bytes";
        min = 0;
        links = nixFarmLinks;
        overrides = hostColorOverrides;
        targets = [
          (mkTarget {
            expression = "sum by (host) (${withHost ''nix_grpc_build_memory_held_bytes{job="nix-farm-daemon"}''})";
            legend = "{{host}}";
            refId = "A";
          })
        ];
      })
      (mkTimeSeries {
        id = 73;
        title = "Builds Without Memory";
        description = "Rooms that the scheduler waits for, and builds of the last hour that took more than they had and started again with twice as much. Many of the first: Slurm has too little free memory for the builds. Many of the second: the scheduler does not know the builds yet.";
        x = 0;
        y = 28;
        w = 24;
        unit = "short";
        min = 0;
        links = nixFarmLinks;
        targets = [
          (mkTarget {
            expression = ''max(nix_grpc_sched{job="nix-farm-daemon",kind="rooms_asked"})'';
            legend = "Rooms that wait for Slurm";
            refId = "A";
          })
          (mkTarget {
            expression = ''sum(increase(nix_grpc_events_total{job="nix-farm-daemon",kind="build_memory_again"}[1h]))'';
            legend = "Started again in 1 h";
            refId = "B";
          })
        ];
      })
    ])
  ];

  dashboard = pkgs.writeText "fleet-overview.json" (
    builtins.toJSON {
      apiVersion = "dashboard.grafana.app/v2";
      kind = "Dashboard";
      metadata.name = fleetUid;
      spec = {
        annotations = [ ];
        cursorSync = "Crosshair";
        description = "Host states, warnings, load, storage, disk health, batteries, and deployment state for the managed fleet.";
        editable = false;
        elements = lib.listToAttrs (
          map (panel: lib.nameValuePair (mkElementReference panel).name (mkElement panel)) (
            lib.concatMap (tab: tab.panels) fleetTabs
          )
        );
        layout = {
          kind = "TabsLayout";
          spec.tabs = map (tab: {
            kind = "TabsLayoutTab";
            spec = {
              inherit (tab) title layout;
            };
          }) fleetTabs;
        };
        links = fleetDashboardLinks;
        liveNow = false;
        preload = false;
        tags = [
          "fleet"
          "health"
          "storage"
        ];
        timeSettings = {
          timezone = "browser";
          from = "now-6h";
          to = "now";
          autoRefresh = "30s";
          autoRefreshIntervals = [
            "5s"
            "10s"
            "30s"
            "1m"
            "5m"
            "15m"
            "30m"
            "1h"
            "2h"
            "1d"
          ];
          hideTimepicker = false;
          fiscalYearStartMonth = 0;
        };
        title = "Fleet Overview";
        variables = [
          {
            kind = "DatasourceVariable";
            spec = {
              name = "datasource";
              pluginId = datasource.type;
              refresh = "onDashboardLoad";
              regex = "VictoriaMetrics";
              current = {
                text = "";
                value = "";
              };
              options = [ ];
              multi = false;
              includeAll = false;
              hide = "hideVariable";
              skipUrlSync = false;
              allowCustomValue = true;
            };
          }
        ];
      };
    }
  );
  alertsDashboard = pkgs.writeText "alerts-overview.json" (
    builtins.toJSON {
      annotations.list = [ ];
      description = "Read-only vmalert state persisted in VictoriaMetrics; use Alertmanager for silences and routing.";
      editable = false;
      fiscalYearStartMonth = 0;
      graphTooltip = 1;
      id = null;
      links = fleetDashboardLinks ++ [
        {
          asDropdown = false;
          icon = "external link";
          includeVars = false;
          keepTime = false;
          tags = [ ];
          targetBlank = true;
          title = "Alertmanager";
          tooltip = "Inspect active alerts, routing, and silences.";
          type = "link";
          url = alertmanagerUrl;
        }
        {
          asDropdown = false;
          icon = "external link";
          includeVars = false;
          keepTime = false;
          tags = [ ];
          targetBlank = true;
          title = "vmalert rules";
          tooltip = "Inspect rule groups, evaluations, and expressions.";
          type = "link";
          url = vmalertUrl;
        }
      ];
      liveNow = false;
      panels = [
        (mkStat {
          id = 1;
          title = "Critical firing";
          expression = ''sum(ALERTS{alertstate="firing",severity="critical"}) or vector(0)'';
          x = 0;
          y = 0;
          w = 6;
          min = 0;
          thresholds = warningThresholds;
          mappings = clearMappings;
          links = [
            (mkAlertmanagerLink {
              title = "Show the critical alerts in Alertmanager";
              matchers = ''severity="critical"'';
            })
          ];
          description = "Click for details in Alertmanager.";
        })
        (mkStat {
          id = 2;
          title = "Warnings firing";
          expression = ''sum(ALERTS{alertstate="firing",severity="warning"}) or vector(0)'';
          x = 6;
          y = 0;
          w = 6;
          min = 0;
          thresholds = alertWarningThresholds;
          mappings = clearMappings;
          links = [
            (mkAlertmanagerLink {
              title = "Show the warnings in Alertmanager";
              matchers = ''severity="warning"'';
            })
          ];
          description = "Click for details in Alertmanager.";
        })
        (mkStat {
          id = 3;
          title = "Pending";
          expression = ''sum(ALERTS{alertstate="pending",severity!="none"}) or vector(0)'';
          x = 12;
          y = 0;
          w = 6;
          min = 0;
          thresholds = neutralThresholds;
          mappings = clearMappings;
          links = [
            (mkExternalLink {
              title = "Show the pending alerts in vmalert";
              url = "${vmalertUrl}vmalert/alerts";
            })
          ];
          description = "Conditions are true, but the hold time is not over. No action yet. Click for vmalert.";
        })
        (mkStat {
          id = 4;
          title = "Alert pipeline";
          expression = ''max(ALERTS{alertstate="firing",alertname="Watchdog"}) or vector(0)'';
          x = 18;
          y = 0;
          w = 6;
          min = 0;
          max = 1;
          thresholds = healthyThresholds;
          mappings = upMappings;
          links = [
            (mkExternalLink {
              title = "Show the rule groups in vmalert";
              url = "${vmalertUrl}vmalert/groups";
            })
          ];
          description = "DOWN means alerting is broken. Click for vmalert.";
        })
        (mkAlertsTable {
          id = 5;
          y = 4;
          h = 9;
        })
        (mkTimeSeries {
          id = 6;
          title = "Firing alerts by severity";
          description = "Historical count of actionable firing alerts from vmalert's persisted state.";
          overrides = [
            (mkSeriesColor "critical" "red")
            (mkSeriesColor "warning" "orange")
            (mkSeriesColor "info" "blue")
          ];
          targets = [
            (mkTarget {
              expression = ''sum by (severity) (ALERTS{alertstate="firing",severity!="none"})'';
              legend = "{{severity}}";
              refId = "A";
            })
          ];
          x = 0;
          y = 13;
          w = 24;
          unit = "short";
          min = 0;
        })
      ];
      refresh = "30s";
      schemaVersion = 42;
      tags = [
        "alerts"
        "fleet"
        "vmalert"
      ];
      templating.list = [
        {
          current = { };
          hide = 2;
          includeAll = false;
          label = "Datasource";
          multi = false;
          name = "datasource";
          options = [ ];
          query = "prometheus";
          refresh = 1;
          regex = "VictoriaMetrics";
          skipUrlSync = false;
          type = "datasource";
        }
      ];
      time = {
        from = "now-24h";
        to = "now";
      };
      timepicker = { };
      timezone = "browser";
      title = "Alerts Overview";
      uid = "alerts-overview";
      version = 1;
      weekStart = "";
    }
  );
  logsDatasource = {
    type = "victoriametrics-logs-datasource";
    uid = "victorialogs";
  };
  sshAccepted = ''{unit="sshd.service"} _msg:~"^Accepted (publickey|password|keyboard-interactive) for "'';
  sshAcceptedParsed = ''${sshAccepted} | extract_regexp "^Accepted (?P<method>[^ ]+) for (?P<user>[^ ]+) from (?P<source_ip>[^ ]+) port (?P<source_port>[0-9]+) ssh2(?:: (?P<key_type>[^ ]+) (?P<fingerprint>[^ ]+))?$"'';
  sshConnections = ''{unit="sshd.service"} _msg:~"^Connection from " | extract_regexp "^Connection from (?P<source_ip>[^ ]+) port (?P<source_port>[0-9]+) on (?P<destination_ip>[^ ]+) port (?P<destination_port>[0-9]+)"'';
  sshCredentialFailures = ''{unit="sshd.service"} _msg:~"^(Failed |Invalid user |maximum authentication attempts exceeded)"'';
  sshTargetedAccounts = ''{unit="sshd.service"} _msg:~"(Invalid user|authenticating user)" | extract_regexp "(?:Invalid user|authenticating user) (?P<user>[^ ]+) (?:from )?(?P<source_ip>[^ ]+) port"'';
  nonInternetSourcePattern = "^(100[.](6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])[.]|10[.]|127[.]|169[.]254[.]|172[.](1[6-9]|2[0-9]|3[01])[.]|192[.]168[.]|::1$|[fF][cCdD][0-9a-fA-F]{2}:|[fF][eE][89aAbB][0-9a-fA-F]:)";
  sshInternetConnections = ''${sshConnections} | source_ip:!~"${nonInternetSourcePattern}"'';
  sshInternetAccepted = ''${sshAcceptedParsed} | source_ip:!~"${nonInternetSourcePattern}"'';

  sleepReports = ''SYSLOG_IDENTIFIER:="sleep-report"'';
  sleepDrains = "${sleepReports} SLEEP_EXTERNAL_POWER:=no SLEEP_SECONDS:>=1800 SLEEP_BATTERY_PERCENT_PER_HOUR:*";
  sleepDrainUnit = "suffix: %/h";

  sshAccessUid = "ssh-access";
  sleepUid = "sleep";
  sleepReportsPanel = 10;
  networkFlowsUid = "network-flows";
  flowsTopSourcesPanel = 3;
  flowsRawPanel = 5;
  sshAcceptedPanel = 9;
  sshConnectionsPanel = 10;
  sshInternetAcceptedPanel = 14;
  sshRejectionsPanel = 15;

  mkLogsTarget =
    {
      expression,
      refId ? "A",
      queryType ? "stats",
      legend ? null,
      maxLines ? null,
      direction ? null,
    }:
    {
      datasource = logsDatasource;
      editorMode = "code";
      expr = expression;
      inherit refId queryType;
    }
    // lib.optionalAttrs (legend != null) { legendFormat = legend; }
    // lib.optionalAttrs (maxLines != null) { inherit maxLines; }
    // lib.optionalAttrs (direction != null) { inherit direction; };
  mkLogsStat =
    {
      id,
      title,
      description,
      expression,
      links,
      x,
      y,
      w ? 6,
      h ? 4,
      unit ? "short",
      decimals ? 0,
      thresholds ? neutralThresholds,
    }:
    {
      inherit
        id
        title
        description
        ;
      type = "stat";
      datasource = logsDatasource;
      gridPos = {
        inherit
          h
          w
          x
          y
          ;
      };
      fieldConfig = {
        defaults = {
          inherit
            decimals
            unit
            thresholds
            ;
          links = links ++ [
            (mkExploreLink logsDatasource [
              {
                expr = expression;
                queryType = "stats";
                refId = "A";
              }
            ])
          ];
        };
        overrides = [ ];
      };
      options = {
        colorMode = "value";
        graphMode = "none";
        justifyMode = "auto";
        orientation = "auto";
        reduceOptions = {
          calcs = [ "lastNotNull" ];
          fields = "";
          values = false;
        };
        textMode = "auto";
        wideLayout = true;
      };
      targets = [ (mkLogsTarget { inherit expression; }) ];
    };
  mkLogsBarGauge =
    {
      id,
      title,
      description,
      expression,
      legend,
      x,
      y,
      w,
      h,
      unit ? "short",
      links ? [ ],
    }:
    {
      inherit
        id
        title
        description
        ;
      type = "bargauge";
      datasource = logsDatasource;
      gridPos = {
        inherit
          h
          w
          x
          y
          ;
      };
      fieldConfig = {
        defaults = {
          inherit unit;
          links = links ++ [
            (mkExploreLink logsDatasource [
              {
                expr = expression;
                queryType = "stats";
                refId = "A";
              }
            ])
          ];
          min = 0;
          thresholds = neutralThresholds;
        };
        overrides = [ ];
      };
      options = {
        displayMode = "gradient";
        maxVizHeight = 300;
        minVizHeight = 18;
        minVizWidth = 8;
        namePlacement = "left";
        orientation = "horizontal";
        reduceOptions = {
          calcs = [ "lastNotNull" ];
          fields = "";
          values = false;
        };
        showUnfilled = true;
        sizing = "auto";
        valueMode = "color";
      };
      targets = [
        (mkLogsTarget {
          inherit expression legend;
        })
      ];
    };
  mkLogsPanel =
    {
      id,
      title,
      description,
      expression,
      x,
      y,
      w,
      h,
      maxLines ? 500,
    }:
    {
      inherit
        id
        title
        description
        ;
      type = "logs";
      datasource = logsDatasource;
      gridPos = {
        inherit
          h
          w
          x
          y
          ;
      };
      links = lib.optionals (!lib.hasInfix "\${host:json}" expression) [
        (mkExploreLink logsDatasource [
          {
            expr = expression;
            queryType = "instant";
            refId = "A";
          }
        ])
      ];
      options = {
        dedupStrategy = "none";
        enableLogDetails = true;
        prettifyLogMessage = false;
        showCommonLabels = true;
        showLabels = true;
        showTime = true;
        sortOrder = "Descending";
        wrapLogMessage = true;
      };
      targets = [
        (mkLogsTarget {
          inherit expression maxLines;
          queryType = "instant";
          direction = "desc";
        })
      ];
    };
  journalVariables =
    map
      ({ name, label }: {
        current = {
          text = ".*";
          value = ".*";
        };
        hide = 0;
        inherit name label;
        query = ".*";
        options = [ ];
        skipUrlSync = false;
        type = "textbox";
      })
      [
        {
          name = "host";
          label = "Host (regex)";
        }
        {
          name = "manager";
          label = "Manager (system or username, regex)";
        }
        {
          name = "unit";
          label = "Unit (regex)";
        }
      ];
  metricsDatasourceVariable = {
    current = { };
    hide = 2;
    includeAll = false;
    multi = false;
    name = "datasource";
    options = [ ];
    query = "prometheus";
    refresh = 1;
    regex = "VictoriaMetrics";
    skipUrlSync = false;
    type = "datasource";
  };
  selectedJournal = ''
    {host=~''${host:json}}
    (manager:~''${manager:json} OR manager:"")
    (unit:~''${unit:json} OR _SYSTEMD_USER_UNIT:~''${unit:json} OR USER_UNIT:~''${unit:json} OR UNIT:~''${unit:json})
  '';
  failureJournal = ''${selectedJournal} _msg:~"(?i)(fail|error|fatal|panic|timed? out|timeout|uncorrectable|unable to|could not|cannot|permission denied|no space left|exit.code|status=[1-9])"'';
  serviceFailuresDashboard = pkgs.writeText "service-failures.json" (
    builtins.toJSON {
      annotations.list = [ ];
      description = "Current failed units and their journal evidence. Filter by host, manager, and unit; historical messages do not imply that a unit is still failed.";
      editable = false;
      id = null;
      links = fleetDashboardLinks;
      panels = [
        (mkTable {
          id = 1;
          title = "Currently Failed Units";
          description = "Current metric state, independent of the journal time range. Click a unit to filter the messages below. If the cause is missing, widen the time range and check the full journal.";
          expression = failedUnitsExpression;
          x = 0;
          y = 0;
          w = 24;
          h = 7;
          fields = {
            host = 0;
            manager = 1;
            name = 2;
          };
          renamedFields = {
            host = "Host";
            manager = "Manager";
            name = "Unit";
          };
          overrides = [
            (mkFieldLinks "Unit" [
              (mkDashboardLink {
                uid = serviceFailuresUid;
                title = "Show this unit's failure messages";
                host = "\${__data.fields[\"Host\"]:percentencode}";
                manager = "\${__data.fields[\"Manager\"]:percentencode}";
                unit = "\${__data.fields[\"Unit\"]:percentencode}";
              })
            ])
          ];
          transformations = [
            {
              id = "filterByValue";
              options = {
                type = "include";
                match = "all";
                filters =
                  map
                    ({ field, variable }: {
                      fieldName = field;
                      config = {
                        id = "regex";
                        options.value = "^\${${variable}:raw}$";
                      };
                    })
                    [
                      {
                        field = "Host";
                        variable = "host";
                      }
                      {
                        field = "Manager";
                        variable = "manager";
                      }
                      {
                        field = "Unit";
                        variable = "unit";
                      }
                    ];
              };
            }
          ];
        })
        (mkLogsPanel {
          id = 2;
          title = "Failure Messages";
          description = "Error-like journal messages for the selected host, manager, and unit. Includes application errors such as DNS failures and scrub checksum errors. This text filter is a shortcut; the full journal below includes messages it does not match.";
          expression = failureJournal;
          x = 0;
          y = 7;
          w = 24;
          h = 12;
        })
        (mkLogsPanel {
          id = 3;
          title = "Full Unit Journal";
          description = "All collected journal messages for the selection, newest first. Expand a line for invocation IDs, exit results, and original journal fields. Messages require successful log shipping and must fall within the selected time range.";
          expression = selectedJournal;
          x = 0;
          y = 19;
          w = 24;
          h = 14;
        })
      ];
      refresh = "30s";
      schemaVersion = 42;
      tags = [
        "fleet"
        "systemd"
        "logs"
      ];
      templating.list = [ metricsDatasourceVariable ] ++ journalVariables;
      time = {
        from = "now-30d";
        to = "now";
      };
      timepicker = { };
      timezone = "browser";
      title = "Service Failures";
      uid = serviceFailuresUid;
      version = 1;
    }
  );
  fleetLogsDashboard = pkgs.writeText "fleet-logs.json" (
    builtins.toJSON {
      annotations.list = [ ];
      description = "Host and unit journal details behind fleet health, storage, deployment, and connectivity panels.";
      editable = false;
      id = null;
      links = fleetDashboardLinks;
      panels = [
        (mkLogsPanel {
          id = 1;
          title = "Errors And Failure Messages";
          description = "Error-like messages for the selection. Use the full journal for context and messages outside the text filter.";
          expression = failureJournal;
          x = 0;
          y = 0;
          w = 24;
          h = 12;
        })
        (mkLogsPanel {
          id = 2;
          title = "Full Journal";
          description = "Collected journal messages for the selected host, manager, and unit. Expand a line for original fields. Change the regex filters or widen the time range if necessary.";
          expression = selectedJournal;
          x = 0;
          y = 12;
          w = 24;
          h = 16;
        })
      ];
      refresh = "30s";
      schemaVersion = 42;
      tags = [
        "fleet"
        "logs"
      ];
      templating.list = journalVariables;
      time = {
        from = "now-24h";
        to = "now";
      };
      timepicker = { };
      timezone = "browser";
      title = "Fleet Logs";
      uid = fleetLogsUid;
      version = 1;
    }
  );
  sshAccessDashboard = pkgs.writeText "ssh-access.json" (
    builtins.toJSON {
      annotations.list = [ ];
      description = "SSH participants and outcomes across the fleet. Counts are log events in the selected time range, not unique people or interactive sessions.";
      editable = false;
      fiscalYearStartMonth = 0;
      graphTooltip = 1;
      id = null;
      links = fleetDashboardLinks;
      liveNow = false;
      panels = [
        (mkRow {
          id = 1;
          title = "Security Posture";
          y = 0;
        })
        (mkLogsStat {
          id = 2;
          title = "Accepted authentications";
          description = "Successful OpenSSH authentication events. Click the value for the source, account, method, and key of each one.";
          expression = "${sshAccepted} | stats count() as logins";
          links = [
            (mkPanelLink {
              uid = sshAccessUid;
              panel = sshAcceptedPanel;
              title = "Show the matching events";
            })
          ];
          x = 0;
          y = 1;
        })
        (mkLogsStat {
          id = 3;
          title = "Accepted via internet";
          description = "Successful authentications from outside private, loopback, link-local, and Tailscale CGNAT ranges. Any value warrants identity review; click the value for the events behind it.";
          expression = "${sshInternetAccepted} | stats count() as logins";
          links = [
            (mkPanelLink {
              uid = sshAccessUid;
              panel = sshInternetAcceptedPanel;
              title = "Show the matching events";
            })
          ];
          x = 6;
          y = 1;
          thresholds = warningThresholds;
        })
        (mkLogsStat {
          id = 4;
          title = "Internet connections";
          description = "TCP connections to fleet SSH endpoints from public source addresses; this is exposure volume, not successful authentication. Click the value for the individual attempts.";
          expression = "${sshInternetConnections} | stats count() as connections";
          links = [
            (mkPanelLink {
              uid = sshAccessUid;
              panel = sshConnectionsPanel;
              title = "Show the matching events";
            })
          ];
          x = 12;
          y = 1;
        })
        (mkLogsStat {
          id = 5;
          title = "Credential rejections";
          description = "Failed credentials, invalid users, and maximum-attempt events. A connection can produce more than one rejection event. Click the value for the raw messages.";
          expression = "${sshCredentialFailures} | stats count() as rejections";
          links = [
            (mkPanelLink {
              uid = sshAccessUid;
              panel = sshRejectionsPanel;
              title = "Show the matching events";
            })
          ];
          x = 18;
          y = 1;
          thresholds = {
            mode = "absolute";
            steps = [
              {
                color = "green";
                value = null;
              }
              {
                color = "orange";
                value = 1;
              }
            ];
          };
        })

        (mkRow {
          id = 6;
          title = "Activity Over Time";
          y = 5;
        })
        {
          id = 7;
          title = "SSH activity by destination host";
          description = "Public connection volume, successful authentications, and credential-rejection events over the selected range.";
          type = "timeseries";
          datasource = logsDatasource;
          gridPos = {
            h = 8;
            w = 24;
            x = 0;
            y = 6;
          };
          fieldConfig = {
            defaults = {
              min = 0;
              unit = "short";
              color.mode = "palette-classic";
              custom = {
                axisCenteredZero = false;
                axisColorMode = "text";
                axisLabel = "Events";
                axisPlacement = "auto";
                drawStyle = "line";
                fillOpacity = 16;
                gradientMode = "none";
                lineInterpolation = "smooth";
                lineWidth = 2;
                pointSize = 4;
                scaleDistribution.type = "linear";
                showPoints = "never";
                spanNulls = false;
                stacking = {
                  group = "A";
                  mode = "none";
                };
                thresholdsStyle.mode = "off";
              };
              thresholds = {
                mode = "absolute";
                steps = [
                  {
                    color = "green";
                    value = null;
                  }
                ];
              };
            };
            overrides = [ ];
          };
          options = {
            legend = {
              calcs = [ "lastNotNull" ];
              displayMode = "table";
              placement = "bottom";
              showLegend = true;
            };
            tooltip = {
              hideZeros = false;
              mode = "multi";
              sort = "desc";
            };
          };
          targets = [
            (mkLogsTarget {
              expression = "${sshInternetConnections} | stats by (host) count() as connections";
              refId = "A";
              queryType = "statsRange";
              legend = "Internet connections: {{host}}";
            })
            (mkLogsTarget {
              expression = "${sshAccepted} | stats by (host) count() as logins";
              refId = "B";
              queryType = "statsRange";
              legend = "Accepted: {{host}}";
            })
            (mkLogsTarget {
              expression = "${sshCredentialFailures} | stats by (host) count() as rejections";
              refId = "C";
              queryType = "statsRange";
              legend = "Rejected: {{host}}";
            })
          ];
        }

        (mkRow {
          id = 8;
          title = "Event Detail";
          y = 14;
        })
        (mkLogsPanel {
          id = sshAcceptedPanel;
          title = "Accepted authentication events";
          description = "Successful source -> destination identity events. Expand a line for the original journal fields.";
          expression = ''${sshAcceptedParsed} | format "info" as level | format "<source_ip> -> <host> user=<user> method=<method> key=<key_type> <fingerprint>"'';
          x = 0;
          y = 15;
          w = 12;
          h = 14;
          maxLines = 500;
        })
        (mkLogsPanel {
          id = sshInternetAcceptedPanel;
          title = "Accepted via internet events";
          description = "The subset of accepted authentications whose source address is outside private, loopback, link-local, and Tailscale CGNAT ranges. Every line here is a successful login from the public internet.";
          expression = ''${sshInternetAccepted} | format "error" as level | format "<source_ip> -> <host> user=<user> method=<method> key=<key_type> <fingerprint>"'';
          x = 12;
          y = 15;
          w = 12;
          h = 14;
          maxLines = 500;
        })
        (mkLogsPanel {
          id = sshConnectionsPanel;
          title = "SSH connection attempts";
          description = "Every source socket -> destination inventory host and local SSH endpoint, whether or not authentication was attempted.";
          expression = ''${sshConnections} | format "info" as level | format "<source_ip>:<source_port> -> <host> (<destination_ip>:<destination_port>)"'';
          x = 0;
          y = 29;
          w = 12;
          h = 14;
          maxLines = 500;
        })
        (mkLogsPanel {
          id = sshRejectionsPanel;
          title = "Credential rejection events";
          description = "Raw sshd messages behind the rejection count. The message shapes differ between failed credentials, invalid users, and maximum-attempt events, so the original text is shown instead of a parsed summary.";
          expression = ''${sshCredentialFailures} | format "warn" as level'';
          x = 12;
          y = 29;
          w = 12;
          h = 14;
          maxLines = 500;
        })

        (mkRow {
          id = 11;
          title = "Investigation Breakdowns";
          y = 43;
        })
        (mkLogsBarGauge {
          id = 12;
          title = "Top internet sources";
          description = "Public source addresses ranked by TCP connections, with the destination inventory host and local endpoint in each label.";
          expression = "${sshInternetConnections} | stats by (source_ip,host,destination_ip,destination_port) count() as connections | sort by (connections desc) limit 12";
          legend = "{{source_ip}} -> {{host}} ({{destination_ip}}:{{destination_port}})";
          x = 0;
          y = 44;
          w = 12;
          h = 10;
        })
        (mkLogsBarGauge {
          id = 13;
          title = "Targeted accounts";
          description = "Usernames observed in invalid-user and pre-authentication messages, ranked by event count. This is a narrower filter than Credential rejections and will not reconcile with it.";
          expression = "${sshTargetedAccounts} | stats by (user,source_ip,host) count() as events | sort by (events desc) limit 12";
          legend = "{{user}} <= {{source_ip}} -> {{host}}";
          x = 12;
          y = 44;
          w = 12;
          h = 10;
        })
      ];
      refresh = "30s";
      schemaVersion = 42;
      tags = [
        "fleet"
        "security"
        "ssh"
      ];
      templating.list = [ ];
      time = {
        from = "now-24h";
        to = "now";
      };
      timepicker = { };
      timezone = "browser";
      title = "SSH Access";
      uid = sshAccessUid;
      version = 4;
      weekStart = "";
    }
  );
  sleepDashboard = pkgs.writeText "sleep.json" (
    builtins.toJSON {
      annotations.list = [ ];
      description = "Sleep of laptops and handhelds: how long they slept, whether the hardware reached its deep sleep state, and how much battery each sleep used. Each device reports its sleeps after it wakes, and handhelds send them at most once per hour of awake time.";
      editable = false;
      fiscalYearStartMonth = 0;
      graphTooltip = 1;
      id = null;
      links = fleetDashboardLinks;
      liveNow = false;
      panels =
        let
          reportsLink = mkPanelLink {
            uid = sleepUid;
            panel = sleepReportsPanel;
            title = "Show the sleep reports";
          };
        in
        [
          (mkRow {
            id = 1;
            title = "Sleep Health";
            y = 0;
          })
          (mkLogsStat {
            id = 2;
            title = "Sleeps";
            description = "Sleeps reported in the selected time range.";
            expression = "${sleepReports} | stats count() as sleeps";
            links = [ reportsLink ];
            x = 0;
            y = 1;
          })
          (mkLogsStat {
            id = 3;
            title = "Missed deep sleep";
            description = "Sleeps of at least one minute in which the hardware never reached its deep sleep state, so the battery drained faster than it should. Click the value for the reports.";
            expression = "${sleepReports} SLEEP_DEEP:=missed SLEEP_SECONDS:>=60 | stats count() as sleeps";
            links = [ reportsLink ];
            x = 6;
            y = 1;
            thresholds = alertWarningThresholds;
          })
          (mkLogsStat {
            id = 4;
            title = "Failed sleeps";
            description = "Sleeps that a device or process stopped. The report names the step and the device.";
            expression = "${sleepReports} SLEEP_RESULT:=failed | stats count() as sleeps";
            links = [ reportsLink ];
            x = 12;
            y = 1;
            thresholds = alertWarningThresholds;
          })
          (mkLogsStat {
            id = 5;
            title = "Median drain";
            description = "Median battery drain of sleeps of at least 30 minutes without external power.";
            expression = "${sleepDrains} | stats median(SLEEP_BATTERY_PERCENT_PER_HOUR) as drain";
            links = [ reportsLink ];
            x = 18;
            y = 1;
            unit = sleepDrainUnit;
            decimals = 2;
          })

          (mkRow {
            id = 6;
            title = "By Device";
            y = 5;
          })
          (mkLogsBarGauge {
            id = 7;
            title = "Average drain per device";
            description = "Average battery drain of sleeps of at least 30 minutes without external power.";
            expression = "${sleepDrains} | stats by (host) avg(SLEEP_BATTERY_PERCENT_PER_HOUR) as drain | sort by (drain desc)";
            legend = "{{host}}";
            unit = sleepDrainUnit;
            links = [ reportsLink ];
            x = 0;
            y = 6;
            w = 12;
            h = 8;
          })
          (mkLogsBarGauge {
            id = 8;
            title = "Deep sleep share per device";
            description = "Share of sleeps of at least one minute in which the hardware reached its deep sleep state.";
            expression = "${sleepReports} SLEEP_SECONDS:>=60 | stats by (host) count() as sleeps, count() if (SLEEP_DEEP:=reached) as deep | math deep * 100 / sleeps as share | fields host, share | sort by (share)";
            legend = "{{host}}";
            unit = "percent";
            links = [ reportsLink ];
            x = 12;
            y = 6;
            w = 12;
            h = 8;
          })

          (mkRow {
            id = 9;
            title = "Reports";
            y = 14;
          })
          (mkLogsPanel {
            id = sleepReportsPanel;
            title = "Sleep reports";
            description = "One line per sleep. Expand a line for the exact time asleep, the deep sleep counters, the battery values and the wakeup sources.";
            expression = ''${sleepReports} | format if (priority:=4) "warn" as level | format if (priority:!=4) "info" as level'';
            x = 0;
            y = 15;
            w = 24;
            h = 14;
          })
        ];
      refresh = "1m";
      schemaVersion = 42;
      tags = [
        "fleet"
        "power"
      ];
      templating.list = [ ];
      time = {
        from = "now-7d";
        to = "now";
      };
      timepicker = { };
      timezone = "browser";
      title = "Sleep";
      uid = sleepUid;
      version = 1;
      weekStart = "";
    }
  );
  lanActivityDashboard = pkgs.writeText "lan-activity.json" (
    builtins.toJSON {
      annotations.list = [ ];
      description = "DNS activity, DHCP leases, and router events observed at the LAN gateways.";
      editable = false;
      fiscalYearStartMonth = 0;
      graphTooltip = 1;
      id = null;
      links = fleetDashboardLinks;
      liveNow = false;
      panels = [
        (mkLogsBarGauge {
          id = 1;
          title = "Top DNS clients";
          description = "Clients ranked by DNS queries in the selected time range.";
          expression = "event_kind:dns_query dns.client:* | stats by (dns.client) count() as queries | sort by (queries desc) limit 15";
          legend = "{{dns.client}}";
          x = 0;
          y = 0;
          w = 12;
          h = 10;
        })
        (mkLogsBarGauge {
          id = 2;
          title = "Top queried names";
          description = "DNS names ranked by query count in the selected time range.";
          expression = "event_kind:dns_query dns.name:* | stats by (dns.name) count() as queries | sort by (queries desc) limit 15";
          legend = "{{dns.name}}";
          x = 12;
          y = 0;
          w = 12;
          h = 10;
        })
        (mkLogsPanel {
          id = 3;
          title = "DHCP leases";
          description = "Recent DHCP acknowledgements with client address, MAC, and hostname.";
          expression = "event_kind:dhcp_lease";
          x = 0;
          y = 10;
          w = 12;
          h = 12;
        })
        (mkLogsPanel {
          id = 4;
          title = "Router events";
          description = "Raw router syslog events, including unparsed DNS and DHCP messages.";
          expression = ''{host=~"${lib.concatStringsSep "|" inputs.self.lib.syslog.senders}"}'';
          x = 12;
          y = 10;
          w = 12;
          h = 12;
        })
      ];
      refresh = "30s";
      schemaVersion = 42;
      tags = [
        "dns"
        "fleet"
        "lan"
        "security"
      ];
      templating.list = [ ];
      time = {
        from = "now-24h";
        to = "now";
      };
      timepicker = { };
      timezone = "browser";
      title = "LAN Activity";
      uid = "lan-activity";
      version = 1;
      weekStart = "";
    }
  );
  networkFlowsDashboard = pkgs.writeText "network-flows.json" (
    builtins.toJSON {
      annotations.list = [ ];
      description = "Sampling-adjusted IPFIX flow volume and endpoints observed by fleet flow exporters.";
      editable = false;
      fiscalYearStartMonth = 0;
      graphTooltip = 1;
      id = null;
      links = fleetDashboardLinks;
      liveNow = false;
      panels = [
        (mkLogsStat {
          id = 1;
          title = "Estimated bytes";
          description = "Sampling-adjusted bytes in the time range. Click for the top sources.";
          expression = "event_kind:network_flow | stats sum(flow.estimated_bytes) as bytes";
          links = [
            (mkPanelLink {
              uid = networkFlowsUid;
              panel = flowsTopSourcesPanel;
              title = "Show the top sources";
            })
          ];
          x = 0;
          y = 0;
          w = 12;
          h = 5;
          unit = "bytes";
          decimals = null;
        })
        (mkLogsStat {
          id = 2;
          title = "Flow records";
          description = "Decoded IPFIX records in the time range. Click for the raw records.";
          expression = "event_kind:network_flow | stats count() as flows";
          links = [
            (mkPanelLink {
              uid = networkFlowsUid;
              panel = flowsRawPanel;
              title = "Show the raw records";
            })
          ];
          x = 12;
          y = 0;
          w = 12;
          h = 5;
          decimals = null;
        })
        (mkLogsBarGauge {
          id = flowsTopSourcesPanel;
          title = "Top source addresses";
          description = "Sources ranked by sampling-adjusted bytes in observed flow records.";
          expression = "event_kind:network_flow flow.src_addr:* | stats by (flow.src_addr) sum(flow.estimated_bytes) as bytes | sort by (bytes desc) limit 12";
          legend = "{{flow.src_addr}}";
          x = 0;
          y = 5;
          w = 12;
          h = 10;
          unit = "bytes";
        })
        (mkLogsBarGauge {
          id = 4;
          title = "Top destination addresses";
          description = "Destinations ranked by sampling-adjusted bytes in observed flow records.";
          expression = "event_kind:network_flow flow.dst_addr:* | stats by (flow.dst_addr) sum(flow.estimated_bytes) as bytes | sort by (bytes desc) limit 12";
          legend = "{{flow.dst_addr}}";
          x = 12;
          y = 5;
          w = 12;
          h = 10;
          unit = "bytes";
        })
        {
          id = flowsRawPanel;
          title = "Raw flow records";
          description = "Decoded GoFlow2 records; expand a row to inspect all IPFIX fields.";
          type = "logs";
          datasource = logsDatasource;
          gridPos = {
            h = 12;
            w = 24;
            x = 0;
            y = 15;
          };
          options = {
            dedupStrategy = "none";
            enableLogDetails = true;
            prettifyLogMessage = true;
            showCommonLabels = false;
            showLabels = false;
            showTime = true;
            sortOrder = "Descending";
            wrapLogMessage = false;
          };
          targets = [
            {
              datasource = logsDatasource;
              direction = "desc";
              editorMode = "code";
              expr = "event_kind:network_flow";
              maxLines = 500;
              queryType = "instant";
              refId = "A";
            }
          ];
        }
      ];
      refresh = "30s";
      schemaVersion = 42;
      tags = [
        "fleet"
        "network"
        "security"
        "ipfix"
      ];
      templating.list = [ ];
      time = {
        from = "now-6h";
        to = "now";
      };
      timepicker = { };
      timezone = "browser";
      title = "Network Flows";
      uid = networkFlowsUid;
      version = 2;
      weekStart = "";
    }
  );
  dashboards = pkgs.linkFarm "grafana-fleet-dashboards" [
    {
      name = "service-failures.json";
      path = serviceFailuresDashboard;
    }
    {
      name = "fleet-logs.json";
      path = fleetLogsDashboard;
    }
    {
      name = "fleet-overview.json";
      path = dashboard;
    }
    {
      name = "alerts-overview.json";
      path = alertsDashboard;
    }
    {
      name = "ssh-access.json";
      path = sshAccessDashboard;
    }
    {
      name = "sleep.json";
      path = sleepDashboard;
    }
    {
      name = "network-flows.json";
      path = networkFlowsDashboard;
    }
    {
      name = "lan-activity.json";
      path = lanActivityDashboard;
    }
  ];
in
{
  services.grafana = {
    declarativePlugins = [ pkgs.grafanaPlugins.victoriametrics-logs-datasource ];

    settings = {
      analytics = {
        check_for_updates = false;
        check_for_plugin_updates = false;
        feedback_links_enabled = false;
      };
      dashboards.default_home_dashboard_path = toString dashboard;
      feature_toggles."grafana.dashboardsAutoHeightPanels" = true;
      help.enabled = false;
      news.news_feed_enabled = false;
      plugins.plugin_admin_enabled = false;
      public_dashboards.enabled = false;
      snapshots.enabled = false;
      unified_alerting.enabled = false;
    };

    provision.datasources.settings.datasources = [
      {
        name = "VictoriaLogs";
        uid = "victorialogs";
        type = "victoriametrics-logs-datasource";
        access = "proxy";
        url = "http://127.0.0.1:${toString config.services.cluster-victorialogs.listenPort}";
        isDefault = false;
        editable = false;
      }
    ];

    provision.dashboards.settings = {
      apiVersion = 1;
      providers = [
        {
          name = "fleet";
          orgId = 1;
          folder = "Fleet";
          type = "file";
          disableDeletion = true;
          editable = false;
          options.path = dashboards;
        }
      ];
    };
  };

  systemd = {
    tmpfiles.rules = [
      "L+ ${metricsDirectory}/fleet-monitoring-policy.prom - - - - ${monitoringPolicyMetrics}"
      "L+ ${metricsDirectory}/fleet-expected-tags.prom - - - - ${expectedTagMetrics}"
    ];

    services = {
      dotfiles-main-revision-metrics = {
        description = "Export the current dotfiles main revision";
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe mainRevisionCollector;
        };
      };

      fleet-tailnet-metrics = {
        description = "Export Headscale node state for fleet monitoring";
        after = [ "headscale.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecCondition = "${config.systemd.package}/bin/systemctl is-active --quiet headscale.service";
          ExecStart = lib.getExe tailnetMetricsCollector;
          User = "root";
          Group = "root";
          NoNewPrivileges = true;
          PrivateTmp = true;
          ProtectHome = true;
          ProtectSystem = "strict";
          ReadWritePaths = [ metricsDirectory ];
          UMask = "0022";
        };
      };
    };

    timers = {
      dotfiles-main-revision-metrics = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "2m";
          OnUnitActiveSec = "15m";
          Unit = "dotfiles-main-revision-metrics.service";
        };
      };

      fleet-tailnet-metrics = {
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnBootSec = "30s";
          OnUnitActiveSec = "30s";
          Unit = "fleet-tailnet-metrics.service";
        };
      };
    };
  };
}
