{ pkgs, self }:
let
  inherit ((import (self + /modules/home/common/pkgs/nix/input_profile.nix) { inherit pkgs; }).home)
    packages
    ;

  gamepad = pkgs.writers.writePython3 "qa-gamepad" { libraries = [ pkgs.python3Packages.evdev ]; } ''
    import signal

    from evdev import AbsInfo, UInput
    from evdev import ecodes as e

    stick = AbsInfo(0, -32768, 32767, 16, 128, 0)
    trigger = AbsInfo(0, 0, 255, 0, 0, 0)
    hat = AbsInfo(0, -1, 1, 0, 0, 0)
    capabilities = {
        e.EV_KEY: [
            e.BTN_SOUTH, e.BTN_EAST, e.BTN_NORTH, e.BTN_WEST,
            e.BTN_TL, e.BTN_TR, e.BTN_SELECT, e.BTN_START,
            e.BTN_MODE, e.BTN_THUMBL, e.BTN_THUMBR,
        ],
        e.EV_ABS: [
            (e.ABS_X, stick), (e.ABS_Y, stick),
            (e.ABS_RX, stick), (e.ABS_RY, stick),
            (e.ABS_Z, trigger), (e.ABS_RZ, trigger),
            (e.ABS_HAT0X, hat), (e.ABS_HAT0Y, hat),
        ],
    }
    device = UInput(
        capabilities,
        name="QA Gamepad",
        vendor=0x045E,
        product=0x02E0,
        version=1,
        bustype=e.BUS_BLUETOOTH,
    )
    signal.pause()
  '';

  # Waits until a gamepad that InputPlumber made reports a Guide press.
  guideReader =
    pkgs.writers.writePython3 "qa-guide-reader"
      {
        libraries = [ pkgs.python3Packages.evdev ];
      }
      ''
        import select

        from evdev import InputDevice, list_devices
        from evdev import ecodes as e

        devices = [InputDevice(path) for path in list_devices()]
        targets = [
            device for device in devices
            if device.name != "QA Gamepad"
            and e.BTN_MODE in device.capabilities().get(e.EV_KEY, [])
        ]
        assert targets, [device.name for device in devices]
        print("listening", flush=True)
        while True:
            ready, _, _ = select.select(targets, [], [])
            for device in ready:
                for event in device.read():
                    if (event.type, event.code, event.value) == (
                        e.EV_KEY, e.BTN_MODE, 1,
                    ):
                        print("pressed", flush=True)
                        raise SystemExit(0)
      '';

  # Fails unless the Xbox 360 pad that InputPlumber made has the buttons of the real pad.
  xbox360Buttons =
    pkgs.writers.writePython3 "qa-xbox360-buttons"
      {
        libraries = [ pkgs.python3Packages.evdev ];
      }
      ''
        from evdev import InputDevice, list_devices
        from evdev import ecodes as e

        expected = {
            e.BTN_SOUTH, e.BTN_EAST, e.BTN_NORTH, e.BTN_WEST,
            e.BTN_TL, e.BTN_TR, e.BTN_SELECT, e.BTN_START,
            e.BTN_MODE, e.BTN_THUMBL, e.BTN_THUMBR,
        }
        devices = [InputDevice(path) for path in list_devices()]
        pads = [
            device for device in devices
            if device.name == "Microsoft X-Box 360 pad"
        ]
        assert len(pads) == 1, [device.name for device in devices]
        buttons = set(pads[0].capabilities().get(e.EV_KEY, []))
        assert buttons == expected, sorted(buttons ^ expected)
      '';
in
pkgs.testers.runNixOSTest {
  name = "input-profiles";

  nodes.machine = {
    imports = [ (self + /modules/services/input-profiles.nix) ];
    _module.args.owner.username = "alice";

    users.users = {
      alice = {
        isNormalUser = true;
        uid = 1000;
      };
      bob = {
        isNormalUser = true;
        uid = 1001;
      };
    };
    security = {
      polkit.enable = true;
      pam.services.su.startSession = true;
    };
    services.inputplumber = {
      enable = true;
      package = pkgs.callPackage (self + /modules/hardware/retroid-pocket-6/inputplumber/package.nix) {
        libssc = pkgs.callPackage (self + /modules/hardware/retroid-pocket-6/ssc/libssc/package.nix) { };
      };
    };
    boot.kernelModules = [
      "uinput"
      "uhid"
    ];

    environment = {
      systemPackages = packages;
      etc."inputplumber/devices.d/50-qa_gamepad.yaml".text = builtins.toJSON {
        version = 1;
        kind = "CompositeDevice";
        name = "QA Gamepad";
        options = {
          auto_manage = true;
          persist = true;
        };
        matches = [ ];
        source_devices = [
          {
            group = "gamepad";
            evdev = {
              name = "QA Gamepad";
              handler = "event*";
            };
          }
        ];
        target_devices = [
          "xbox-elite"
          "keyboard"
          "mouse"
        ];
      };
    };

    systemd.services.qa-gamepad = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = gamepad;
    };
    virtualisation.memorySize = 1024;
  };

  testScript = ''
    import datetime
    import json
    import shlex

    def as_user(user, command):
        return f"su - {user} -c {shlex.quote(command)}"

    def composite_device():
        output = machine.succeed("busctl --list tree org.shadowblip.InputPlumber")
        devices = [line for line in output.split() if "/CompositeDevice" in line]
        assert len(devices) == 1, output
        return devices[0]

    def profile(device, prop):
        output = machine.succeed(
            f"busctl --json=short get-property org.shadowblip.InputPlumber {device} "
            f"org.shadowblip.Input.CompositeDevice {prop}"
        )
        return json.loads(output)["data"]

    def status(user="alice"):
        return json.loads(machine.succeed(as_user(user, "input-profile json")))

    def targets(device):
        kinds = []
        for path in profile(device, "TargetDevices"):
            code, output = machine.execute(
                f"busctl --json=short get-property org.shadowblip.InputPlumber {path} "
                "org.shadowblip.Input.Target DeviceType"
            )
            if code != 0:
                return None
            kinds.append(json.loads(output)["data"])
        return sorted(kinds)

    def wait_for_targets(device, kinds):
        retry(
            lambda _: targets(device) == sorted(kinds),
            timeout=datetime.timedelta(seconds=60),
        )

    def wait_for_profile(device, path):
        machine.wait_until_succeeds(
            f"busctl get-property org.shadowblip.InputPlumber {device} "
            f"org.shadowblip.Input.CompositeDevice ProfilePath | grep -qF '\"{path}\"'"
        )

    def start_hold(name):
        machine.succeed(
            as_user(
                "alice",
                f"setsid input-profile hold navigate > /tmp/{name}.log 2>&1 < /dev/null & "
                f"echo $! > /tmp/{name}.pid",
            )
        )
        return machine.succeed(f"cat /tmp/{name}.pid").strip()

    machine.succeed("loginctl enable-linger alice")
    machine.wait_for_unit("user@1000.service")
    machine.wait_for_unit("inputplumber.service")
    machine.wait_for_unit("qa-gamepad.service")
    machine.wait_until_succeeds(
        "busctl --list tree org.shadowblip.InputPlumber | grep -q /CompositeDevice"
    )
    device = composite_device()
    directory = "/etc/inputplumber/profiles.d"

    with subtest("the profiles are listed and the first one is the default"):
        current = status()
        assert [entry["id"] for entry in current["profiles"]] == [
            "gamepad", "swapped", "motion", "xbox360", "desktop",
        ], current
        assert current["selected"] == "gamepad", current
        assert current["applied"] is False, current

    with subtest("InputPlumber accepts every profile"):
        for entry in status()["profiles"]:
            machine.succeed(as_user("alice", f"input-profile set {entry['id']}"))
            assert profile(device, "ProfilePath") == f"{directory}/{entry['id']}.yaml"
            assert profile(device, "ProfileName") == entry["name"]
            current = status()
            assert current["selected"] == entry["id"] and current["applied"] is True, current

    with subtest("an unknown profile is refused"):
        output = machine.fail(as_user("alice", "input-profile set missing 2>&1"))
        assert "known profiles: gamepad, swapped, motion, xbox360, desktop" in output, output
        assert status()["selected"] == "desktop"

    with subtest("only the owner can load a profile"):
        machine.fail(as_user("bob", "input-profile set swapped"))
        assert profile(device, "ProfilePath") == f"{directory}/desktop.yaml"

    with subtest("low latency starts off and only the owner switches it"):
        assert status()["low_latency"] is False, status()
        machine.succeed(as_user("alice", "input-profile low-latency on"))
        assert status()["low_latency"] is True, status()
        machine.fail(as_user("bob", "input-profile low-latency off"))
        assert status("bob")["low_latency"] is True
        machine.succeed(as_user("alice", "input-profile low-latency off"))
        assert status()["low_latency"] is False, status()

    with subtest("the daemon loads the selection again after InputPlumber restarts"):
        machine.succeed(
            as_user("alice", "setsid input-profile daemon > /tmp/input-profile.log 2>&1 < /dev/null &")
        )
        machine.wait_until_succeeds("grep -q 'loaded desktop' /tmp/input-profile.log")
        machine.succeed("systemctl restart inputplumber.service")
        machine.wait_until_succeeds(
            "busctl --list tree org.shadowblip.InputPlumber | grep -q /CompositeDevice"
        )
        wait_for_profile(composite_device(), f"{directory}/desktop.yaml")

    with subtest("the daemon loads a new selection into a new device"):
        machine.succeed(as_user("alice", "input-profile set swapped"))
        machine.succeed("systemctl restart qa-gamepad.service inputplumber.service")
        machine.wait_until_succeeds(
            "busctl --list tree org.shadowblip.InputPlumber | grep -q /CompositeDevice"
        )
        wait_for_profile(composite_device(), f"{directory}/swapped.yaml")

    with subtest("the motion profile gives the session a DualSense Edge and the default restores the targets"):
        device = composite_device()
        wait_for_targets(device, ["xbox-elite", "keyboard", "mouse"])
        machine.succeed(as_user("alice", "input-profile set motion"))
        wait_for_targets(device, ["ds5-edge", "keyboard", "mouse"])
        machine.wait_until_succeeds(
            "for node in /sys/class/hidraw/*; do "
            "case $(readlink -f $node/device) in */0003:054C:0DF2.*) "
            "udevadm info --query=property --name=/dev/''${node##*/} "
            "| grep -q '^CURRENT_TAGS=.*:uaccess:' && exit 0;; "
            "esac; done; exit 1"
        )
        machine.succeed(as_user("alice", "input-profile set gamepad"))
        wait_for_targets(device, ["xbox-elite", "keyboard", "mouse"])

    with subtest("the xbox360 profile gives the session an Xbox 360 pad with the buttons of the real pad"):
        device = composite_device()
        machine.succeed(as_user("alice", "input-profile set xbox360"))
        wait_for_targets(device, ["xb360", "keyboard", "mouse"])
        machine.wait_until_succeeds("${xbox360Buttons}")
        machine.succeed(as_user("alice", "input-profile set gamepad"))
        wait_for_targets(device, ["xbox-elite", "keyboard", "mouse"])

    navigate = f"{directory}/navigate.yaml"

    with subtest("navigate is hidden from the picker and cannot be selected"):
        assert "navigate" not in [entry["id"] for entry in status()["profiles"]]
        machine.fail(as_user("alice", "input-profile set navigate"))
        assert status()["selected"] == "gamepad"

    with subtest("a hold loads navigate, keeps the targets and restores the selection when it ends"):
        device = composite_device()
        machine.succeed(as_user("alice", "input-profile set motion"))
        wait_for_targets(device, ["ds5-edge", "keyboard", "mouse"])
        pid = start_hold("hold")
        wait_for_profile(device, navigate)
        assert targets(device) == sorted(["ds5-edge", "keyboard", "mouse"])
        current = status()
        assert current["held"] == "navigate" and current["selected"] == "motion", current
        assert current["applied"] is True, current

        machine.succeed(as_user("alice", "input-profile set desktop"))
        assert profile(device, "ProfilePath") == navigate
        assert status()["selected"] == "desktop"

        machine.succeed(f"kill -TERM {pid}")
        wait_for_profile(device, f"{directory}/desktop.yaml")
        machine.succeed("! test -e /run/user/1000/input-profile/hold")
        assert status()["held"] is None

    with subtest("a hold ends with its parent"):
        machine.succeed(
            as_user(
                "alice",
                "setsid sh -c 'echo $$ > /tmp/parent.pid; input-profile hold navigate & wait' "
                "> /dev/null 2>&1 < /dev/null &",
            )
        )
        wait_for_profile(device, navigate)
        machine.succeed("kill -KILL $(cat /tmp/parent.pid)")
        wait_for_profile(device, f"{directory}/desktop.yaml")
        assert status()["held"] is None

    with subtest("a hold that was killed without cleanup is ignored"):
        pid = start_hold("killed")
        wait_for_profile(device, navigate)
        machine.succeed(f"kill -KILL {pid}")
        machine.succeed("test -e /run/user/1000/input-profile/hold")
        assert status()["held"] is None
        machine.succeed(as_user("alice", "input-profile apply"))
        wait_for_profile(device, f"{directory}/desktop.yaml")

    with subtest("an app keeps its own profile while it is in front"):
        machine.succeed(as_user("alice", "input-profile set gamepad"))
        machine.succeed(as_user("alice", "input-profile focus launcher"))
        machine.succeed(as_user("alice", "input-profile set --app game desktop"))
        assert profile(device, "ProfilePath") == f"{directory}/gamepad.yaml"
        current = status()
        assert current["app"] == "launcher" and current["app_selected"] is None, current

        machine.succeed(as_user("alice", "input-profile focus game"))
        wait_for_profile(device, f"{directory}/desktop.yaml")
        current = status()
        assert current["app"] == "game" and current["app_selected"] == "desktop", current
        assert current["selected"] == "gamepad" and current["applied"] is True, current

        machine.succeed(as_user("alice", "input-profile focus launcher"))
        wait_for_profile(device, f"{directory}/gamepad.yaml")
        machine.succeed(as_user("alice", "input-profile focus"))
        assert status()["app"] is None
        machine.succeed(
            "grep -q '\"game\": \"desktop\"' /home/alice/.local/state/input-profile/apps.json"
        )

    with subtest("an app has its default until the user selects a profile for it"):
        machine.succeed(as_user("alice", "input-profile focus --default desktop browser"))
        wait_for_profile(device, f"{directory}/desktop.yaml")
        assert status()["app_selected"] == "desktop", status()
        machine.succeed(as_user("alice", "input-profile set --app browser gamepad"))
        wait_for_profile(device, f"{directory}/gamepad.yaml")
        machine.succeed(as_user("alice", "input-profile focus --default desktop browser"))
        assert status()["app_selected"] == "gamepad", status()

    with subtest("a hold wins over the profile of the app in front"):
        machine.succeed(as_user("alice", "input-profile focus game"))
        wait_for_profile(device, f"{directory}/desktop.yaml")
        pid = start_hold("app-hold")
        wait_for_profile(device, navigate)
        machine.succeed(f"kill -TERM {pid}")
        wait_for_profile(device, f"{directory}/desktop.yaml")
        machine.succeed(as_user("alice", "input-profile focus launcher"))
        wait_for_profile(device, f"{directory}/gamepad.yaml")

    with subtest("guide presses Guide on the gamepad of the session, for the owner only"):
        machine.succeed("setsid ${guideReader} > /tmp/guide.log 2>&1 < /dev/null &")
        machine.wait_until_succeeds("grep -q listening /tmp/guide.log")
        machine.fail(as_user("bob", "input-profile guide"))
        machine.succeed(as_user("alice", "input-profile guide"))
        machine.wait_until_succeeds("grep -q pressed /tmp/guide.log")
  '';
}
