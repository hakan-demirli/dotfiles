{ pkgs, self }:
let
  inherit
    ((import (self + /modules/home/common/pkgs/nix/gamepad_idle_inhibit.nix) { inherit pkgs; }).home)
    packages
    ;

  gamepad = pkgs.writers.writePython3 "qa-gamepad" { libraries = [ pkgs.python3Packages.evdev ]; } ''
    import os
    import sys

    from evdev import AbsInfo, UInput
    from evdev import ecodes as e

    stick = AbsInfo(0, -32768, 32767, 16, 128, 0)
    trigger = AbsInfo(0, 0, 1023, 0, 0, 0)
    capabilities = {
        e.EV_KEY: [e.BTN_SOUTH, e.BTN_EAST, e.BTN_START],
        e.EV_ABS: [
            (e.ABS_X, stick), (e.ABS_Y, stick),
            (e.ABS_RX, stick), (e.ABS_RY, stick),
            (e.ABS_Z, trigger), (e.ABS_RZ, trigger),
        ],
    }
    device = UInput(capabilities, name=sys.argv[1])
    commands = sys.argv[2]
    if not os.path.exists(commands):
        os.mkfifo(commands)
    while True:
        with open(commands) as stream:
            for line in stream:
                kind, code, value = line.split()
                device.write(getattr(e, kind), getattr(e, code), int(value))
                device.syn()
  '';
in
pkgs.testers.runNixOSTest {
  name = "gamepad-idle-inhibit";

  nodes.machine = {
    users.users.alice = {
      isNormalUser = true;
      uid = 1000;
      extraGroups = [ "input" ];
    };
    security = {
      polkit.enable = true;
      pam.services.su.startSession = true;
    };
    boot.kernelModules = [ "uinput" ];
    environment.systemPackages = packages;
    systemd.services = {
      qa-pad = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${gamepad} 'QA Pad' /run/qa-pad";
      };
      qa-late-pad.serviceConfig.ExecStart = "${gamepad} 'QA Late Pad' /run/qa-late-pad";
    };
    virtualisation.memorySize = 1024;
  };

  testScript = ''
    import shlex

    def as_alice(command):
        return f"su - alice -c {shlex.quote(command)}"

    def send(pad, kind, code, value):
        machine.succeed(f"echo '{kind} {code} {value}' > /run/{pad}")

    def inhibited():
        status, _ = machine.execute(
            "busctl get-property org.freedesktop.login1 /org/freedesktop/login1 "
            "org.freedesktop.login1.Manager BlockInhibited | grep -qE '[\":]idle[\":]'"
        )
        return status == 0

    def wait_inhibited(expected):
        test = "" if expected else "! "
        try:
            machine.wait_until_succeeds(
                f"{test}busctl get-property org.freedesktop.login1 /org/freedesktop/login1 "
                "org.freedesktop.login1.Manager BlockInhibited | grep -qE '[\":]idle[\":]'",
                timeout=10,
            )
        except Exception:
            print(machine.succeed("cat /tmp/inhibit.log; systemd-inhibit --list"))
            raise

    machine.wait_for_unit("qa-pad.service")
    machine.wait_until_succeeds("test -p /run/qa-pad")
    machine.succeed(
        as_alice(
            "setsid gamepad-idle-inhibit --hold 2 > /tmp/inhibit.log 2>&1 < /dev/null & "
            "echo $! > /tmp/inhibit.pid"
        )
    )
    machine.wait_until_succeeds("grep -q 'watching QA Pad' /tmp/inhibit.log")

    with subtest("no input and stick noise keep idle allowed"):
        assert not inhibited()
        for value in [300, -250, 120, 0]:
            send("qa-pad", "EV_ABS", "ABS_X", value)
        machine.sleep(1)
        assert not inhibited()

    with subtest("a button press inhibits idle until the hold ends"):
        send("qa-pad", "EV_KEY", "BTN_SOUTH", 1)
        wait_inhibited(True)
        machine.succeed("systemd-inhibit --list --no-legend | grep gamepad-idle-inhibit | grep -q block")
        send("qa-pad", "EV_KEY", "BTN_SOUTH", 0)
        wait_inhibited(False)

    with subtest("a stick or trigger moved past the dead band inhibits idle"):
        send("qa-pad", "EV_ABS", "ABS_RX", 20000)
        wait_inhibited(True)
        send("qa-pad", "EV_ABS", "ABS_RX", 0)
        wait_inhibited(False)
        send("qa-pad", "EV_ABS", "ABS_RZ", 900)
        wait_inhibited(True)
        send("qa-pad", "EV_ABS", "ABS_RZ", 0)
        wait_inhibited(False)

    with subtest("continuous play keeps idle inhibited past the hold"):
        for _ in range(6):
            send("qa-pad", "EV_KEY", "BTN_EAST", 1)
            send("qa-pad", "EV_KEY", "BTN_EAST", 0)
            machine.sleep(1)
            assert inhibited()
        wait_inhibited(False)

    with subtest("a gamepad that appears later is watched"):
        machine.succeed("systemctl start qa-late-pad.service")
        machine.wait_until_succeeds("grep -q 'watching QA Late Pad' /tmp/inhibit.log")
        machine.wait_until_succeeds("test -p /run/qa-late-pad")
        send("qa-late-pad", "EV_KEY", "BTN_START", 1)
        wait_inhibited(True)
        send("qa-late-pad", "EV_KEY", "BTN_START", 0)
        wait_inhibited(False)

    with subtest("a gamepad that comes back is watched again"):
        machine.succeed("systemctl restart qa-pad.service")
        machine.wait_until_succeeds("test $(grep -c 'watching QA Pad' /tmp/inhibit.log) -ge 2")
        send("qa-pad", "EV_KEY", "BTN_SOUTH", 1)
        wait_inhibited(True)
        send("qa-pad", "EV_KEY", "BTN_SOUTH", 0)
        wait_inhibited(False)
        machine.succeed("kill -0 $(cat /tmp/inhibit.pid)")
  '';
}
