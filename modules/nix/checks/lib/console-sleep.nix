{
  pkgs,
  self,
  lib,
  ...
}:
let
  inherit ((import (self + /modules/home/common/pkgs/nix/input_profile.nix) { inherit pkgs; }).home)
    packages
    ;

  # The real files with shorter times: 8 seconds on the lit lock, 14 until the
  # screen goes dark and 24 until the device sleeps.
  hypridleConfig = pkgs.writeText "hypridle.conf" (
    builtins.replaceStrings
      [
        "timeout = 240"
        "timeout = 600"
        "condition_retry = 30"
      ]
      [
        "timeout = 14"
        "timeout = 24"
        "condition_retry = 2"
      ]
      (builtins.readFile (self + /modules/home/common/config/hypr/hypridle-console.conf))
  );

  shell = pkgs.runCommand "quickshell-config" { } ''
    cp -r ${self + /modules/home/common/config/quickshell} "$out"
    chmod -R +w "$out"
    substituteInPlace "$out/LockScreen.qml" --replace-fail "interval: 30000" "interval: 8000"
  '';

  hyprlandConfig = pkgs.writeText "hyprland.lua" ''
    hl.config({
      misc = {
        allow_session_lock_restore = true,
        disable_hyprland_logo = true,
        key_press_enables_dpms = true,
        mouse_move_enables_dpms = false,
        dpms_wake_consumes_input = true,
      },
    })

    hl.on("hyprland.start", function()
      hl.exec_cmd("dbus-update-activation-environment --systemd --all && systemctl --user start quickshell.service")
      -- The home screen has the gamepad until an app has a window.
      hl.exec_cmd("foot sleep infinity")
      hl.exec_cmd("hypridle -v --config ${hypridleConfig} > /tmp/hypridle.log 2>&1")
    end)
  '';

  devices = pkgs.writers.writePython3 "qa-devices" { libraries = [ pkgs.python3Packages.evdev ]; } ''
    import os
    import time

    from evdev import AbsInfo, UInput
    from evdev import ecodes as e

    stick = AbsInfo(0, -32768, 32767, 16, 128, 0)
    trigger = AbsInfo(0, 0, 255, 0, 0, 0)
    hat = AbsInfo(0, -1, 1, 0, 0, 0)
    pad = UInput(
        {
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
        },
        name="QA Gamepad",
        vendor=0x045E,
        product=0x02E0,
        version=1,
        bustype=e.BUS_BLUETOOTH,
    )
    power = UInput({e.EV_KEY: [e.KEY_POWER]}, name="QA Power Button")
    os.mkfifo("/run/qa-devices")
    while True:
        with open("/run/qa-devices") as stream:
            for line in stream:
                name, kind, code, value = line.split()
                device = {"pad": pad, "power": power}[name]
                device.write(getattr(e, kind), getattr(e, code), int(value))
                device.syn()
                time.sleep(0.05)
  '';

  # Reads the gamepad like a game does, which does not care who has the focus.
  game = pkgs.writers.writePython3 "qa-game" { libraries = [ pkgs.python3Packages.evdev ]; } ''
    import select
    import sys

    from evdev import InputDevice, list_devices
    from evdev import ecodes as e

    opened = {}
    while True:
        for path in list_devices():
            if path not in opened:
                try:
                    device = InputDevice(path)
                except OSError:
                    continue
                if "X-Box" in device.name:
                    opened[path] = device
                    print("# reads", device.name, flush=True)
                else:
                    device.close()
        ready, _, _ = select.select(list(opened.values()), [], [], 0.2)
        for device in ready:
            try:
                for event in device.read():
                    if event.type == e.EV_KEY and event.value == 1:
                        print("press", event.code, flush=True)
                    if event.type == e.EV_ABS:
                        info = device.absinfo(event.code)
                        if abs(event.value) > info.max / 4:
                            print("axis", event.code, flush=True)
            except OSError:
                del opened[device.path]
                sys.stdout.flush()
  '';
in
pkgs.testers.runNixOSTest {
  name = "console-sleep";

  nodes.machine = {
    imports = [ (self + /modules/services/input-profiles.nix) ];
    _module.args.owner.username = "alice";

    users.users.alice = {
      isNormalUser = true;
      uid = 1000;
      extraGroups = [
        "input"
        "video"
      ];
    };
    security.polkit.enable = true;
    hardware.graphics.enable = true;
    programs.hyprland = {
      enable = true;
      inherit (self.nixosConfigurations.laptop-1.config.programs.hyprland) package;
    };
    services = {
      getty.autologinUser = "alice";
      logind.settings.Login = {
        inherit (self.nixosConfigurations.handheld-0.config.services.logind.settings.Login)
          HandlePowerKey
          HandlePowerKeyLongPress
          ;
      };
      inputplumber = {
        enable = true;
        package = pkgs.callPackage (self + /modules/hardware/retroid-pocket-6/inputplumber/package.nix) {
          libssc = pkgs.callPackage (self + /modules/hardware/retroid-pocket-6/ssc/libssc/package.nix) { };
        };
      };
    };
    boot.kernelModules = [
      "uinput"
      "uhid"
    ];

    environment = {
      systemPackages = packages ++ [
        pkgs.foot
        pkgs.hypridle
        pkgs.jq
        pkgs.quickshell
      ];
      loginShellInit = ''
        if [ "$(tty)" = /dev/tty1 ]; then
          exec Hyprland -c ${hyprlandConfig} > /tmp/hyprland.log 2>&1
        fi
      '';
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

    systemd = {
      tmpfiles.rules = [
        "d /home/alice/.config 0755 alice users -"
        "L+ /home/alice/.config/quickshell - - - - ${shell}"
      ];
      services = {
        qa-devices = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.ExecStart = devices;
        };
        qa-game = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            ExecStart = game;
            StandardOutput = "append:/tmp/game.log";
          };
        };
      };
      user.services.quickshell = {
        environment = {
          PATH = lib.mkForce "/run/wrappers/bin:/run/current-system/sw/bin";
          QT_QUICK_BACKEND = "software";
          QUICKSHELL_CONSOLE = "1";
        };
        serviceConfig = {
          ExecStart = "${lib.getExe' pkgs.quickshell "qs"} -n";
          Restart = "on-failure";
          RestartSec = 1;
        };
      };
    };
    virtualisation = {
      cores = 4;
      memorySize = 3072;
      qemu.options = [
        "-vga none"
        "-device virtio-gpu-pci"
      ];
    };
  };

  testScript = ''
    import json
    import shlex
    import time

    def as_alice(command):
        environment = "export XDG_RUNTIME_DIR=/run/user/1000; export HYPRLAND_INSTANCE_SIGNATURE=$(ls /run/user/1000/hypr | head -n 1); "
        return f"runuser -u alice -- sh -c {shlex.quote(environment + command)}"

    def hyprctl(what):
        return json.loads(machine.succeed(as_alice(f"hyprctl -j {what}")))

    def lit():
        return hyprctl("monitors")[0]["dpmsStatus"]

    def locked():
        return hyprctl("locked")["locked"]

    def state():
        return ("lit" if lit() else "dark", "locked" if locked() else "unlocked")

    def logs():
        return machine.execute("tail -n 25 /tmp/hypridle.log; journalctl -b --no-pager -o cat _SYSTEMD_USER_UNIT=quickshell.service | tail -n 25; systemd-inhibit --list")[1]

    def wait_state(expected, seconds=15.0):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if state() == expected:
                return
            time.sleep(0.2)
        raise AssertionError(f"{state()} is not {expected}\n{logs()}")

    def stays(expected, seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            assert state() == expected, f"{state()} is not {expected}\n{logs()}"
            time.sleep(0.3)

    def send(*events):
        lines = " ".join(shlex.quote(event) for event in events)
        machine.succeed(f"printf '%s\\n' {lines} > /run/qa-devices")
        time.sleep(0.1 * len(events) + 0.2)

    def press(button="BTN_SOUTH"):
        send(f"pad EV_KEY {button} 1", f"pad EV_KEY {button} 0")

    def press_power():
        send("power EV_KEY KEY_POWER 1", "power EV_KEY KEY_POWER 0")

    def game():
        return [line for line in machine.succeed("cat /tmp/game.log").splitlines() if not line.startswith("#")]

    def sleeps():
        return int(machine.succeed("journalctl -b -o cat | grep -c 'Performing sleep operation' || true"))

    def wait_awake(count):
        machine.wait_until_succeeds(f"test $(journalctl -b -o cat | grep -c 'System returned from sleep operation') -ge {count}")

    def charger(online):
        value = "on" if online else "off"
        machine.succeed(f"echo {value} > /sys/module/test_power/parameters/ac_online", f"echo {value} > /sys/module/test_power/parameters/usb_online")

    def power_key_held():
        return machine.succeed("systemd-inhibit --list --no-legend | grep -c handle-power-key || true").strip() != "0"

    machine.succeed("modprobe test_power", "echo freezer > /sys/power/pm_test")
    charger(True)
    try:
        machine.wait_until_succeeds("grep -q 'Registered timeout rule' /tmp/hypridle.log", timeout=120)
        machine.wait_until_succeeds("journalctl -b -o cat _SYSTEMD_USER_UNIT=quickshell.service | grep -q 'Configuration Loaded'", timeout=60)
        machine.wait_until_succeeds("grep -q X-Box /tmp/game.log", timeout=30)
    except Exception:
        print(machine.execute("tail -n 60 /tmp/hyprland.log; cat /tmp/hypridle.log; systemctl --failed")[1])
        raise

    def wait_lock_profile():
        machine.wait_until_succeeds("busctl get-property org.shadowblip.InputPlumber /org/shadowblip/InputPlumber/CompositeDevice0 org.shadowblip.Input.CompositeDevice ProfileName | grep -q Lock", timeout=10)

    def assert_game_gets(button):
        for _ in range(10):
            before = len(game())
            press(button)
            if len(game()) == before + 1:
                return
            time.sleep(0.5)
        raise AssertionError(f"the game does not get {button}: {game()}\n{logs()}")

    move = ["pad EV_ABS ABS_X 32000", "pad EV_ABS ABS_X 0", "pad EV_ABS ABS_Z 255", "pad EV_ABS ABS_Z 0"]

    with subtest("the app in front gets the buttons, the sticks and the triggers"):
        assert_game_gets("BTN_SOUTH")
        before = game()
        send(*move)
        assert {"axis 0", "axis 2"} <= set(game()[len(before):]), game()

    with subtest("without input the screen goes dark and locks, and on the charger the device stays awake"):
        wait_state(("dark", "locked"), 30)
        assert power_key_held()
        stays(("dark", "locked"), 25)
        assert sleeps() == 0

    with subtest("one press lights the screen, the next one unlocks, and the game gets neither"):
        before = game()
        press("BTN_WEST")
        wait_state(("lit", "locked"), 5)
        machine.screenshot("lock")
        stays(("lit", "locked"), 3)
        press("BTN_TL")
        wait_state(("lit", "unlocked"), 5)
        time.sleep(1)
        assert game() == before, game()
        assert not power_key_held()
        assert_game_gets("BTN_WEST")

    with subtest("the sticks and the triggers neither light nor unlock the screen"):
        wait_state(("dark", "locked"), 30)
        wait_lock_profile()
        before = game()
        send(*move)
        stays(("dark", "locked"), 2)
        press()
        wait_state(("lit", "locked"), 5)
        send(*move)
        stays(("lit", "locked"), 2)
        assert game() == before, game()

    with subtest("a lit lock that nobody unlocks goes dark again"):
        wait_state(("dark", "locked"), 15)
        time.sleep(2)
        press()
        wait_state(("lit", "locked"), 5)
        stays(("lit", "locked"), 5)
        wait_state(("dark", "locked"), 6)

    with subtest("a button that is held does not keep the screen lit and never unlocks it"):
        send("pad EV_KEY BTN_EAST 1")
        wait_state(("lit", "locked"), 5)
        wait_state(("dark", "locked"), 12)
        stays(("dark", "locked"), 5)
        send("pad EV_KEY BTN_EAST 0")
        wait_state(("lit", "locked"), 5)
        wait_state(("dark", "locked"), 12)

    with subtest("the power button lights the dark screen and does not start a sleep"):
        press_power()
        wait_state(("lit", "locked"), 5)
        time.sleep(2)
        assert sleeps() == 0

    with subtest("the power button on the lit lock starts a sleep"):
        press_power()
        wait_awake(1)
        assert sleeps() == 1
        wait_state(("dark", "locked"), 5)

    with subtest("the press that wakes the device lights the screen for the full time, and the next one unlocks"):
        time.sleep(9)
        stays(("dark", "locked"), 1)
        press_power()
        wait_state(("lit", "locked"), 5)
        stays(("lit", "locked"), 5)
        wait_state(("dark", "locked"), 6)
        press_power()
        wait_state(("lit", "locked"), 5)
        assert sleeps() == 1
        press("BTN_START")
        wait_state(("lit", "unlocked"), 5)

    with subtest("the power button locks before the sleep, without a wait"):
        count = sleeps()
        press_power()
        wait_awake(count + 1)
        journal = machine.succeed("journalctl -b -o short-unix | grep -E 'Suspending|Performing sleep operation' | tail -n 2").splitlines()
        assert "Suspending" in journal[0] and "Performing" in journal[1], journal
        delay = float(journal[1].split()[0]) - float(journal[0].split()[0])
        assert delay < 3, f"the sleep waited {delay} s"
        wait_state(("dark", "locked"), 5)

    with subtest("a shell that crashes while the screen is locked takes the lock back"):
        pid = machine.succeed(as_alice("systemctl --user show quickshell -p MainPID --value")).strip()
        machine.succeed(f"kill -KILL {pid}")
        assert locked()
        machine.wait_until_succeeds("test $(journalctl -b -o cat _SYSTEMD_USER_UNIT=quickshell.service | grep -c 'Configuration Loaded') -ge 2", timeout=30)
        time.sleep(2)
        press()
        wait_state(("lit", "locked"), 5)
        press()
        wait_state(("lit", "unlocked"), 5)
        machine.succeed("test $(pgrep -c -x systemd-inhibit || true) -eq 0")

    with subtest("on battery the device sleeps some time after the screen went dark"):
        count = sleeps()
        charger(False)
        press()
        wait_state(("dark", "locked"), 20)
        assert sleeps() == count
        wait_awake(count + 1)
        assert sleeps() == count + 1

    with subtest("a charger that is unplugged from the dark device lets it sleep"):
        charger(True)
        press()
        wait_state(("lit", "locked"), 5)
        press()
        wait_state(("dark", "locked"), 20)
        time.sleep(15)
        count = sleeps()
        charger(False)
        wait_awake(count + 1)

    with subtest("the Stay awake switch keeps the screen lit"):
        charger(True)
        press()
        wait_state(("lit", "locked"), 5)
        machine.succeed("systemd-run --unit=qa-awake systemd-inhibit --what=idle:sleep --mode=block ${pkgs.coreutils}/bin/sleep infinity")
        press()
        wait_state(("lit", "unlocked"), 5)
        stays(("lit", "unlocked"), 20)
  '';
}
