{ pkgs, self }:
let
  gamePause = pkgs.runCommand "game-pause" { } ''
    install -D -m 0755 ${self + /modules/home/common/pkgs/bin/game_pause.py} "$out/bin/game_pause.py"
  '';
  mockHyprctl = pkgs.writeShellScriptBin "hyprctl" ''
    mock=/tmp/mock
    case "$*" in
      "-j activewindow") cat "$mock/activewindow.json" 2> /dev/null || echo '{}' ;;
      "-j clients") cat "$mock/clients.json" 2> /dev/null || echo '[]' ;;
      "-j instances") printf '[{"instance":"qa","pid":%s}]\n' "$(cat "$mock/compositor.pid")" ;;
      *)
        echo "unexpected hyprctl $*" >&2
        exit 1
        ;;
    esac
  '';
  mockNotify = pkgs.writeShellScriptBin "notify-send" ''
    printf '%s\n' "$*" >> /tmp/mock/notifications
  '';
  game = pkgs.writeShellScriptBin "qa-game" ''
    echo $$ > "$1"
    sleep 1000 &
    sleep 1000 &
    (sleep 1000 & echo $! > "$1.helper")
    wait
  '';
  forker = pkgs.writeShellScriptBin "qa-forker" ''
    echo $$ > "$1"
    sh -c 'while :; do sleep 0.01 & wait; done' &
    sh -c 'while :; do sh -c "sleep 0.02" & wait; done' &
    wait
  '';
  terminal = pkgs.writeShellScriptBin "qa-terminal" ''
    echo $$ > "$1"
    qa-game "$2" &
    wait
  '';
in
pkgs.testers.runNixOSTest {
  name = "game-pause";

  nodes.machine = {
    users.users.alice = {
      isNormalUser = true;
      uid = 1000;
    };
    security.pam.services.su.startSession = true;
    environment.systemPackages = [
      gamePause
      mockHyprctl
      mockNotify
      game
      forker
      terminal
      pkgs.python3
    ];
    virtualisation.memorySize = 1024;
  };

  testScript = ''
    import json
    import shlex

    ENV = "export XDG_RUNTIME_DIR=/run/user/1000 HYPRLAND_INSTANCE_SIGNATURE=qa; "

    def as_alice(command):
        return f"su - alice -c {shlex.quote(ENV + command)}"

    def detach(command):
        machine.succeed(as_alice(f"setsid {command} > /dev/null 2>&1 < /dev/null &"))

    def read_pid(path):
        machine.wait_until_succeeds(f"test -s {path}")
        return int(machine.succeed(f"cat {path}").strip())

    def game_pause(command):
        return machine.succeed(as_alice(f"game_pause.py {command}"))

    def status():
        return json.loads(game_pause("status"))

    def cgroup(pid):
        return machine.succeed(f"cut -d: -f3 /proc/{pid}/cgroup").strip()

    def frozen(pid):
        events = machine.succeed(f"cat /sys/fs/cgroup{cgroup(pid)}/cgroup.events")
        return "frozen 1" in events

    def stopped(pid):
        return machine.succeed(f"cut -d' ' -f3 /proc/{pid}/stat").strip() == "T"

    def tree(pid):
        output = machine.succeed(
            f"pids={pid}; all={pid}; while [ -n \"$pids\" ]; do "
            "pids=$(for p in $pids; do cat /proc/$p/task/*/children 2> /dev/null; done); "
            "all=\"$all $pids\"; done; "
            "for p in $all; do state=$(cut -d' ' -f3 /proc/$p/stat 2> /dev/null) "
            "&& [ \"$state\" != Z ] && echo $p; done; true"
        )
        return {int(p) for p in output.split()}

    def focus(pid, others=()):
        window = {"address": "0xgame", "pid": pid, "title": "Game"}
        clients = [window] + [
            {"address": f"0xother{index}", "pid": other} for index, other in enumerate(others)
        ]
        machine.succeed(
            f"echo {shlex.quote(json.dumps(window))} > /tmp/mock/activewindow.json",
            f"echo {shlex.quote(json.dumps(clients))} > /tmp/mock/clients.json",
        )

    def assert_frozen(pids, expected):
        for pid in pids:
            assert frozen(pid) == expected, f"process {pid}: frozen is not {expected}"
            assert not stopped(pid), f"process {pid} got SIGSTOP"

    machine.wait_for_unit("multi-user.target")
    machine.succeed(
        "install -d -m 0777 /tmp/mock",
        "echo 1 > /tmp/mock/compositor.pid",
        "loginctl enable-linger alice",
    )
    machine.wait_for_unit("user@1000.service")

    with subtest("nothing to pause without a focused window"):
        game_pause("toggle")
        assert status() == {"paused": False}
        machine.succeed("grep -q 'Nothing to pause' /tmp/mock/notifications")

    with subtest("an app in its own scope freezes as a whole, with its helpers"):
        detach("systemd-run --user --scope --unit=app-qa-game.scope qa-game /tmp/mock/app.pid")
        app = read_pid("/tmp/mock/app.pid")
        helper = read_pid("/tmp/mock/app.pid.helper")
        detach("qa-terminal /tmp/mock/other.pid /tmp/mock/other-game.pid")
        other = read_pid("/tmp/mock/other.pid")
        read_pid("/tmp/mock/other-game.pid")
        members = tree(app) | {helper}
        assert helper not in tree(app)
        focus(app, [other])

        game_pause("toggle")
        assert status()["unit"] == "app-qa-game.scope", status()
        assert_frozen(members, True)
        assert_frozen(tree(other), False)

        game_pause("toggle")
        assert status() == {"paused": False}
        assert_frozen(members, False)
        machine.succeed("grep -q 'Resumed Game' /tmp/mock/notifications")

    with subtest("a window in the login session is adopted with its process tree"):
        detach("qa-game /tmp/mock/session.pid")
        session = read_pid("/tmp/mock/session.pid")
        orphan = read_pid("/tmp/mock/session.pid.helper")
        assert "/session-" in cgroup(session), cgroup(session)
        members = tree(session)
        focus(session, [other])

        game_pause("pause")
        unit = status()["unit"]
        assert unit.startswith("app-gamepause-"), unit
        for pid in members:
            assert cgroup(pid).endswith(f"/app.slice/{unit}"), cgroup(pid)
        assert_frozen(members, True)
        assert_frozen({orphan} | tree(other), False)

        game_pause("resume")
        assert_frozen(members, False)
        game_pause("pause")
        assert status()["unit"] == unit, "the adopted scope was not reused"
        game_pause("resume")

    with subtest("a game that shares a unit with its terminal is split off"):
        detach(
            "systemd-run --user --scope --unit=app-qa-term.scope "
            "qa-terminal /tmp/mock/term.pid /tmp/mock/term-game.pid"
        )
        term = read_pid("/tmp/mock/term.pid")
        term_game = read_pid("/tmp/mock/term-game.pid")
        focus(term_game, [term])

        game_pause("toggle")
        unit = status()["unit"]
        assert unit.startswith("app-gamepause-"), unit
        assert_frozen(tree(term_game), True)
        assert frozen(term) is False
        assert cgroup(term).endswith("/app-qa-term.scope"), cgroup(term)
        game_pause("toggle")
        assert_frozen(tree(term_game), False)

    with subtest("a process tree that keeps forking freezes completely"):
        detach("qa-forker /tmp/mock/forker.pid")
        forking = read_pid("/tmp/mock/forker.pid")
        focus(forking, [other])

        game_pause("pause")
        unit = status()["unit"]
        frozen_tree = tree(forking)
        assert len(frozen_tree) >= 3, frozen_tree
        for pid in frozen_tree:
            assert cgroup(pid).endswith(f"/app.slice/{unit}"), (pid, cgroup(pid))
        assert_frozen(frozen_tree, True)
        machine.sleep(1)
        assert tree(forking) == frozen_tree, "the frozen tree changed"

        game_pause("resume")
        assert frozen(forking) is False
        machine.wait_until_succeeds(
            f"test \"$(cat /proc/{forking}/task/*/children | wc -w)\" -ge 2"
        )

    with subtest("a paused app stays paused across a system sleep"):
        focus(app, [other])
        game_pause("pause")
        machine.succeed("systemctl freeze user.slice")
        assert_frozen({app, other}, True)
        machine.succeed("systemctl thaw user.slice")
        assert_frozen({app}, True)
        assert_frozen({other}, False)
        assert status()["unit"] == "app-qa-game.scope", status()
        game_pause("resume")
        assert_frozen({app}, False)

    with subtest("two presses at the same time pause and resume"):
        machine.succeed(as_alice("game_pause.py toggle & game_pause.py toggle & wait"))
        assert status() == {"paused": False}
        assert_frozen({app}, False)

    with subtest("the pause ends when the frozen app dies"):
        game_pause("pause")
        assert_frozen({app}, True)
        machine.succeed(
            "kill -KILL $(cat /sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/app.slice/app-qa-game.scope/cgroup.procs)"
        )
        machine.wait_until_fails(as_alice("systemctl --user is-active --quiet app-qa-game.scope"))
        assert status() == {"paused": False}
        machine.succeed("! test -e /run/user/1000/game-pause/state.json")
  '';
}
