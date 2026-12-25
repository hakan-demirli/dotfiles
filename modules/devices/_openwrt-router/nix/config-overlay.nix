{
  pkgs,
  id,
  model,
  hostname,
  lan,
  ulaPrefix,
  wifi,
  segments ? [ ],
  wanBlocked ? [ ],
  subnetRoutes ? [ ],
  touchscreenUi ? null,
  tailscaleLoginServer ? null,
  syslog,
  bootstrap ? false,
}:
let
  inherit (pkgs) lib;

  routes =
    let
      foreign = lib.filter (route: route.network != lan.id) subnetRoutes;
    in
    lib.throwIf (foreign != [ ]) "${id}: subnet routes outside '${lan.id}' have no firewall zone: ${
      lib.concatMapStringsSep ", " (route: route.id) foreign
    }" (lib.optionals (!bootstrap) subnetRoutes);

  uci = import ./uci.nix {
    inherit
      lib
      lan
      ulaPrefix
      wifi
      segments
      wanBlocked
      routes
      tailscaleLoginServer
      bootstrap
      ;
    radio = model.wifi;
    deploySecrets = "secrets/${id}/deploy.yaml";
  };

  config = name: pkgs.writeText name uci.${name};

  wifiBands = lib.concatMapStringsSep " " (radio: radio.band) model.wifi.radios;
in
pkgs.runCommand "${id}-config-overlay"
  {
    passthru = {
      inherit bootstrap hostname tailscaleLoginServer;
      secrets = pkgs.writeText "${id}-secrets.json" (builtins.toJSON uci.secrets);
    };
  }
  ''
    install_tree() {
      local path mode
      while IFS= read -r path; do
        case $path in
          etc/init.d/* | etc/uci-defaults/* | etc/hotplug.d/* | etc/rc.local | usr/bin/* | usr/libexec/*)
            mode=0755
            ;;
          *)
            mode=0644
            ;;
        esac
        install -Dm"$mode" "$1/$path" "$out/root/$path"
      done < <(cd "$1" && find . -type f -printf '%P\n')
    }

    mkdir -p $out/root

    install -Dm0755 -d $out/root/etc/dropbear
    chmod 700 $out/root/etc/dropbear
    install -Dm0755 -d $out/root/etc/tailscale
    chmod 700 $out/root/etc/tailscale

    install_tree ${../files}
    ${lib.optionalString (touchscreenUi != null) ''
      install_tree ${../touchscreen}
      install -Dm0755 ${touchscreenUi}/bin/router-ui $out/root/usr/bin/router-ui
    ''}

    substituteInPlace $out/root/etc/config/system \
      --replace-fail __HOSTNAME__ ${lib.escapeShellArg hostname} \
      --replace-fail __LOG_IP__ ${lib.escapeShellArg syslog.address} \
      --replace-fail __LOG_PORT__ ${toString syslog.port}
    substituteInPlace $out/root/usr/libexec/router-hardware-status \
      --replace-fail __ROUTER_WIFI_BANDS__ ${lib.escapeShellArg wifiBands}
    substituteInPlace $out/root/www/luci-static/resources/view/router/panel.js \
      --replace-fail __ROUTER_MODEL__ ${lib.escapeShellArg model.name} \
      --replace-fail __ROUTER_WIFI_BANDS__ ${lib.escapeShellArg wifiBands}

    install -Dm0644 ${config "network"}  $out/root/etc/config/network
    install -Dm0644 ${config "firewall"} $out/root/etc/config/firewall
    install -Dm0644 ${config "dhcp"}     $out/root/etc/config/dhcp
    install -Dm0644 ${config "wireless"} $out/root/etc/config/wireless
    ${lib.optionalString bootstrap ''
      : > $out/root/etc/config/uhttpd
      install -Dm0644 ${config "travelmate"} $out/root/etc/config/travelmate
      install -Dm0644 ${config "travelmate"} $out/root/usr/share/router/travelmate
    ''}
    ${lib.optionalString (tailscaleLoginServer != null) ''
      install -Dm0644 ${config "router-tailscale"} $out/root/etc/config/router-tailscale
    ''}

    install -Dm0755 -d $out/root/etc/rc.d
    for f in $out/root/etc/init.d/*; do
      name="$(basename "$f")"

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

    tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
      -C $out/root -czf $out/config-overlay.tar.gz .
    (cd $out && sha256sum config-overlay.tar.gz > config-overlay.tar.gz.sha256)
  ''
