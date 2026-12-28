# An access point with a login server, on simulated radios. The server is the
# real one ("office"), or one that an attacker can have: with an authority of
# its own ("stranger"), or with another name of the same authority ("neighbour").
{ pkgs }:
let
  inherit (pkgs) lib;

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
    "alice" PEAP,TTLS,PWD "correct horse"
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
in
{
  inherit serverName certificates;

  module = {
    boot.kernelModules = [ "mac80211_hwsim" ];

    networking = {
      # The VMs of the test driver turn wpa_supplicant off.
      wireless.enable = lib.mkOverride 0 true;
      networkmanager = {
        enable = true;
        unmanaged = [ "wlan0" ];
        # A refused login ends after this time, and the default is 25 seconds.
        settings.connection."802-1x.auth-timeout" = 5;
      };
      firewall.enable = false;
    };

    environment.systemPackages = [ pkgs.iw ];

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

  # Python for the start of a test script.
  script = ''
    def cursor():
        return machine.succeed("journalctl -n 1 --show-cursor -o cat | sed -n 's/^-- cursor: //p'").strip()

    def journal(unit, cursor):
        return f"journalctl -u {unit} --after-cursor='{cursor}' -o cat"

    def server_log(certificate, cursor):
        return machine.succeed(journal(f"access-point-{certificate}", cursor))

    def serve(certificate):
        machine.succeed("systemctl stop 'access-point-*'", "nmcli device disconnect wlan1 || true")
        machine.succeed(f"systemctl start access-point-{certificate}")
        machine.wait_until_succeeds("iw dev wlan0 info | grep -F 'ssid office'", timeout=30)
        machine.wait_until_succeeds("nmcli device wifi list ifname wlan1 --rescan yes | grep -F office", timeout=30)

    machine.wait_for_unit("NetworkManager.service")
    machine.wait_for_unit("wpa_supplicant.service")
    machine.wait_until_succeeds("ip link show wlan1", timeout=30)
  '';
}
