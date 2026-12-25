{ pkgs, self }:
let
  fakeSysfs = pkgs.writeShellScript "fake-rp6-sysfs" ''
    set -euo pipefail

    mount -t tmpfs sysfs-class /sys/class
    mount -t tmpfs sysfs-cpu /sys/devices/system/cpu

    trip() {
      local zone=$1 index=$2 type=$3 temp=$4
      printf '%s\n' "$type" > "$zone/trip_point_''${index}_type"
      printf '%s\n' "$temp" > "$zone/trip_point_''${index}_temp"
    }

    bind() {
      local zone=$1 cdev=$2 device=$3 index=$4
      ln -s "../$device" "$zone/cdev$cdev"
      printf '%s\n' "$index" > "$zone/cdev''${cdev}_trip_point"
    }

    thermal=/sys/class/thermal
    mkdir -p "$thermal/cooling_device0" "$thermal/cooling_device1"
    echo pwm-fan > "$thermal/cooling_device0/type"
    echo cpufreq-cpu0 > "$thermal/cooling_device1/type"

    zone="$thermal/thermal_zone0"
    mkdir -p "$zone"
    echo cpu0-thermal > "$zone/type"
    echo 45000 > "$zone/temp"
    for index in 0 1 2 3 4 5 6 7; do
      trip "$zone" "$index" active "$((50000 + index * 5000))"
      bind "$zone" "$index" cooling_device0 "$index"
    done
    trip "$zone" 8 passive 90000
    bind "$zone" 8 cooling_device1 8
    trip "$zone" 9 critical 110000

    zone="$thermal/thermal_zone1"
    mkdir -p "$zone"
    echo gpuss-0-thermal > "$zone/type"
    echo 52000 > "$zone/temp"
    trip "$zone" 0 active 60000
    trip "$zone" 1 active 70000
    trip "$zone" 2 critical 95000
    bind "$zone" 0 cooling_device0 0
    bind "$zone" 1 cooling_device0 1

    policy=/sys/devices/system/cpu/cpufreq/policy0
    mkdir -p "$policy"
    echo 300000 600000 1200000 2400000 > "$policy/scaling_available_frequencies"
    echo 0 1 2 > "$policy/related_cpus"
    echo 2400000 > "$policy/scaling_max_freq"
    echo 2400000 > "$policy/cpuinfo_max_freq"

    gpu=/sys/class/devfreq/3d00000.gpu
    mkdir -p "$gpu"
    echo 220000000 680000000 900000000 > "$gpu/available_frequencies"
    echo 900000000 > "$gpu/max_freq"

    battery=/sys/class/power_supply/qcom-battmgr-bat
    mkdir -p "$battery"
    echo Battery > "$battery/type"
    echo 100 > "$battery/charge_control_end_threshold"

    for led in joystick-left-1 joystick-right-1; do
      led=/sys/class/leds/rgb:$led
      mkdir -p "$led"
      echo 255 > "$led/max_brightness"
      echo 0 > "$led/brightness"
      echo 255 255 255 > "$led/multi_intensity"
    done
    chmod -R a+rX /sys/class /sys/devices/system/cpu
  '';
in
pkgs.testers.runNixOSTest {
  name = "rp6-power-profile";

  nodes.machine = {
    imports = [ (self + /modules/hardware/retroid-pocket-6/power-profile.nix) ];
    users.users.alice = {
      isNormalUser = true;
      extraGroups = [ "wheel" ];
    };
  };

  testScript = ''
    import json
    import re

    thermal = "/sys/class/thermal"
    battery = "/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold"

    def as_alice(command):
        return f"su - alice -c '{command}'"

    def trips(zone, indexes):
        return [int(machine.succeed(f"cat {thermal}/{zone}/trip_point_{i}_temp")) for i in indexes]

    def stock():
        return trips("thermal_zone0", range(8)), trips("thermal_zone1", range(2))

    def read(path):
        return machine.succeed(f"cat {path}").strip()

    def fan_mode():
        status = machine.succeed("power-profile status")
        match = re.search(r"^Fan mode *: (.*)$", status, re.MULTILINE)
        assert match, status
        return match.group(1)

    def board():
        return json.loads(machine.succeed("power-profile json"))["board"]

    def leds():
        return board()["leds"]

    def clocks():
        return {clock["name"]: clock for clock in board()["clocks"]}

    machine.wait_for_unit("multi-user.target")
    machine.succeed("${fakeSysfs}")
    cpu_stock, gpu_stock = stock()

    with subtest("before the first profile, the profile is stock"):
        assert json.loads(machine.succeed("power-profile json"))["profile"] == "stock"
        assert fan_mode() == "auto", fan_mode()

    with subtest("silent caps at 50% and keeps the fan off until 5 C below a hot or critical trip"):
        machine.succeed(as_alice("power-profile silent"))
        assert read("/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq") == "1200000"
        assert read("/sys/class/devfreq/3d00000.gpu/max_freq") == "220000000"
        assert trips("thermal_zone0", range(8)) == [105000] * 8
        assert trips("thermal_zone1", range(2)) == [90000] * 2
        assert trips("thermal_zone0", [8, 9]) == [90000, 110000]
        status = json.loads(machine.succeed("power-profile json"))
        assert status["profile"] == "silent" and status["temperature"] == 52, status
        assert fan_mode() == "off", fan_mode()
        assert "Hottest zone         : 52 C (gpuss-0-thermal)" in machine.succeed("power-profile status")

    with subtest("turbo runs the fan at full speed"):
        machine.succeed(as_alice("power-profile turbo"))
        assert read("/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq") == "2400000"
        assert trips("thermal_zone0", range(8)) == [0] * 8
        assert trips("thermal_zone1", range(2)) == [0] * 2
        assert fan_mode() == "max", fan_mode()

    with subtest("balanced restores the stock trips"):
        machine.succeed(as_alice("power-profile balanced"))
        assert stock() == (cpu_stock, gpu_stock)
        assert fan_mode() == "auto", fan_mode()

    with subtest("silent changes nothing when a fan trip has no hot or critical trip above it"):
        machine.succeed(
            f"mkdir {thermal}/thermal_zone2",
            f"echo 100000 > {thermal}/thermal_zone2/trip_point_0_temp",
            f"echo active > {thermal}/thermal_zone2/trip_point_0_type",
            f"ln -s ../cooling_device0 {thermal}/thermal_zone2/cdev0",
            f"echo 0 > {thermal}/thermal_zone2/cdev0_trip_point",
            "rm /run/power-profile/fan-trips",
        )
        output = machine.fail(as_alice("power-profile silent 2>&1"))
        assert "thermal_zone2 trip 0" in output, output
        machine.succeed("journalctl -t power-profile --no-pager | grep -F 'silent: thermal_zone2 trip 0'")
        assert read("/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq") == "1200000"
        assert stock() == (cpu_stock, gpu_stock)
        assert trips("thermal_zone2", [0]) == [100000]
        assert json.loads(machine.succeed("power-profile json"))["profile"] == "balanced"
        machine.succeed(as_alice("power-profile turbo"))
        assert trips("thermal_zone2", [0]) == [0]

    with subtest("the joystick LEDs take a colour and a brightness, without a password"):
        led = "/sys/class/leds/rgb:joystick-left-1"
        machine.succeed(as_alice("power-profile leds bd93f9 40"))
        assert read(f"{led}/multi_intensity") == "189 147 249"
        assert read(f"{led}/brightness") == "102"
        assert leds() == {"color": "bd93f9", "brightness": 40}, leds()
        machine.succeed(as_alice("power-profile leds off"))
        assert leds() == {"color": "bd93f9", "brightness": 0}, leds()
        machine.succeed(as_alice("power-profile leds ff0000"))
        assert leds() == {"color": "ff0000", "brightness": 100}, leds()

    with subtest("each clock takes a cap at one of its frequencies, without a password"):
        cpu = "/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq"
        gpu = "/sys/class/devfreq/3d00000.gpu/max_freq"
        assert clocks() == {
            "policy0": {
                "name": "policy0",
                "label": "CPU 0-2",
                "frequencies": [300000, 600000, 1200000, 2400000],
                "limit": 2400000,
                "default": 2400000,
            },
            "gpu": {
                "name": "gpu",
                "label": "GPU",
                "frequencies": [220000, 680000, 900000],
                "limit": 900000,
                "default": 900000,
            },
        }, clocks()
        machine.succeed(as_alice("power-profile clocks policy0 600000"))
        machine.succeed(as_alice("power-profile clocks gpu 220000"))
        assert read(cpu) == "600000"
        assert read(gpu) == "220000000"
        assert clocks()["policy0"]["limit"] == 600000, clocks()
        assert clocks()["gpu"]["limit"] == 220000, clocks()
        for arguments in ["policy0 700000", "policy9 600000", "gpu", "policy0", "policy0 600000 600000", "../policy0 600000", "default 1", "policy0 -1", ""]:
            machine.fail(as_alice(f"power-profile clocks {arguments}"))
        assert read(cpu) == "600000"
        assert read(gpu) == "220000000"

    with subtest("the default cap of a clock is the cap of the last profile"):
        machine.succeed(as_alice("power-profile balanced"))
        assert read(cpu) == "1200000"
        assert clocks()["policy0"]["default"] == 1200000, clocks()
        machine.succeed(as_alice("power-profile clocks policy0 2400000"))
        assert clocks()["policy0"]["limit"] == 2400000, clocks()
        machine.succeed(as_alice("power-profile clocks default"))
        assert read(cpu) == "1200000"
        assert read(gpu) == "220000000"
        machine.succeed(as_alice("power-profile turbo"))
        machine.succeed(as_alice("power-profile clocks policy0 300000"))
        machine.succeed(as_alice("power-profile clocks default"))
        assert read(cpu) == "2400000"
        assert read(gpu) == "900000000"

    with subtest("the charge limit accepts 55 to 100 and off, without a password"):
        commands = json.loads(machine.succeed("power-profile json"))["commands"]
        assert commands == ["leds", "clocks", "charge-limit"], commands
        machine.succeed(as_alice("power-profile charge-limit 80"))
        assert read(battery) == "80"
        for value in ["54", "101", "8O", ""]:
            machine.fail(as_alice(f"power-profile charge-limit {value}"))
            assert read(battery) == "80"
        machine.succeed(as_alice("power-profile charge-limit off"))
        assert read(battery) == "100"
        machine.succeed(as_alice("power-profile charge-limit 55"))
        assert read(battery) == "55"

    with subtest("a battery without a charge limit offers none"):
        threshold = "/sys/class/power_supply/qcom-battmgr-bat/charge_control_end_threshold"
        machine.succeed(f"mv {threshold} /tmp/threshold")
        commands = json.loads(machine.succeed("power-profile json"))["commands"]
        assert commands == ["leds", "clocks"], commands
        machine.fail(as_alice("power-profile charge-limit 80"))
        machine.succeed(f"mv /tmp/threshold {threshold}")
        assert "Charge limit         : 55% (qcom-battmgr-bat)" in machine.succeed("power-profile status")

    with subtest("board commands reject extra arguments"):
        for arguments in ["ffffff 000000", "ffffff 101", "ffffff 50 50", "off 50"]:
            machine.fail(as_alice(f"power-profile leds {arguments}"))
        assert leds() == {"color": "ff0000", "brightness": 100}, leds()
        machine.fail(as_alice("power-profile charge-limit 80 90"))
        assert read(battery) == "55"
  '';
}
