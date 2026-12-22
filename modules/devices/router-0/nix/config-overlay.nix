{
  pkgs,
  router-ui,
  hostname,
  lan,
  subnetRoutes ? [ ],
  tailscaleLoginServer ? null,
  bootstrap ? false,
}:
let
  inherit (pkgs) lib;

  filesRoot = ../files;

  systemConfig = pkgs.writeText "system" (
    lib.replaceStrings [ "__HOSTNAME__" ] [ hostname ] (builtins.readFile ../files/etc/config/system)
  );

  lanPrefixLength = lib.toInt (lib.last (lib.splitString "/" lan.prefix_v4));
  lanNetmask = lib.concatMapStringsSep "." (
    octet:
    let
      bits = lib.min 8 (lib.max 0 (lanPrefixLength - 8 * octet));
    in
    toString (256 - lib.foldl' (acc: _: acc * 2) 1 (lib.range 1 (8 - bits)))
  ) (lib.range 0 3);

  networkConfig = pkgs.writeText "network" (
    lib.replaceStrings [ "__LAN_IPADDR__" "__LAN_NETMASK__" ] [ lan.gateway_v4 lanNetmask ] (
      builtins.readFile ../files/etc/config/network
    )
  );

  routes =
    let
      foreign = lib.filter (route: route.network != lan.id) subnetRoutes;
    in
    lib.throwIf (foreign != [ ]) "router-0: subnet routes outside '${lan.id}' have no firewall zone: ${
      lib.concatMapStringsSep ", " (route: route.id) foreign
    }" (lib.optionals (!bootstrap) subnetRoutes);

  routedHostMacToken = route: "__ROUTED_HOST_MAC_${route.id}__";

  routedHostLeases = pkgs.writeText "dhcp-routed-hosts" (
    lib.concatMapStrings (
      route:
      lib.concatStringsSep "\n" [
        ""
        "config host"
        "\toption name '${route.id}'"
        "\toption mac '${routedHostMacToken route}'"
        "\toption ip '${route.ipv4}'"
        "\toption dns '1'"
        ""
      ]
    ) routes
  );

  routedHostForwards = pkgs.writeText "firewall-routed-hosts" (
    lib.concatMapStrings (
      route:
      lib.concatStringsSep "\n" [
        ""
        "config rule"
        "\toption name 'Allow-Tailnet-${route.id}'"
        "\toption src 'tailscale'"
        "\toption dest 'lan'"
        "\toption dest_ip '${route.ipv4}'"
        "\toption proto 'tcp'"
        "\toption dest_port '${lib.concatMapStringsSep " " toString route.ports}'"
        "\toption family 'ipv4'"
        "\toption target 'ACCEPT'"
        ""
      ]
    ) routes
  );

  travelmateBaseline = pkgs.writeText "travelmate-baseline" ''
    config travelmate 'global'
    	option trm_enabled '0'
    	option trm_iface 'wwan'
    	option trm_captive '1'
    	option trm_proactive '0'
    	option trm_autoadd '0'
    	option trm_maxretry '5'
    	option trm_maxwait '30'
    	option trm_minquality '35'
    	option trm_radio '''
    	option trm_debug '0'
  '';

  wirelessSource =
    if bootstrap then ../files/etc/config/wireless.bootstrap else ../files/etc/config/wireless;

  uhttpdSource =
    if bootstrap then pkgs.writeText "uhttpd-disabled" "" else ../files/etc/config/uhttpd;

  switchWanBlock = pkgs.writeText "firewall-switch-0" (
    lib.concatStringsSep "\n" [
      ""
      "config rule"
      "\toption name 'Block-switch-0-wan'"
      "\toption src 'lan'"
      "\toption dest 'wan'"
      "\toption src_mac '__SWITCH_0_MAC__'"
      "\toption proto 'all'"
      "\toption target 'DROP'"
      ""
    ]
  );

  shellyLease = pkgs.writeText "dhcp-shelly-plug-0" (
    lib.concatStringsSep "\n" [
      ""
      "config host"
      "\toption name 'plug-0'"
      "\toption mac '__SHELLY_PLUG_0_MAC__'"
      "\toption ip '192.168.70.2'"
      "\toption leasetime 'infinite'"
      "\toption dns '1'"
      ""
    ]
  );

  routerTailscaleUci =
    if tailscaleLoginServer == null then
      null
    else
      pkgs.writeText "router-tailscale" (
        ''
          config bootstrap 'main'
          	option login_server '${tailscaleLoginServer}'
        ''
        + lib.concatMapStrings (route: "\tlist advertise_route '${route.prefix}'\n") routes
      );
in
pkgs.runCommand "router-0-config-overlay"
  {
    passthru = {
      inherit bootstrap hostname tailscaleLoginServer;
      routedHosts = map (route: route.id) routes;
      requiredTokens =
        lib.optionals (!bootstrap) [
          "__IOT_WIFI_PASSWORD__"
          "__GUEST_WIFI_PASSWORD__"
          "__LAN_WIFI_PASSWORD__"
          "__SHELLY_PLUG_0_MAC__"
          "__SWITCH_0_MAC__"
        ]
        ++ map routedHostMacToken routes;
    };
  }
  ''
    mkdir -p $out/root

    install -Dm0755 -d $out/root/etc/config
    install -Dm0755 -d $out/root/etc/dropbear
    chmod 700 $out/root/etc/dropbear
    install -Dm0755 -d $out/root/etc/init.d
    install -Dm0755 -d $out/root/etc/uci-defaults
    install -Dm0755 -d $out/root/etc/hotplug.d
    install -Dm0755 -d $out/root/etc/tailscale
    chmod 700 $out/root/etc/tailscale
    install -Dm0755 -d $out/root/usr/bin
    install -Dm0755 -d $out/root/usr/libexec
    install -Dm0755 -d $out/root/lib
    install -Dm0755 -d $out/root/usr/share/luci/menu.d
    install -Dm0755 -d $out/root/usr/share/rpcd/acl.d
    install -Dm0755 -d $out/root/www/luci-static/resources/view/router

    install -Dm0644 ${wirelessSource}                  $out/root/etc/config/wireless
    ${lib.optionalString bootstrap ''
      install -Dm0644 ${travelmateBaseline}            $out/root/etc/config/travelmate
      install -Dm0644 ${travelmateBaseline}            $out/root/usr/share/router/travelmate
    ''}

    install -Dm0644 ${networkConfig}                   $out/root/etc/config/network
    install -Dm0644 ${filesRoot}/etc/config/firewall   $out/root/etc/config/firewall
    ${lib.optionalString (!bootstrap) ''
      cat ${switchWanBlock}                         >> $out/root/etc/config/firewall
      cat ${routedHostForwards}                     >> $out/root/etc/config/firewall
    ''}
    install -Dm0644 ${filesRoot}/etc/config/dhcp       $out/root/etc/config/dhcp
    ${lib.optionalString (!bootstrap) ''
      cat ${shellyLease}                            >> $out/root/etc/config/dhcp
      cat ${routedHostLeases}                       >> $out/root/etc/config/dhcp
    ''}
    install -Dm0644 ${filesRoot}/etc/config/dropbear   $out/root/etc/config/dropbear
    install -Dm0644 ${systemConfig}                    $out/root/etc/config/system
    install -Dm0644 ${uhttpdSource}                    $out/root/etc/config/uhttpd
    install -Dm0644 ${filesRoot}/etc/config/router        $out/root/etc/config/router
    install -Dm0644 ${filesRoot}/etc/config/router-ui     $out/root/etc/config/router-ui

    install -Dm0644 ${filesRoot}/etc/config/prometheus-node-exporter-lua \
      $out/root/etc/config/prometheus-node-exporter-lua

    install -Dm0755 ${filesRoot}/etc/rc.local          $out/root/etc/rc.local

    install -Dm0755 -d $out/root/etc/rc.d
    for f in ${filesRoot}/etc/init.d/router-*; do
      name="$(basename "$f")"
      install -Dm0755 "$f" "$out/root/etc/init.d/$name"

      start_line="$(grep -E '^START=[0-9]+' "$f" | head -n1 | cut -d= -f2 | tr -dc '0-9' || true)"
      if [ -n "$start_line" ]; then
        padded="$(printf '%02d' "$start_line")"
        ln -sf "../init.d/$name" "$out/root/etc/rc.d/S$padded$name"
      fi

      stop_line="$(grep -E '^STOP=[0-9]+' "$f" | head -n1 | cut -d= -f2 | tr -dc '0-9' || true)"
      if [ -n "$stop_line" ]; then
        padded="$(printf '%02d' "$stop_line")"
        ln -sf "../init.d/$name" "$out/root/etc/rc.d/K$padded$name"
      fi
    done

    for f in ${filesRoot}/etc/uci-defaults/*; do
      install -Dm0755 "$f" "$out/root/etc/uci-defaults/$(basename "$f")"
    done

    for f in ${filesRoot}/etc/hotplug.d/*/*; do
      install -Dm0755 "$f" "$out/root/etc/hotplug.d/$(basename "$(dirname "$f")")/$(basename "$f")"
    done

    for f in ${filesRoot}/lib/router-*.sh; do
      install -Dm0644 "$f" "$out/root/lib/$(basename "$f")"
    done

    install -Dm0755 ${router-ui}/bin/router-ui                 $out/root/usr/bin/router-ui
    install -Dm0755 ${filesRoot}/usr/bin/router-ui-set-pin  $out/root/usr/bin/router-ui-set-pin

    for f in ${filesRoot}/usr/libexec/router-*; do
      install -Dm0755 "$f" "$out/root/usr/libexec/$(basename "$f")"
    done

    for f in ${filesRoot}/usr/share/luci/menu.d/*; do
      install -Dm0644 "$f" "$out/root/usr/share/luci/menu.d/$(basename "$f")"
    done

    for f in ${filesRoot}/usr/share/rpcd/acl.d/*; do
      install -Dm0644 "$f" "$out/root/usr/share/rpcd/acl.d/$(basename "$f")"
    done

    for f in ${filesRoot}/www/luci-static/resources/view/router/*; do
      install -Dm0644 "$f" "$out/root/www/luci-static/resources/view/router/$(basename "$f")"
    done

    ${lib.optionalString (routerTailscaleUci != null) ''
      install -Dm0644 ${routerTailscaleUci} $out/root/etc/config/router-tailscale
    ''}

    tar -C $out/root -czf $out/config-overlay.tar.gz .
    (cd $out && sha256sum config-overlay.tar.gz > config-overlay.tar.gz.sha256)
  ''
