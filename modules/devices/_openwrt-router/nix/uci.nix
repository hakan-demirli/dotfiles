{
  lib,
  lan,
  ulaPrefix,
  wifi,
  radio,
  segments,
  wanBlocked,
  routes,
  deploySecrets,
  tailscaleLoginServer,
  bootstrap,
}:
let
  quote = value: "'${lib.replaceStrings [ "'" ] [ "'\\''" ] (toString value)}'";
  option = name: value: "option ${name} ${quote value}";
  list = name: value: "list ${name} ${quote value}";
  section =
    type: name: options:
    lib.concatStringsSep "\n\t" (
      [ "config ${type}${lib.optionalString (name != null) " ${quote name}"}" ] ++ options
    )
    + "\n";
  render = lib.concatStringsSep "\n";

  secret = file: kind: token: reference: {
    inherit file kind token;
    inherit (reference) path;
    source = reference.source or deploySecrets;
  };

  lanWifiPassword = "__LAN_WIFI_PASSWORD__";
  wifiPassword =
    segment:
    secret "etc/config/wireless" "wifi-password" "__WIFI_PASSWORD_${segment.name}__" {
      path = [
        segment.name
        "wifi_password"
      ];
    };
  hostMac = host: secret "etc/config/dhcp" "mac" "__HOST_MAC_${host.name}__" host.mac;
  blockedMac =
    device: secret "etc/config/firewall" "mac" "__WAN_BLOCKED_MAC_${device.name}__" device.mac;
  routedMac =
    route:
    secret "etc/config/dhcp" "mac" "__ROUTED_HOST_MAC_${route.id}__" {
      path = [
        "lan"
        "routed_hosts"
        route.id
      ];
    };

  segmentHosts = lib.concatMap (
    segment: map (host: host // { segment = segment.name; }) (segment.hosts or [ ])
  ) segments;
  isolatedSegments = lib.filter (segment: !segment.internet) segments;
  internetSegments = lib.filter (segment: segment.internet) segments;

  prefixLength = lib.toInt (lib.last (lib.splitString "/" lan.prefix_v4));
  netmask = lib.concatMapStringsSep "." (
    octet:
    let
      bits = lib.min 8 (lib.max 0 (prefixLength - 8 * octet));
    in
    toString (256 - lib.foldl' (acc: _: acc * 2) 1 (lib.range 1 (8 - bits)))
  ) (lib.range 0 3);

  bridge =
    name: ports:
    section "device" null (
      [
        (option "name" "br-${name}")
        (option "type" "bridge")
      ]
      ++ map (list "ports") ports
    );

  network = render (
    [
      (section "interface" "loopback" [
        (option "device" "lo")
        (option "proto" "static")
        (list "ipaddr" "127.0.0.1/8")
      ])
      (section "globals" "globals" [
        (option "ula_prefix" ulaPrefix)
      ])
      (bridge "lan" [
        "eth0"
        "eth1"
      ])
      (section "interface" "lan" [
        (option "device" "br-lan")
        (option "proto" "static")
        (option "ipaddr" lan.gateway_v4)
        (option "netmask" netmask)
        (option "ip6assign" "60")
      ])
    ]
    ++ lib.concatMap (segment: [
      (bridge segment.name [ ])
      (section "interface" segment.name [
        (option "device" "br-${segment.name}")
        (option "proto" "static")
        (option "ipaddr" segment.gateway)
        (option "netmask" "255.255.255.0")
      ])
    ]) segments
    ++ [
      (section "interface" "usbwan" [
        (option "proto" "dhcp")
        (option "metric" "15")
      ])
      (section "interface" "wwan" [
        (option "proto" "dhcp")
        (option "metric" "20")
      ])
    ]
  );

  zone =
    name: members: policy:
    section "zone" null (
      [ (option "name" name) ]
      ++ members
      ++ [
        (option "input" policy.input)
        (option "output" "ACCEPT")
        (option "forward" policy.forward)
      ]
      ++ policy.options or [ ]
    );
  forwarding =
    src: dest:
    section "forwarding" null [
      (option "src" src)
      (option "dest" dest)
    ];
  rule = name: options: section "rule" null ([ (option "name" name) ] ++ options);

  icmpv6Errors = map (list "icmp_type") [
    "echo-request"
    "echo-reply"
    "destination-unreachable"
    "packet-too-big"
    "time-exceeded"
    "bad-header"
    "unknown-header-type"
  ];

  firewall = render (
    [
      (section "defaults" null [
        (option "syn_flood" "1")
        (option "input" "REJECT")
        (option "output" "ACCEPT")
        (option "forward" "REJECT")
        (option "flow_offloading" "1")
        (option "flow_offloading_hw" "1")
      ])
      (zone "lan" [ (list "network" "lan") ] {
        input = "ACCEPT";
        forward = "ACCEPT";
      })
    ]
    ++ map (
      segment:
      zone segment.name [ (list "network" segment.name) ] {
        input = "REJECT";
        forward = "REJECT";
      }
    ) segments
    ++ [
      (zone "wan"
        [
          (list "network" "usbwan")
          (list "network" "wwan")
        ]
        {
          input = "REJECT";
          forward = "DROP";
          options = [
            (option "masq" "1")
            (option "mtu_fix" "1")
          ];
        }
      )
      (zone "tailscale" [ (list "device" "tailscale0") ] {
        input = "ACCEPT";
        forward = "REJECT";
      })
      (forwarding "lan" "wan")
    ]
    ++ map (segment: forwarding segment.name "wan") internetSegments
    ++ lib.concatMap (
      segment:
      [
        (rule "Allow-${segment.label}-DHCP" [
          (option "src" segment.name)
          (option "proto" "udp")
          (option "src_port" "68")
          (option "dest_port" "67")
          (option "family" "ipv4")
          (option "target" "ACCEPT")
        ])
        (rule "Allow-${segment.label}-DNS" [
          (option "src" segment.name)
          (option "proto" "tcp udp")
          (option "dest_port" "53")
          (option "target" "ACCEPT")
        ])
      ]
      # A segment without internet access takes its time from the router.
      ++ lib.optionals (!segment.internet) [
        (rule "Allow-${segment.label}-NTP" [
          (option "src" segment.name)
          (option "proto" "udp")
          (option "dest_port" "123")
          (option "target" "ACCEPT")
        ])
        (section "redirect" null [
          (option "name" "Redirect-${segment.label}-NTP")
          (option "src" segment.name)
          (option "proto" "udp")
          (option "src_dport" "123")
          (option "dest_port" "123")
          (option "family" "ipv4")
          (option "target" "DNAT")
        ])
      ]
    ) segments
    ++ map (
      host:
      rule "Allow-Trusted-${host.lanAccess.name}" [
        (option "src" "lan")
        (option "dest" host.segment)
        (option "dest_ip" host.ipv4)
        (option "proto" "tcp")
        (option "dest_port" (lib.concatMapStringsSep " " toString host.lanAccess.ports))
        (option "target" "ACCEPT")
      ]
    ) (lib.filter (host: host ? lanAccess) segmentHosts)
    ++ lib.concatMap (segment: [
      (rule "Reject-${segment.label}-Router" [
        (option "src" segment.name)
        (option "proto" "all")
        (option "log" "1")
        (option "limit" "10/minute")
        (option "target" "REJECT")
      ])
      (rule "Reject-${segment.label}-Forward" [
        (option "src" segment.name)
        (option "dest" "*")
        (option "proto" "all")
        (option "log" "1")
        (option "limit" "10/minute")
        (option "target" "REJECT")
      ])
    ]) isolatedSegments
    ++ [
      (rule "Allow-DHCP-Renew" [
        (option "src" "wan")
        (option "proto" "udp")
        (option "dest_port" "68")
        (option "target" "ACCEPT")
        (option "family" "ipv4")
      ])
      (rule "Allow-Ping" [
        (option "src" "wan")
        (option "proto" "icmp")
        (option "icmp_type" "echo-request")
        (option "family" "ipv4")
        (option "target" "ACCEPT")
      ])
      (rule "Allow-IGMP" [
        (option "src" "wan")
        (option "proto" "igmp")
        (option "family" "ipv4")
        (option "target" "ACCEPT")
      ])
      (rule "Allow-DHCPv6" [
        (option "src" "wan")
        (option "proto" "udp")
        (option "dest_port" "546")
        (option "family" "ipv6")
        (option "target" "ACCEPT")
      ])
      (rule "Allow-MLD" [
        (option "src" "wan")
        (option "proto" "icmp")
        (option "src_ip" "fe80::/10")
        (list "icmp_type" "130/0")
        (list "icmp_type" "131/0")
        (list "icmp_type" "132/0")
        (list "icmp_type" "143/0")
        (option "family" "ipv6")
        (option "target" "ACCEPT")
      ])
      (rule "Allow-ICMPv6-Input" (
        [
          (option "src" "wan")
          (option "proto" "icmp")
        ]
        ++ icmpv6Errors
        ++ [
          (list "icmp_type" "router-solicitation")
          (list "icmp_type" "neighbour-solicitation")
          (list "icmp_type" "router-advertisement")
          (list "icmp_type" "neighbour-advertisement")
          (option "limit" "1000/sec")
          (option "family" "ipv6")
          (option "target" "ACCEPT")
        ]
      ))
      (rule "Allow-ICMPv6-Forward" (
        [
          (option "src" "wan")
          (option "dest" "*")
          (option "proto" "icmp")
        ]
        ++ icmpv6Errors
        ++ [
          (option "limit" "1000/sec")
          (option "family" "ipv6")
          (option "target" "ACCEPT")
        ]
      ))
      (rule "Allow-IPSec-ESP" [
        (option "src" "wan")
        (option "dest" "lan")
        (option "proto" "esp")
        (option "target" "ACCEPT")
      ])
      (rule "Allow-ISAKMP" [
        (option "src" "wan")
        (option "dest" "lan")
        (option "dest_port" "500")
        (option "proto" "udp")
        (option "target" "ACCEPT")
      ])
    ]
    ++ lib.optionals (!bootstrap) (
      map (
        device:
        rule "Block-${device.name}-wan" [
          (option "src" "lan")
          (option "dest" "wan")
          (option "src_mac" (blockedMac device).token)
          (option "proto" "all")
          (option "target" "DROP")
        ]
      ) wanBlocked
      ++ map (
        route:
        rule "Allow-Tailnet-${route.id}" [
          (option "src" "tailscale")
          (option "dest" "lan")
          (option "dest_ip" route.ipv4)
          (option "proto" "tcp")
          (option "dest_port" (lib.concatMapStringsSep " " toString route.ports))
          (option "family" "ipv4")
          (option "target" "ACCEPT")
        ]
      ) routes
    )
  );

  pool =
    name: options:
    section "dhcp" name (
      [
        (option "interface" name)
        (option "start" "100")
        (option "limit" "150")
        (option "leasetime" "12h")
        (option "dhcpv4" "server")
      ]
      ++ options
    );

  dhcp = render (
    [
      (section "dnsmasq" null [
        (option "domainneeded" "1")
        (option "boguspriv" "1")
        (option "filterwin2k" "0")
        (option "localise_queries" "1")
        (option "rebind_protection" "1")
        (option "rebind_localhost" "1")
        (option "local" "/lan/")
        (option "domain" "lan")
        (option "expandhosts" "1")
        (option "nonegcache" "0")
        (option "cachesize" "1000")
        (option "authoritative" "1")
        (option "readethers" "1")
        (option "leasefile" "/tmp/dhcp.leases")
        (option "resolvfile" "/tmp/resolv.conf.d/resolv.conf.auto")
        (option "nonwildcard" "1")
        (option "localservice" "1")
        (option "ednspacket_max" "1232")
        (option "filter_aaaa" "0")
        (option "filter_a" "0")
        (option "logqueries" "1")
        (option "logdhcp" "1")
        (option "logfacility" "/tmp/dnsmasq-telemetry.log")
      ])
      (pool "lan" [
        (option "dhcpv6" "server")
        (option "ra" "server")
        (option "ra_slaac" "1")
        (list "ra_flags" "managed-config")
        (list "ra_flags" "other-config")
      ])
    ]
    ++ map (
      segment:
      pool segment.name [
        (option "dhcpv6" "disabled")
        (option "ra" "disabled")
        (option "ndp" "disabled")
      ]
    ) segments
    ++ [
      (section "odhcpd" "odhcpd" [
        (option "maindhcp" "0")
        (option "leasefile" "/tmp/odhcpd.leases")
        (option "leasetrigger" "/usr/sbin/odhcpd-update")
        (option "loglevel" "4")
      ])
    ]
    ++ lib.optionals (!bootstrap) (
      map (
        host:
        section "host" null [
          (option "name" host.name)
          (option "mac" (hostMac host).token)
          (option "ip" host.ipv4)
          (option "leasetime" "infinite")
          (option "dns" "1")
        ]
      ) segmentHosts
      ++ map (
        route:
        section "host" null [
          (option "name" route.id)
          (option "mac" (routedMac route).token)
          (option "ip" route.ipv4)
          (option "dns" "1")
        ]
      ) routes
    )
  );

  lanSsid =
    band:
    wifi.ssid
    + {
      "2g" = "";
      "5g" = "-5G";
      "6g" = "-6G";
    }
    .${band};

  # Automatic selection can pick a DFS channel on 5 GHz. Clients cannot join it
  # before the channel availability check ends.
  channel = band: if band == "5g" then "36" else "auto";

  # The radios share one PHY, so the path names the PHY and the index the radio.
  radioDevice =
    index: band: fields:
    section "wifi-device" "radio${toString index}" (
      [
        (option "type" "mac80211")
        (option "path" radio.path)
        (option "radio" index)
        (option "band" band)
      ]
      ++ lib.optionals (fields != null) [
        (option "channel" fields.channel)
        (option "htmode" fields.htmode)
      ]
      ++ [
        (option "country" wifi.country)
        (option "disabled" (if fields == null then "1" else "0"))
      ]
    );

  accessPoint =
    name: index: fields:
    section "wifi-iface" name (
      [
        (option "device" "radio${toString index}")
        (option "network" fields.network)
        (option "mode" "ap")
        (option "ssid" fields.ssid)
        (option "encryption" fields.encryption)
        (option "key" fields.key)
        (option "ieee80211w" fields.managementFrameProtection)
      ]
      ++ lib.optional (fields.isolate or false) (option "isolate" "1")
      ++ [ (option "disabled" "0") ]
    );

  wireless = render (
    lib.concatLists (
      lib.imap0 (
        index:
        { band, htmode }:
        if bootstrap then
          if band == "2g" then
            [
              (radioDevice index band {
                channel = "auto";
                htmode = "HT20";
              })
              (accessPoint "ap_bootstrap" index {
                network = "lan";
                ssid = "bootstrap";
                encryption = "psk2";
                key = "bootstrap";
                managementFrameProtection = "1";
              })
            ]
          else
            [ (radioDevice index band null) ]
        else
          [
            (radioDevice index band {
              channel = channel band;
              inherit htmode;
            })
            (accessPoint "ap_${band}" index {
              network = "lan";
              ssid = lanSsid band;
              # 6 GHz allows WPA3 only.
              encryption = if band == "6g" then "sae" else "sae-mixed";
              key = lanWifiPassword;
              managementFrameProtection = if band == "6g" then "2" else "1";
            })
          ]
          # The segments stay on 2.4 GHz so that they take no airtime from the LAN clients.
          ++ lib.optionals (band == "2g") (
            map (
              segment:
              accessPoint "ap_${segment.name}_2g" index {
                network = segment.name;
                ssid = "${wifi.ssid}-${segment.name}";
                encryption = "sae-mixed";
                key = (wifiPassword segment).token;
                managementFrameProtection = "1";
                isolate = true;
              }
            ) segments
          )
      ) radio.radios
    )
  );

  travelmate = section "travelmate" "global" [
    (option "trm_enabled" "0")
    (option "trm_iface" "wwan")
    (option "trm_captive" "1")
    (option "trm_proactive" "0")
    (option "trm_autoadd" "0")
    (option "trm_maxretry" "5")
    (option "trm_maxwait" "30")
    (option "trm_minquality" "35")
    (option "trm_radio" "")
    (option "trm_debug" "0")
  ];

  router-tailscale = section "bootstrap" "main" (
    [ (option "login_server" tailscaleLoginServer) ]
    ++ map (route: list "advertise_route" route.prefix) routes
  );
in
{
  inherit
    network
    firewall
    dhcp
    wireless
    travelmate
    router-tailscale
    ;

  secrets = {
    lan = {
      token = lanWifiPassword;
      ssids = map (entry: lanSsid entry.band) radio.radios;
    };
    tokens = lib.optionals (!bootstrap) (
      map wifiPassword segments
      ++ map hostMac segmentHosts
      ++ map blockedMac wanBlocked
      ++ map routedMac routes
    );
  };
}
