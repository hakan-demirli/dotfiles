{
  pkgs,
  self,
  inputs,
}:
let
  username = "alice";
  guest = "bob";
  home = "/home/${username}";
  source = "${home}/fleet-flake";
  planned = "0000000000000000000000000000000000000001";
  running = "0000000000000000000000000000000000000002";
  newer = "0000000000000000000000000000000000000003";

  mkGeneration =
    revision:
    (inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      extraSpecialArgs = {
        facts.id = "machine";
        inputs.self.lib.intent.deployPlan = {
          controller = null;
          hosts = { };
        };
      };
      modules = [
        (self + /modules/home/common/modules/fleet-home-upgrade.nix)
        (
          { lib, ... }:
          {
            home = {
              inherit username;
              homeDirectory = home;
              stateVersion = "26.11";
              file.".fleet-generation".text = revision;
              activation.recordCompletion = lib.hm.dag.entryAfter [ "reloadSystemd" ] ''
                printf '%s\n' ${lib.escapeShellArg revision} > "$HOME/.fleet-completed"
              '';
            };
            systemd.user.services.fleet-home-upgrade.Service.Environment = [
              "FLEET_HOME_GENERATION=${revision}"
            ];
            fleetHomeUpgrade = {
              inherit revision;
              planUrl = "http://127.0.0.1:8000/plan.json";
              flake = "path:${source}";
              configuration = "${username}@machine";
            };
          }
        )
      ];
    }).activationPackage;

  base = mkGeneration planned;
  target = mkGeneration running;
  ahead = mkGeneration newer;
  local = mkGeneration "${running}-dirty";
in
pkgs.testers.runNixOSTest {
  name = "fleet-home-upgrade";

  nodes.machine =
    { lib, ... }:
    {
      imports = [ (self + /modules/system/fleet-home-upgrade.nix) ];
      users.users = {
        ${username} = {
          isNormalUser = true;
          uid = 1000;
          linger = true;
        };
        ${guest}.isNormalUser = true;
      };
      system = {
        configurationRevision = running;
        extraDependencies = [
          base
          target
          ahead
          local
        ];
      };
      nix.settings = {
        experimental-features = [
          "nix-command"
          "flakes"
        ];
        flake-registry = "";
        sandbox = false;
        substituters = lib.mkForce [ ];
      };
      systemd.services = {
        fleet-upgrade.serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.coreutils}/bin/true";
        };
        plan-server = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 8000 --bind 127.0.0.1 --directory /srv";
        };
      };
      systemd.tmpfiles.rules = [ "d /srv 0755 root root -" ];
      virtualisation.memorySize = 2048;
    };

  testScript = ''
    import json

    def as_user(command):
        return machine.succeed(f"su - ${username} -c 'XDG_RUNTIME_DIR=/run/user/1000 {command}'")

    def generation():
        return as_user("cat ~/.fleet-generation").strip()

    def completed():
        return as_user("cat ~/.fleet-completed").strip()

    def upgrade(expected, outcome="success"):
        machine.execute("su - ${username} -c 'XDG_RUNTIME_DIR=/run/user/1000 systemctl --user start fleet-home-upgrade.service'")
        log = as_user("journalctl --user -u fleet-home-upgrade.service -o cat")
        run = log.rsplit("Starting ", 1)[-1]
        result = as_user("systemctl --user show --property=Result --value fleet-home-upgrade.service").strip()
        assert result == outcome, f"fleet-home-upgrade.service result={result}\n{log}"
        assert f"fleet-home-upgrade: {expected}" in run, log

    machine.wait_for_unit("user@1000.service")
    machine.wait_for_unit("plan-server.service")
    machine.wait_for_open_port(8000)

    flake = """
    {
      outputs = { self }: {
        homeConfigurations."${username}@machine".activationPackage = derivation {
          name = "home-manager-generation";
          system = "${pkgs.stdenv.hostPlatform.system}";
          builder = "/bin/sh";
          args = [ "-c" "${pkgs.coreutils}/bin/ln -s ${target} $out; true" ];
        };
      };
    }
    """
    machine.succeed(
        "install -d -o ${username} -g users ${source}",
        f"cat > ${source}/flake.nix <<'EOF'\n{flake}\nEOF",
    )
    machine.succeed(
        "cat > /srv/plan.json <<'EOF'\n"
        + json.dumps({"history": ["${newer}", "${running}", "${planned}"], "hosts": {}})
        + "\nEOF"
    )

    with subtest("a deployed generation follows the system revision"):
        as_user("${base}/activate")
        assert generation() == "${planned}"
        assert completed() == "${planned}"
        upgrade("current (none)")
        assert generation() == "${running}"
        assert completed() == "${running}"
        assert as_user("cat ~/.local/state/home-manager/gcroots/current-home/fleet-revision").strip() == "${running}"
        upgrade("current (none)")

    with subtest("a replayed generation without a Home Manager profile follows the system revision"):
        as_user("${base}/activate")
        as_user("rm -f ~/.local/state/nix/profiles/home-manager ~/.local/state/nix/profiles/home-manager-*-link")
        upgrade("current (none)")
        assert generation() == "${running}"
        assert completed() == "${running}"

    def fleet_upgrade():
        machine.succeed("systemctl start fleet-upgrade.service")
        machine.wait_until_succeeds("grep -qx ${running} ${home}/.fleet-completed", timeout=120)
        for user in ["${username}", "${guest}"]:
            machine.wait_until_succeeds(
                f"systemctl show --property=ActiveState --value fleet-home-upgrade@{user}.service | grep -qx inactive",
                timeout=60,
            )

    with subtest("the fleet upgrade runs the home upgrade of a user"):
        as_user("${base}/activate")
        assert completed() == "${planned}"
        fleet_upgrade()
        assert completed() == "${running}"

    with subtest("the fleet upgrade skips a user without a home upgrade"):
        skipped = machine.succeed("journalctl -u fleet-home-upgrade@${guest}.service -o cat")
        assert "0 unit files listed." in skipped, skipped
        assert "Skipped due to 'exec-condition'." in skipped, skipped

    with subtest("the fleet upgrade runs the home upgrade of a user who is not logged in"):
        as_user("${base}/activate")
        machine.succeed("loginctl disable-linger ${username}")
        machine.wait_until_fails("systemctl is-active user@1000.service", timeout=60)
        fleet_upgrade()
        machine.succeed("loginctl enable-linger ${username}")
        machine.wait_for_unit("user@1000.service")

    with subtest("a generation newer than the system revision is left alone"):
        as_user("${ahead}/activate")
        upgrade("held (ahead)")
        assert generation() == "${newer}"

    with subtest("a dirty generation is left alone"):
        as_user("${local}/activate")
        upgrade("held (local)")
        assert generation() == "${running}-dirty"

    with subtest("an unreadable active generation fails instead of holding"):
        as_user("ln -sfnT /nix/store/00000000000000000000000000000000-home-manager-generation ~/.local/state/home-manager/gcroots/current-home")
        upgrade("failed (no-active-generation)", "exit-code")
        as_user("ln -sfnT ${base}/home-files ~/.local/state/home-manager/gcroots/current-home")
        upgrade("failed (no-generation-revision)", "exit-code")
        assert generation() == "${running}-dirty"
  '';
}
