{ pkgs }:
let
  inherit (pkgs) lib;

  shell = ../../../home/common/config/quickshell;

  swayConfig = pkgs.writeText "sway-config" ''
    xwayland disable
    output HEADLESS-1 mode 1280x800
  '';

  environment = {
    WLR_BACKENDS = "headless";
    WLR_RENDERER = "pixman";
    WLR_LIBINPUT_NO_DEVICES = "1";
    WAYLAND_DISPLAY = "wayland-1";
    QT_QPA_PLATFORM = "wayland";
    QT_QUICK_BACKEND = "software";
    QS_DISABLE_CRASH_HANDLER = "1";
  };
in
pkgs.testers.runNixOSTest {
  name = "quickshell-prompts";
  globalTimeout = 300;

  nodes.machine = {
    users.users.alice = {
      isNormalUser = true;
      uid = 1000;
      password = "correct horse";
      extraGroups = [ "wheel" ];
    };
    services.getty.autologinUser = "alice";
    security.polkit = {
      enable = true;
      enablePkexecWrapper = true;
    };
    fonts.packages = [
      pkgs.roboto
      pkgs.material-symbols
    ];
    environment = {
      variables.WAYLAND_DISPLAY = environment.WAYLAND_DISPLAY;
      systemPackages = [
        pkgs.grim
        pkgs.sway-unwrapped
        pkgs.quickshell
        pkgs.wtype
      ];
    };

    # The shell is a user service like on a real desktop, which decides what
    # polkit takes as its session.
    systemd.user.services = {
      sway = {
        wantedBy = [ "default.target" ];
        inherit environment;
        serviceConfig = {
          ExecStart = "${lib.getExe pkgs.sway-unwrapped} --config ${swayConfig}";
          UnsetEnvironment = "WAYLAND_DISPLAY";
        };
      };
      quickshell = {
        wantedBy = [ "default.target" ];
        after = [ "sway.service" ];
        inherit environment;
        serviceConfig = {
          ExecStart = "${lib.getExe pkgs.quickshell} --no-color --path ${shell}";
          Restart = "on-failure";
          RestartSec = 1;
        };
      };
    };
  };

  testScript = ''
    import shlex

    def as_alice(command):
        return f"su - alice -c {shlex.quote('XDG_RUNTIME_DIR=/run/user/1000 ' + command)}"

    def conversations():
        return int(machine.succeed("journalctl -b | grep -c 'Starting Authorization Manager Agent Helper' || true"))

    # polkit starts a helper each time that the shell opens a prompt.
    def wait_for_prompt(before):
        retry(lambda _: conversations() > before, timeout_seconds=30)

    def ask():
        before = conversations()
        machine.succeed("rm -f /tmp/reply")
        machine.succeed(
            "systemd-run --machine=alice@ --user --unit ask-$RANDOM ${pkgs.runtimeShell} -c "
            "'/run/wrappers/bin/pkexec ${lib.getExe' pkgs.coreutils "id"} -u > /tmp/reply 2>&1; echo $? >> /tmp/reply'"
        )
        wait_for_prompt(before)

    def reply():
        machine.wait_until_succeeds("test $(wc -l < /tmp/reply) -ge 1 && tail -1 /tmp/reply | grep -E '^[0-9]+$'", timeout=30)
        return machine.succeed("cat /tmp/reply").split()

    machine.wait_until_succeeds("journalctl _UID=1000 | grep -F 'Configuration Loaded'", timeout=90)
    machine.fail("journalctl _UID=1000 | grep -F 'failed to create subject for listener'")

    with subtest("the password gives the rights"):
        ask()
        machine.succeed(as_alice("grim /tmp/prompt.png"))
        machine.copy_from_machine("/tmp/prompt.png")
        machine.succeed(as_alice("wtype -s 500 'correct horse' -s 200 -k Return -s 200"))
        assert reply() == ["0", "0"], reply()

    with subtest("a wrong password is asked again"):
        ask()
        before = conversations()
        machine.succeed(as_alice("wtype -s 500 wrong -s 200 -k Return -s 200"))
        machine.wait_until_succeeds("journalctl -b | grep -E 'polkit.*authentication failure|pam_unix.*authentication failure'", timeout=30)
        wait_for_prompt(before)
        machine.succeed(as_alice("wtype -s 500 'correct horse' -s 200 -k Return -s 200"))
        assert reply() == ["0", "0"], reply()

    with subtest("Escape gives no rights"):
        ask()
        machine.succeed(as_alice("wtype -s 500 -k Escape -s 200"))
        assert reply()[-1] == "126", reply()
  '';
}
