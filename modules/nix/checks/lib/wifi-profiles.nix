{ pkgs }:
let
  inherit (pkgs) lib;

  networkId = "7b0c1f57-6ad4-4f0e-9d5e-0d3f1c1b2a10";
  serverName = "radius.office.test";

  certificates = pkgs.runCommand "qa-wifi-certificates" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir -p $out
    for authority in office stranger; do
      openssl req -x509 -newkey rsa:2048 -nodes -days 36500 -subj "/CN=QA $authority CA" \
        -keyout $authority-ca.key -out $out/$authority-ca.pem
    done

    issue() {
      openssl req -newkey rsa:2048 -nodes -subj "/CN=$3" -keyout $out/$1.key -out $1.csr
      openssl x509 -req -in $1.csr -days 36500 -CA $out/$2-ca.pem -CAkey $2-ca.key -CAcreateserial \
        -extfile <(printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\n' "$3") -out $out/$1.pem
    }
    issue office office ${serverName}
    issue stranger stranger ${serverName}
    issue neighbour office www.office.test
    chmod a+r $out/*
  '';

  users = pkgs.writeText "qa-eap-users" ''
    * PEAP,TTLS
    "alice" MSCHAPV2,TTLS-MSCHAPV2 "correct horse" [2]
  '';

  accessPoint =
    certificate:
    pkgs.writeText "qa-hostapd-${certificate}.conf" ''
      interface=wlan0
      driver=nl80211
      ctrl_interface=/run/hostapd
      ssid=office
      hw_mode=g
      channel=6
      wpa=2
      wpa_key_mgmt=WPA-EAP
      rsn_pairwise=CCMP
      ieee8021x=1
      eap_server=1
      eap_user_file=${users}
      ca_cert=${certificates}/office-ca.pem
      server_cert=${certificates}/${certificate}.pem
      private_key=${certificates}/${certificate}.key
      logger_stdout=-1
      logger_stdout_level=0
    '';

  networks =
    attrs:
    pkgs.writeText "qa-wifi-networks.json" (
      builtins.toJSON {
        networks.${networkId} = {
          auth = "eap-peap";
          ssid = "office";
          identity = "alice";
          password = "correct horse";
          server_domain = serverName;
        }
        // attrs;
      }
    );

  wifiNetworks = lib.fileset.toSource {
    root = ../../../services;
    fileset = ../../../services/wifi_networks.py;
  };
  profiles = ../../../services/wifi-profiles.py;
  untracked = ../../../services/wifi-untracked.py;
  uci = ../../../devices/_openwrt-router/nix/wifi-to-uci.py;
in
pkgs.testers.runNixOSTest {
  name = "wifi-profiles";
  globalTimeout = 300;

  nodes.machine = {
    boot.kernelModules = [ "mac80211_hwsim" ];

    networking = {
      # The VMs of the test driver turn wpa_supplicant off.
      wireless.enable = lib.mkOverride 0 true;
      networkmanager = {
        enable = true;
        unmanaged = [ "wlan0" ];
      };
      firewall.enable = false;
    };

    environment.systemPackages = [
      pkgs.hostapd
      pkgs.iw
      pkgs.python3
    ];

    systemd.services = lib.genAttrs' [ "office" "stranger" "neighbour" ] (
      certificate:
      lib.nameValuePair "access-point-${certificate}" {
        path = [ pkgs.iproute2 ];
        preStart = "ip address replace 10.77.0.1/24 dev wlan0";
        serviceConfig.ExecStart = "${lib.getExe' pkgs.hostapd "hostapd"} -d ${accessPoint certificate}";
      }
    );

    services.dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings = {
        interface = "wlan0";
        bind-dynamic = true;
        port = 0;
        dhcp-range = "10.77.0.10,10.77.0.50,1h";
      };
    };
  };

  testScript = ''
    import json

    CA = open("${certificates}/office-ca.pem").read()
    BASE = json.load(open("${networks { }}"))["networks"]["${networkId}"]

    def write(path, **fields):
        document = {"networks": {"${networkId}": {**BASE, **fields}}}
        machine.succeed(f"cat > {path} <<'JSON'\n{json.dumps(document)}\nJSON")

    def install(**fields):
        write("/tmp/networks.json", **fields)
        machine.succeed(
            "rm -rf /tmp/profiles",
            "PYTHONPATH=${wifiNetworks} python3 ${profiles} --networks /tmp/networks.json --out-dir /tmp/profiles",
            "install -m 0600 /tmp/profiles/${networkId}.nmconnection /run/NetworkManager/system-connections/office.nmconnection",
            "nmcli connection reload",
        )

    def serve(certificate):
        machine.succeed("systemctl stop 'access-point-*'", "nmcli device disconnect wlan1 || true")
        machine.succeed(f"systemctl start access-point-{certificate}")
        machine.wait_until_succeeds("iw dev wlan0 info | grep -F 'ssid office'", timeout=30)
        machine.wait_until_succeeds("nmcli device wifi list ifname wlan1 --rescan yes | grep -F office", timeout=30)

    def journal(unit, cursor):
        return f"journalctl -u {unit} --after-cursor='{cursor}' -o cat"

    def server_log(certificate, cursor):
        return machine.succeed(journal(f"access-point-{certificate}", cursor))

    def cursor():
        return machine.succeed("journalctl -n 1 --show-cursor -o cat | sed -n 's/^-- cursor: //p'").strip()

    def connects(certificate):
        start = cursor()
        machine.succeed("nmcli --wait 60 connection up uuid ${networkId} ifname wlan1")
        seen = server_log(certificate, start)
        assert "CTRL-EVENT-EAP-SUCCESS" in seen, seen
        assert "MSCHAPV2" in seen.upper(), seen

    def refuses(certificate):
        start = cursor()
        machine.succeed("nmcli --wait 0 connection up uuid ${networkId} ifname wlan1")
        machine.wait_until_succeeds(
            f"{journal('wpa_supplicant', start)} | grep -F CTRL-EVENT-EAP-TLS-CERT-ERROR", timeout=45
        )
        machine.wait_until_succeeds(
            f"{journal('wpa_supplicant', start)} | grep -F CTRL-EVENT-EAP-FAILURE", timeout=30
        )
        seen = server_log(certificate, start)
        assert "CTRL-EVENT-EAP-STARTED" in seen, seen
        assert "CTRL-EVENT-EAP-SUCCESS" not in seen, seen
        # The inner login must not begin, because it would carry the password.
        assert "MSCHAPV2" not in seen.upper(), seen

    machine.wait_for_unit("NetworkManager.service")
    machine.wait_for_unit("wpa_supplicant.service")
    machine.wait_until_succeeds("ip link show wlan1", timeout=30)

    with subtest("a pinned authority connects to the real server"):
        install(ca_cert=CA)
        serve("office")
        connects("office")

    with subtest("TTLS connects to the real server"):
        install(auth="eap-ttls", ca_cert=CA)
        serve("office")
        connects("office")

    with subtest("a fake access point with an authority of its own gets no password"):
        install(ca_cert=CA)
        serve("stranger")
        refuses("stranger")

    with subtest("another server of the same authority gets no password"):
        serve("neighbour")
        refuses("neighbour")

    with subtest("the public authorities do not vouch for a private server"):
        install(ca_cert="system")
        serve("office")
        refuses("office")

    with subtest("wifi-untracked prints a network that the generator accepts"):
        install(ca_cert=CA)
        printed = machine.succeed("${lib.getExe pkgs.python3} ${untracked}")
        assert "server_domain: \"${serverName}\"" in printed, printed
        assert "BEGIN CERTIFICATE" in printed, printed

    with subtest("the generators refuse a network that checks no server"):
        for fields in ({}, {"ca_cert": CA, "server_domain": "test"}, {"ca_cert": "/etc/ca.pem"}):
            write("/tmp/bad.json", uplink_radio="radio0", uplink_autostart=True, **fields)
            machine.fail(
                "PYTHONPATH=${wifiNetworks} python3 ${profiles} --networks /tmp/bad.json --out-dir /tmp/bad"
            )
            machine.fail(
                "PYTHONPATH=${wifiNetworks} python3 ${uci} --networks /tmp/bad.json --wireless-out /tmp/w "
                "--travelmate-out /tmp/t --certificates-root /tmp/root"
            )

    with subtest("the build refuses an encrypted document that checks no server"):
        write("/tmp/encrypted.json")
        machine.fail("python3 ${wifiNetworks}/wifi_networks.py < /tmp/encrypted.json")
        write("/tmp/encrypted.json", ca_cert="ENC[]")
        machine.succeed("python3 ${wifiNetworks}/wifi_networks.py < /tmp/encrypted.json")

    with subtest("the router checks the server too"):
        write("/tmp/uplinks.json", uplink_radio="radio0", uplink_autostart=True, ca_cert=CA)
        machine.succeed(
            "PYTHONPATH=${wifiNetworks} python3 ${uci} --networks /tmp/uplinks.json --wireless-out /tmp/w "
            "--travelmate-out /tmp/t --certificates-root /tmp/root",
            "grep -F \"option ca_cert '/etc/ssl/wifi/office.pem'\" /tmp/w",
            "grep -F \"list domain_suffix_match '${serverName}'\" /tmp/w",
            "diff /tmp/root/etc/ssl/wifi/office.pem ${certificates}/office-ca.pem",
        )
  '';
}
