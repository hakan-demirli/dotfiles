{ pkgs }:
let
  inherit (pkgs) lib;

  enterpriseWifi = import ./enterprise-wifi.nix { inherit pkgs; };
  inherit (enterpriseWifi) serverName certificates;

  inherit
    ((import ../../../home/common/pkgs/nix/desktop_agent.nix { inherit pkgs; }).systemd.user.services)
    desktop-agent
    ;

  # Sends a request, and answers each question with the next answer.
  client = pkgs.writers.writePython3Bin "qa-shell" { flakeIgnore = [ "E501" ]; } ''
    import json
    import os
    import socket
    import sys

    request, answers = json.loads(sys.argv[1]), json.loads(sys.argv[2])
    connection = socket.socket(socket.AF_UNIX)
    connection.settimeout(60)
    connection.connect(os.environ["XDG_RUNTIME_DIR"] + "/desktop-agent.sock")
    if answers is None:
        print(connection.makefile().readline())
        sys.exit(0)
    if request:
        connection.sendall(json.dumps(request).encode() + b"\n")
    asked = {}
    for line in connection.makefile():
        message = json.loads(line)
        for prompt in message.get("prompts", []):
            if prompt["id"] in asked:
                continue
            asked[prompt["id"]] = prompt
            print(json.dumps(prompt), flush=True)
            answer = answers.pop(0) if answers else None
            reply = {"cancel": prompt["id"]} if answer is None else {"answer": prompt["id"], "values": answer}
            connection.sendall(json.dumps(reply).encode() + b"\n")
            if not answers and not request:
                sys.exit(0)
        if "connected" in message or "disk_error" in message:
            print(json.dumps(message), flush=True)
            sys.exit(0)
  '';

  # BlueZ without a radio: it keeps the address of the agent that registers.
  bluez =
    pkgs.writers.writePython3Bin "qa-bluez"
      {
        libraries = [ pkgs.python3Packages.dbus-fast ];
        flakeIgnore = [
          "E501"
          "F821"
          "F722"
        ];
      }
      ''
        import asyncio
        import pathlib

        from dbus_fast import BusType, PropertyAccess
        from dbus_fast.aio import MessageBus
        from dbus_fast.service import ServiceInterface, dbus_property, method


        class Device(ServiceInterface):
            def __init__(self):
                super().__init__("org.bluez.Device1")

            @dbus_property(access=PropertyAccess.READ)
            def Alias(self) -> "s":
                return "QA Keyboard"


        class Manager(ServiceInterface):
            def __init__(self):
                super().__init__("org.bluez.AgentManager1")

            @method()
            def RegisterAgent(self, path: "o", capability: "s"):
                assert capability == "KeyboardDisplay"

            @method()
            def RequestDefaultAgent(self, path: "o"):
                pathlib.Path("/run/qa-default-agent").write_text(path)


        async def main():
            bus = await MessageBus(bus_type=BusType.SYSTEM).connect()
            bus.export("/org/bluez", Manager())
            bus.export("/org/bluez/hci0/dev_1", Device())
            await bus.request_name("org.bluez")
            await bus.wait_for_disconnect()

        asyncio.run(main())
      '';
in
pkgs.testers.runNixOSTest {
  name = "desktop-agent";
  globalTimeout = 420;

  nodes.machine = {
    imports = [ enterpriseWifi.module ];

    users.users.alice = {
      isNormalUser = true;
      uid = 1000;
      extraGroups = [ "networkmanager" ];
    };
    services = {
      getty.autologinUser = "alice";
      dbus.packages = [ pkgs.bluez ];
      gnome.gnome-keyring.enable = true;
    };
    environment.systemPackages = [
      client
      pkgs.cryptsetup
      pkgs.libsecret
    ];

    virtualisation.emptyDiskImages = [
      64
      64
    ];
    services.udisks2.enable = true;
    # A disk of the VM is a part of the system for UDisks, not a USB disk.
    services.udev.extraRules = ''
      SUBSYSTEM=="block", KERNEL=="vd[bc]", ENV{UDISKS_SYSTEM}="0", ENV{UDISKS_AUTO}="1"
    '';

    systemd.user.services.desktop-agent = {
      wantedBy = [ "default.target" ];
      serviceConfig = desktop-agent.Service;
    };
    systemd.services.qa-bluez = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = lib.getExe bluez;
    };
  };

  testScript = enterpriseWifi.script + ''
    import json
    import shlex
    import time

    def as_alice(command):
        return f"su - alice -c {shlex.quote('XDG_RUNTIME_DIR=/run/user/1000 ' + command)}"

    def shell(request, answers):
        output = machine.succeed(
            as_alice(f"qa-shell {shlex.quote(json.dumps(request))} {shlex.quote(json.dumps(answers))}")
        )
        return [json.loads(line) for line in output.splitlines()]

    def login(answers, **fields):
        return shell(
            {
                "connect": {
                    "interface": "wlan1",
                    "ssid": "office",
                    "security": "wpa-eap",
                    "eap": "peap",
                    "inner_auth": "mschapv2",
                    "identity": "alice",
                    "password": "correct horse",
                    "server_domain": "${serverName}",
                    "ca_cert": "${certificates}/office-ca.pem",
                    **fields,
                }
            },
            answers,
        )

    def certificates():
        return machine.succeed("find /home/alice/.local/share/desktop-agent -type f 2>/dev/null | wc -l").strip()

    def forget():
        machine.succeed("nmcli -t -f UUID,TYPE connection show | sed -n 's/:802-11-wireless$//p' | xargs -r nmcli connection delete uuid")

    def profiles():
        return machine.succeed("nmcli -t -f TYPE connection show").count("802-11-wireless")

    machine.wait_until_succeeds("test -S /run/user/1000/desktop-agent.sock", timeout=60)
    machine.wait_until_succeeds("journalctl _UID=1000 | grep -F 'registered with NetworkManager'", timeout=30)

    with subtest("each login of an account connects"):
        serve("office")
        for fields in ({}, {"eap": "ttls"}, {"eap": "pwd"}):
            *questions, result = login([], **fields)
            assert (questions, result["error"]) == ([], ""), (fields, questions, result)
            assert profiles() == 1
            forget()

    with subtest("a wrong password is asked again"):
        serve("office")
        question, result = login([{"password": "correct horse"}], password="wrong")
        assert question["fields"][0]["name"] == "password", question
        assert "password is wrong" in question["message"], question
        assert result["error"] == "", result
        forget()

    with subtest("a fake access point gets no password and leaves no profile"):
        for certificate in ("stranger", "neighbour"):
            serve(certificate)
            start = cursor()
            *_, result = login([])
            assert result["error"], result
            seen = server_log(certificate, start)
            assert "CTRL-EVENT-EAP-STARTED" in seen and "MSCHAPV2" not in seen.upper(), seen
            assert profiles() == 0
        machine.succeed("rm -rf /home/alice/.local/share/desktop-agent")
        login([])
        assert certificates() == "0", certificates()

    with subtest("a login that checks no server is refused"):
        serve("office")
        for fields in ({"server_domain": ""}, {"server_domain": "test"}, {"ca_cert": "/missing.pem"}):
            (result,) = login([], **fields)
            assert result["error"], (fields, result)
            assert profiles() == 0

    with subtest("NetworkManager asks for a secret that a profile lacks"):
        machine.succeed(
            "nmcli connection add type wifi con-name ask ssid office ifname wlan1 connection.autoconnect no "
            "wifi-sec.key-mgmt wpa-eap 802-1x.eap peap 802-1x.phase2-auth mschapv2 802-1x.identity alice "
            "802-1x.ca-cert ${certificates}/office-ca.pem 802-1x.domain-suffix-match ${serverName} "
            "802-1x.password-flags 2"
        )
        # NetworkManager asks the agent of the user who connects.
        path = machine.succeed("nmcli -g GENERAL.DBUS-PATH connection show ask || true").strip()
        path = path or machine.succeed("nmcli -t -f NAME,DBUS-PATH connection show | sed -n 's/^ask://p'").strip()
        device = machine.succeed("nmcli -g GENERAL.DBUS-PATH device show wlan1").strip()
        machine.succeed(as_alice(
            "busctl call org.freedesktop.NetworkManager /org/freedesktop/NetworkManager "
            f"org.freedesktop.NetworkManager ActivateConnection ooo {path} {device} /"
        ))
        (question,) = shell(None, [{"password": "correct horse"}])
        assert (question["source"], question["title"]) == ("network", "ask"), question
        machine.wait_until_succeeds("nmcli -t -f NAME connection show --active | grep -Fx ask", timeout=60)
        forget()

    with subtest("a pairing asks the user"):
        machine.wait_until_succeeds("test -s /run/qa-default-agent", timeout=30)
        agent = machine.succeed(
            "busctl list --no-legend --json=short | ${lib.getExe pkgs.jq} -r "
            "'.[] | select(.unit == \"user@1000.service\" and (.process // \"\" | startswith(\"python\"))) | .name' | head -1"
        ).strip()
        assert agent, machine.succeed("busctl list --no-legend")

        def pair(member, *args):
            return (
                f"busctl call --timeout=60 {agent} /org/desktopagent/bluetooth org.bluez.Agent1 {member} "
                + " ".join(args)
            )

        def during(command, answers):
            machine.succeed(f"rm -f /tmp/reply; systemd-run --unit pair-$RANDOM sh -c {shlex.quote(f'{command} > /tmp/reply 2>&1; echo $? >> /tmp/reply')}")
            questions = shell(None, answers)
            machine.wait_until_succeeds("test -s /tmp/reply", timeout=30)
            return questions[0], machine.succeed("cat /tmp/reply").splitlines()

        device = "/org/bluez/hci0/dev_1"
        question, reply = during(pair("RequestConfirmation", "ou", device, "42"), [{}])
        assert (question["kind"], question["title"], question["code"]) == ("confirm", "QA Keyboard", "000042"), question
        assert reply[-1] == "0", reply

        question, reply = during(pair("RequestConfirmation", "ou", device, "42"), [None])
        assert reply[-1] != "0", reply

        question, reply = during(pair("RequestPinCode", "o", device), [{"code": "1234"}])
        assert reply == ['s "1234"', "0"], reply

        question, reply = during(pair("RequestPasskey", "o", device), [{"code": "654321"}])
        assert reply == ["u 654321", "0"], reply

        question, reply = during(pair("DisplayPasskey", "ouq", device, "7", "0"), [{}])
        assert (question["kind"], question["code"]) == ("display", "000007"), question

    def disks():
        return {disk["name"]: disk for disk in json.loads(
            machine.succeed(as_alice("qa-shell null null")).splitlines()[0]
        )["disks"]}

    def disks_when(ready):
        for _ in range(50):
            state = disks()
            if ready(state):
                return state
            time.sleep(0.2)
        raise AssertionError(state)

    with subtest("a disk mounts when it is plugged in, and ejects"):
        machine.succeed("mkfs.ext4 -L PHOTOS /dev/vdb", "udevadm trigger /dev/vdb")
        machine.wait_until_succeeds("findmnt /dev/vdb", timeout=30)
        disk = disks_when(lambda state: state.get("PHOTOS", {}).get("mountPoint", "").endswith("/PHOTOS"))["PHOTOS"]
        assert not disk["locked"], disk
        shell({"eject_disk": disk["id"]}, [])
        machine.wait_until_fails("findmnt /dev/vdb", timeout=30)
        shell({"open_disk": disk["id"]}, [])
        machine.succeed("findmnt /dev/vdb")

    with subtest("an encrypted disk asks for its password until it is correct"):
        machine.succeed(
            "echo -n secret | cryptsetup luksFormat --pbkdf pbkdf2 --pbkdf-force-iterations 1000 -q /dev/vdc -",
            "echo -n secret | cryptsetup open /dev/vdc qa -",
            "mkfs.ext4 -L SAFE /dev/mapper/qa",
            "cryptsetup close qa",
            "udevadm trigger /dev/vdc",
        )
        questions = shell(None, [{"passphrase": "wrong"}, {"passphrase": "secret"}])
        assert [q["source"] for q in questions] == ["disk", "disk"], questions
        assert "not correct" in questions[1]["message"], questions
        machine.wait_until_succeeds("findmnt -S LABEL=SAFE", timeout=30)
        shell({"eject_disk": disks_when(lambda state: "SAFE" in state)["SAFE"]["id"]}, [])
        machine.wait_until_fails("findmnt -S LABEL=SAFE", timeout=30)
        # A locked disk does not show its label.
        disks_when(lambda state: "SAFE" not in state and any(disk["locked"] for disk in state.values()))

    with subtest("no password is in the log"):
        machine.fail("journalctl _UID=1000 | grep -F 'correct horse'")
  '';
}
