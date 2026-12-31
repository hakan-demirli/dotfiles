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

  # The seconds in the test: on the lit lock, until the screen goes dark and
  # until the device sleeps. They keep the order of the real ones.
  lit = 3;
  dark = 5;
  sleep = 8;

  hypridleConfig = pkgs.writeText "hypridle.conf" (
    builtins.replaceStrings
      [
        "timeout = 240"
        "timeout = 600"
        "condition_retry = 30"
      ]
      [
        "timeout = ${toString dark}"
        "timeout = ${toString sleep}"
        "condition_retry = 1"
      ]
      (builtins.readFile (self + /modules/home/common/config/hypr/hypridle-console.conf))
  );

  shell = pkgs.runCommand "quickshell-config" { } ''
    cp -r ${self + /modules/home/common/config/quickshell} "$out"
    chmod -R +w "$out"
    substituteInPlace "$out/LockScreen.qml" --replace-fail "interval: 30000" "interval: ${toString (lit * 1000)}"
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
      hl.exec_cmd("until test -e /tmp/start-hypridle; do sleep 0.1; done; exec hypridle -v --config ${hypridleConfig} > /tmp/hypridle.log 2>&1")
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

  # Waits in the machine for the state of the screen, or watches that it stays.
  screen = pkgs.writeShellApplication {
    name = "qa-screen";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      export XDG_RUNTIME_DIR=/run/user/1000
      HYPRLAND_INSTANCE_SIGNATURE=$(ls "$XDG_RUNTIME_DIR/hypr")
      export HYPRLAND_INSTANCE_SIGNATURE

      state() {
        local power lock
        power=$(hyprctl -j monitors | jq -r 'if .[0].dpmsStatus then "lit" else "dark" end')
        lock=$(hyprctl -j locked | jq -r 'if .locked then "locked" else "unlocked" end')
        echo "$power $lock"
      }

      now() {
        echo "$((''${EPOCHREALTIME/./} / 1000))"
      }

      expected=$2
      end=$(($(now) + $3))
      current=$(state)
      while (($(now) < end)); do
        if [[ $1 == wait && $current == "$expected" ]]; then
          exit 0
        fi
        if [[ $1 == stays && $current != "$expected" ]]; then
          break
        fi
        sleep 0.05
        current=$(state)
      done
      if [[ $current == "$expected" ]]; then
        exit 0
      fi
      echo "the screen is $current and not $expected"
      exit 1
    '';
  };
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
        pkgs.quickshell
        screen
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
    import shlex
    import time

    LIT, DARK, SLEEP = ${toString lit}, ${toString dark}, ${toString sleep}
    MOVE = ["pad EV_ABS ABS_X 32000", "pad EV_ABS ABS_X 0", "pad EV_ABS ABS_Z 255", "pad EV_ABS ABS_Z 0"]

    def logs():
        return machine.execute("tail -n 25 /tmp/hypridle.log; journalctl -b --no-pager -o cat _SYSTEMD_USER_UNIT=quickshell.service | tail -n 25; systemd-inhibit --list")[1]

    def screen(mode, expected, seconds):
        status, output = machine.execute(f"runuser -u alice -- qa-screen {mode} '{expected}' {round(seconds * 1000)}")
        assert status == 0, f"{output}\n{logs()}"

    def becomes(expected, seconds=5.0):
        screen("wait", expected, seconds)

    def stays(expected, seconds):
        screen("stays", expected, seconds)

    def until(condition, seconds=15):
        status, _ = machine.execute(f"until {condition}; do sleep 0.1; done", timeout=seconds)
        assert status == 0, f"never true: {condition}\n{logs()}"

    def journal(text, count):
        return f"test $(journalctl -b -o cat | grep -c '{text}') -ge {count}"

    def send(*events):
        lines = " ".join(shlex.quote(event) for event in events)
        machine.succeed(f"printf '%s\\n' {lines} > /run/qa-devices")
        time.sleep(0.05 * len(events) + 0.05)

    def press(button="BTN_SOUTH"):
        send(f"pad EV_KEY {button} 1", f"pad EV_KEY {button} 0")

    def press_power():
        send("power EV_KEY KEY_POWER 1", "power EV_KEY KEY_POWER 0")

    def idles():
        return int(machine.succeed("grep -c 'Executing hyprctl dispatch' /tmp/hypridle.log || true"))

    # The screen goes dark some time after the last input, also when a press
    # lights it at that moment. So a later press waits until that is over.
    def goes_idle(before):
        until(f"awk '/Executing hyprctl dispatch/ {{ runs++; done = 0 }} /Locking with/ {{ done = 1 }} END {{ exit !(runs > {before} && done) }}' /tmp/hypridle.log")

    def lock():
        machine.succeed("loginctl lock-sessions")
        becomes("dark locked")
        until(HOLDS_GAMEPAD)

    def game():
        return [line for line in machine.succeed("cat /tmp/game.log").splitlines() if not line.startswith("#")]

    def assert_game_gets(button):
        for _ in range(20):
            before = len(game())
            press(button)
            if len(game()) == before + 1:
                return
            time.sleep(0.2)
        raise AssertionError(f"the game does not get {button}: {game()}\n{logs()}")

    def sleeps():
        return int(machine.succeed("journalctl -b -o cat | grep -c 'Performing sleep operation' || true"))

    def wakes(count):
        until(journal("System returned from sleep operation", count))
        assert sleeps() == count, f"{sleeps()} sleeps and not {count}"

    def charger(online):
        value = "on" if online else "off"
        machine.succeed(f"echo {value} > /sys/module/test_power/parameters/ac_online", f"echo {value} > /sys/module/test_power/parameters/usb_online")

    HOLDS_POWER_KEY = "systemd-inhibit --list --no-legend | grep -q handle-power-key"
    HOLDS_GAMEPAD = "busctl get-property org.shadowblip.InputPlumber /org/shadowblip/InputPlumber/CompositeDevice0 org.shadowblip.Input.CompositeDevice ProfileName | grep -q Lock"
    LOADED = "test $(journalctl -b -o cat _SYSTEMD_USER_UNIT=quickshell.service | grep -c 'Configuration Loaded') -ge"

    machine.succeed("modprobe test_power", "echo freezer > /sys/power/pm_test", "echo 1 > /sys/module/suspend/parameters/pm_test_delay")
    charger(True)
    try:
        until(f"{LOADED} 1", 90)
        until("grep -q X-Box /tmp/game.log", 30)
    except AssertionError:
        print(machine.execute("tail -n 60 /tmp/hyprland.log; systemctl --failed")[1])
        raise

    with subtest("the app in front gets the buttons, the sticks and the triggers"):
        assert_game_gets("BTN_SOUTH")
        before = game()
        send(*MOVE)
        assert {"axis 0", "axis 2"} <= set(game()[len(before):]), game()

    with subtest("without input the screen goes dark and locks, and on the charger the device stays awake"):
        machine.succeed("touch /tmp/start-hypridle")
        becomes("dark locked", DARK + 5)
        until(HOLDS_POWER_KEY)
        stays("dark locked", SLEEP - DARK + 1.5)
        assert sleeps() == 0

    with subtest("a charger that is unplugged from the dark device lets it sleep"):
        charger(False)
        wakes(1)
        charger(True)

    with subtest("the press that wakes the device lights the screen for the full time"):
        stays("dark locked", 0.5)
        press_power()
        becomes("lit locked")
        stays("lit locked", LIT - 1.5)
        becomes("dark locked")

    with subtest("the power button lights the dark screen and does not start a sleep"):
        press_power()
        becomes("lit locked")
        time.sleep(0.5)
        assert sleeps() == 1
        press()
        becomes("lit unlocked")

    with subtest("one press lights the screen, the next one unlocks, and the game gets neither"):
        lock()
        before = game()
        press("BTN_WEST")
        becomes("lit locked")
        machine.screenshot("lock")
        press("BTN_TL")
        becomes("lit unlocked")
        time.sleep(0.5)
        assert game() == before, game()
        until(f"! {HOLDS_POWER_KEY}")
        assert_game_gets("BTN_WEST")

    with subtest("the sticks and the triggers neither light nor unlock the screen"):
        lock()
        before = game()
        send(*MOVE)
        stays("dark locked", 0.5)
        press()
        becomes("lit locked")
        send(*MOVE)
        stays("lit locked", 0.5)
        assert game() == before, game()

    with subtest("a lit lock that nobody unlocks goes dark again"):
        becomes("dark locked", LIT + 2)

    with subtest("a button that is held does not keep the screen lit and never unlocks it"):
        before = idles()
        send("pad EV_KEY BTN_EAST 1")
        becomes("lit locked")
        becomes("dark locked", LIT + 2)
        goes_idle(before)
        stays("dark locked", 1)
        send("pad EV_KEY BTN_EAST 0")
        becomes("lit locked")

    with subtest("the power button on the lit lock starts a sleep"):
        press_power()
        wakes(2)
        becomes("dark locked")

    with subtest("after a sleep the second press unlocks"):
        press_power()
        becomes("lit locked")
        press("BTN_START")
        becomes("lit unlocked")
        assert sleeps() == 2

    with subtest("the power button locks before the sleep, without a wait"):
        press_power()
        wakes(3)
        becomes("dark locked")
        entries = machine.succeed("journalctl -b -o short-unix | grep -E 'Suspending|Performing sleep operation' | tail -n 2").splitlines()
        assert "Suspending" in entries[0] and "Performing" in entries[1], entries
        delay = float(entries[1].split()[0]) - float(entries[0].split()[0])
        assert delay < 3, f"the sleep waited {delay} s"

    with subtest("a shell that crashes while the screen is locked takes the lock back"):
        before = idles()
        press_power()
        becomes("lit locked")
        goes_idle(before)
        becomes("dark locked")
        machine.succeed("systemctl --user --machine=alice@ kill --kill-whom=main --signal=KILL quickshell.service")
        stays("dark locked", 0.2)
        until(f"{LOADED} 2")
        until(HOLDS_POWER_KEY)
        until(HOLDS_GAMEPAD)
        press()
        becomes("lit locked")
        press()
        becomes("lit unlocked")
        until("! ps -C systemd-inhibit > /dev/null")

    with subtest("on battery the device sleeps some time after the screen went dark"):
        charger(False)
        becomes("dark locked", DARK + 5)
        assert sleeps() == 3
        wakes(4)
        charger(True)

    with subtest("the Stay awake switch keeps the screen lit"):
        press()
        becomes("lit locked")
        machine.succeed("systemd-run --unit=qa-awake systemd-inhibit --what=idle:sleep --mode=block ${pkgs.coreutils}/bin/sleep infinity")
        press()
        becomes("lit unlocked")
        stays("lit unlocked", DARK + 1.5)
  '';
}
