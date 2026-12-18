{ pkgs, self }:
let
  fakePower = pkgs.writeShellScript "fake-power-supply" ''
    set -euo pipefail
    mount -t tmpfs power-supply /sys/class/power_supply
    mkdir -p /sys/class/power_supply/BAT0 /sys/class/power_supply/AC
    echo Battery > /sys/class/power_supply/BAT0/type
    echo Mains > /sys/class/power_supply/AC/type
  '';

  fakeQcomStats = pkgs.writeShellScript "fake-qcom-stats" ''
    set -euo pipefail
    mount -t tmpfs qcom-stats /sys/kernel/debug
    mkdir /sys/kernel/debug/qcom_stats
    for state in aosd cxsd adsp; do
      printf 'Count: 4\nLast Entered At: 0\nLast Exited At: 0\nAccumulated Duration: 1000\n' \
        > "/sys/kernel/debug/qcom_stats/$state"
    done
    printf 'DDR LPM Stat Name:0x1\tcount:1\tDuration (ticks):1\n' > /sys/kernel/debug/qcom_stats/ddr_stats
  '';
in
pkgs.testers.runNixOSTest {
  name = "sleep-report";

  nodes.machine = {
    imports = [ (self + /modules/services/sleep-report.nix) ];
    environment.systemPackages = [ pkgs.jq ];
  };

  testScript = ''
    import json

    state = "/run/sleep-report/state.json"
    hook = "/etc/systemd/system-sleep/sleep-report"

    def battery(capacity, energy, online=0):
        machine.succeed(
            f"echo {capacity} > /sys/class/power_supply/BAT0/capacity",
            f"echo {energy} > /sys/class/power_supply/BAT0/energy_now",
            f"echo {online} > /sys/class/power_supply/AC/online",
        )

    def reports():
        output = machine.succeed("journalctl -t sleep-report -o json --no-pager")
        return [json.loads(line) for line in output.splitlines() if line.strip()]

    def manual_sleep(hours, between=lambda: None):
        count = len(reports())
        machine.succeed(f"{hook} pre suspend")
        machine.succeed(f"jq '.boottime -= {hours * 3600}' {state} > {state}.new && mv {state}.new {state}")
        between()
        machine.succeed(f"{hook} post suspend")
        machine.wait_until_succeeds(f"test $(journalctl -t sleep-report -o cat --no-pager | wc -l) -gt {count}")
        machine.succeed(f"test ! -e {state}")
        return reports()[-1]

    machine.wait_for_unit("multi-user.target")
    machine.succeed("${fakePower}")
    battery(80, 40000000)

    with subtest("a suspend runs the hook and records a successful sleep"):
        machine.succeed("echo freezer > /sys/power/pm_test")
        machine.succeed("systemctl suspend")
        machine.wait_until_succeeds("journalctl -t sleep-report -o cat --no-pager | grep -q 'suspend: asleep'")
        machine.succeed("echo none > /sys/power/pm_test")
        entry = reports()[-1]
        assert entry["SLEEP_ACTION"] == "suspend", entry
        assert entry["SLEEP_RESULT"] == "ok", entry
        assert entry["SLEEP_EXTERNAL_POWER"] == "no", entry
        assert entry["SLEEP_BATTERY_BEFORE_PERCENT"] == "80", entry
        assert entry["PRIORITY"] == "6", entry

    with subtest("the drain is measured over the time asleep"):
        entry = manual_sleep(1, lambda: battery(79, 39000000))
        assert entry["SLEEP_SECONDS"] == "3600", entry
        assert entry["SLEEP_BATTERY_AFTER_PERCENT"] == "79", entry
        assert entry["SLEEP_BATTERY_PERCENT_PER_HOUR"] == "1.00", entry
        assert entry["SLEEP_BATTERY_MILLIWATTS"] == "1000", entry
        assert "1.00 %/h, 1000 mW" in entry["MESSAGE"], entry

    with subtest("there is no drain rate on external power"):
        entry = manual_sleep(1, lambda: battery(80, 40000000, online=1))
        assert entry["SLEEP_EXTERNAL_POWER"] == "yes", entry
        assert "SLEEP_BATTERY_PERCENT_PER_HOUR" not in entry, entry
        assert "on external power" in entry["MESSAGE"], entry
        battery(80, 40000000)

    machine.succeed("${fakeQcomStats}")

    with subtest("a Qualcomm sleep that collapsed CX counts as deep"):
        def deeper():
            machine.succeed(
                "printf 'Count: 5\\nLast Entered At: 0\\nLast Exited At: 0\\nAccumulated Duration: %d\\n' "
                "$((1000 + 19200000 * 3000)) > /sys/kernel/debug/qcom_stats/cxsd"
            )
        entry = manual_sleep(1, deeper)
        assert entry["SLEEP_DEEP"] == "reached", entry
        assert entry["SLEEP_DEEP_SECONDS"] == "3000", entry
        assert entry["SLEEP_QCOM_CXSD_COUNT"] == "1", entry
        assert entry["SLEEP_QCOM_AOSD_COUNT"] == "0", entry
        assert "SLEEP_QCOM_DDR_STATS_COUNT" not in entry, entry
        assert entry["PRIORITY"] == "6", entry

    with subtest("a long Qualcomm sleep without CX collapse is a warning"):
        entry = manual_sleep(1)
        assert entry["SLEEP_DEEP"] == "missed", entry
        assert entry["PRIORITY"] == "4", entry
  '';
}
