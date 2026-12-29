{ pkgs, self }:
let
  python = pkgs.writers.writePython3;
  libraries = [ pkgs.python3Packages.evdev ];

  # A gamepad with one slot for a vibration, like the one of the handheld. It
  # presses and releases a button all the time and writes down what its motor does.
  gamepad = python "qa-gamepad" { inherit libraries; } ''
    import select
    import time

    from evdev import AbsInfo, UInput
    from evdev import ecodes as e

    stick = AbsInfo(0, -32768, 32767, 16, 128, 0)
    device = UInput(
        {
            e.EV_KEY: [e.BTN_SOUTH, e.BTN_EAST, e.BTN_START, e.BTN_MODE],
            e.EV_ABS: [
                (e.ABS_X, stick), (e.ABS_Y, stick),
                (e.ABS_RX, stick), (e.ABS_RY, stick),
            ],
            e.EV_FF: [e.FF_RUMBLE, e.FF_PERIODIC, e.FF_SINE],
        },
        name="QA Gamepad",
        vendor=0x045E,
        product=0x02E0,
        version=1,
        bustype=e.BUS_BLUETOOTH,
        max_effects=1,
    )
    pressed = 0
    playing = 0
    strength = 0
    press_at = time.monotonic()
    with open("/tmp/motor.log", "w", buffering=1) as motor:
        while True:
            wait = max(0, press_at - time.monotonic())
            if select.select([device.fd], [], [], wait)[0]:
                for event in device.read():
                    if event.type == e.EV_UINPUT and event.code == e.UI_FF_UPLOAD:
                        upload = device.begin_upload(event.value)
                        rumble = upload.effect.u.ff_rumble_effect
                        strength = rumble.strong_magnitude
                        upload.retval = 0
                        device.end_upload(upload)
                    elif event.type == e.EV_UINPUT and event.code == e.UI_FF_ERASE:
                        erase = device.begin_erase(event.value)
                        erase.retval = 0
                        device.end_erase(erase)
                        playing = 0
                    elif event.type == e.EV_FF:
                        playing = event.value
                    else:
                        continue
                    motor.write(f"strength {strength if playing else 0}\n")
            if time.monotonic() >= press_at:
                pressed ^= 1
                device.write(e.EV_KEY, e.BTN_SOUTH, pressed)
                device.syn()
                press_at += 0.0025
  '';

  pad = ''
    from evdev import InputDevice, list_devices
    from evdev import ecodes as e


    def virtual_pad():
        for path in list_devices():
            device = InputDevice(path)
            if "X-Box" in device.name:
                return device
        raise SystemExit("no virtual gamepad")
  '';

  # Runs a command and prints the longest time in milliseconds in which the game
  # got no button until the command ended.
  buttons = python "qa-buttons" { inherit libraries; } ''
    import select
    import subprocess
    import sys
    import time

    ${pad}

    device = virtual_pad()
    command = subprocess.Popen(sys.argv[1:])
    last = time.monotonic()
    longest = 0.0
    while command.poll() is None:
        if select.select([device.fd], [], [], 0.1)[0]:
            for event in device.read():
                if event.type == e.EV_KEY and event.code == e.BTN_SOUTH:
                    now = time.monotonic()
                    longest = max(longest, now - last)
                    last = now
    longest = max(longest, time.monotonic() - last)
    print(round(longest * 1000))
    sys.exit(command.returncode)
  '';

  # Vibrates like SDL, the gamepad library of the stream client: it changes one
  # effect, and takes a new one when the change fails. A strength of 0 is its stop.
  rumble = python "qa-rumble" { inherit libraries; } ''
    import random
    import sys
    import time

    from evdev import ff
    ${pad}

    device = virtual_pad()
    effect_id = -1
    failures = 0


    def vibrate(strength):
        global effect_id, failures
        for _ in range(2):
            kind = ff.EffectType(
                ff_rumble_effect=ff.Rumble(strength, strength)
            )
            effect = ff.Effect(
                e.FF_RUMBLE, effect_id, 0, ff.Trigger(0, 0),
                ff.Replay(0xFFFF, 0), kind,
            )
            try:
                effect_id = device.upload_effect(effect)
                break
            except OSError:
                failures += 1
                effect_id = -1
        else:
            return
        device.write(e.EV_FF, effect_id, 1)


    random.seed(1)
    end = time.monotonic() + float(sys.argv[1])
    while time.monotonic() < end:
        for _ in range(random.randint(1, 6)):
            vibrate(random.randint(1, 0xFFFF))
        time.sleep(random.choice([0, 0, 0.001, 0.004, 0.02]))
    vibrate(0)
    print(failures)
  '';
in
pkgs.testers.runNixOSTest {
  name = "gamepad-rumble";

  nodes.machine = {
    services.inputplumber = {
      enable = true;
      package = pkgs.callPackage (self + /modules/hardware/retroid-pocket-6/inputplumber/package.nix) {
        libssc = pkgs.callPackage (self + /modules/hardware/retroid-pocket-6/ssc/libssc/package.nix) { };
      };
    };
    boot.kernelModules = [ "uinput" ];
    environment.etc."inputplumber/devices.d/50-qa_gamepad.yaml".text = builtins.toJSON {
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
      target_devices = [ "xbox-elite" ];
    };
    systemd.services.qa-gamepad = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = gamepad;
    };
    virtualisation = {
      cores = 4;
      memorySize = 1024;
    };
  };

  testScript = ''
    machine.wait_for_unit("inputplumber.service")
    machine.wait_until_succeeds("grep -q X-Box /proc/bus/input/devices", timeout=30)
    machine.wait_until_succeeds("test \"$(${buttons} sleep 0.5)\" -lt 200", timeout=30)

    with subtest("a game that vibrates gets each button"):
        failures, gap = machine.succeed("${buttons} ${rumble} 5").split()
        assert int(gap) < 200, f"the game got no button for {gap} ms, {failures} vibrations failed"
        assert failures == "0", f"{failures} vibrations failed"

    with subtest("the motor stops when the game stops the vibration"):
        machine.wait_until_succeeds("test \"$(tail -n 1 /tmp/motor.log)\" = 'strength 0'", timeout=5)
  '';
}
