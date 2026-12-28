{ pkgs }:
let
  inherit (pkgs) lib;

  networkId = "7b0c1f57-6ad4-4f0e-9d5e-0d3f1c1b2a10";
  enterpriseWifi = import ./enterprise-wifi.nix { inherit pkgs; };
  inherit (enterpriseWifi) serverName certificates;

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
    imports = [ enterpriseWifi.module ];
    environment.systemPackages = [ pkgs.python3 ];
  };

  testScript = enterpriseWifi.script + ''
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
