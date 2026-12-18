{ pkgs, self }:
let
  metafile = import (self + /modules/home/common/pkgs/nix/pegasus-metafile.nix) {
    inherit (pkgs) lib bash;
  };
  metadata = pkgs.writeText "games.metadata.pegasus.txt" (metafile "/home/alice/Desktop/Games");
in
pkgs.testers.runNixOSTest {
  name = "pegasus-library";

  nodes.machine = {
    users.users.alice.isNormalUser = true;
    environment.systemPackages = [ pkgs.pegasus-frontend ];
  };

  testScript = ''
    import shlex

    def as_alice(command):
        return f"su - alice -c {shlex.quote(command)}"

    games = "/home/alice/Desktop/Games"
    titles = ["Hollow Knight", "Celeste", "Old (DVD) Game"]
    decoys = [
        "Hollow Knight/support/Hollow Knight.sh",
        "Celeste/start.sh",
        "Celeste/uninstall-celeste.sh",
        "notes/readme.sh",
        "loose.sh",
    ]

    machine.wait_for_unit("multi-user.target")

    with subtest("only <Title>/<Title>.sh in the library is a game"):
        files = [f"{title}/{title}.sh" for title in titles] + decoys
        setup = ["mkdir -p ~/.config/pegasus-frontend/metafiles"]
        setup += [f"install -D /dev/null {shlex.quote(f'{games}/{path}')}" for path in files]
        setup.append("cp ${metadata} ~/.config/pegasus-frontend/metafiles/games.metadata.pegasus.txt")
        machine.succeed(as_alice(" && ".join(setup)))
        machine.succeed(
            as_alice(
                "export XDG_RUNTIME_DIR=$(mktemp -d) QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software; "
                "setsid pegasus-fe > /tmp/pegasus.log 2>&1 < /dev/null & echo $! > /tmp/pegasus.pid"
            )
        )
        machine.wait_until_succeeds("grep -q 'games found' /tmp/pegasus.log", timeout=120)
        machine.succeed("kill -KILL $(cat /tmp/pegasus.pid)")
        output = machine.succeed("cat /tmp/pegasus.log")
        assert "[i] 3 games found" in output, output
  '';
}
