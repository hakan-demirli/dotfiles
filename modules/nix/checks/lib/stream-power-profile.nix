{ pkgs, self }:
let
  session = self.nixosConfigurations.server-dev-3.config.systemd.services.remotedesktop;
in
pkgs.testers.runNixOSTest {
  name = "stream-power-profile";

  nodes.machine = {
    imports = [ (self + /modules/hardware/framework-desktop.nix) ];

    # The session of a stream, without its compositor and its games.
    systemd.services.remotedesktop.serviceConfig = {
      inherit (session.serviceConfig) ExecStartPre ExecStopPost;
      ExecStart = "${pkgs.coreutils}/bin/sleep infinity";
    };
  };

  testScript = ''
    platform_profile = "/sys/firmware/acpi/platform_profile"

    def board():
        return machine.succeed(f"cat {platform_profile}").strip()

    def stream(during=""):
        machine.succeed("systemctl start remotedesktop")
        assert board() == "performance", board()
        machine.succeed(f"{during or 'true'}", "systemctl stop remotedesktop")

    machine.wait_for_unit("multi-user.target")
    machine.succeed(
        "mount -t tmpfs platform-profile /sys/firmware/acpi",
        f"echo balanced > {platform_profile}",
    )

    with subtest("the mode from before a stream comes back after it"):
        stream()
        assert board() == "balanced", board()
        for mode, profile in [("turbo", "performance"), ("silent", "low-power"), ("balanced", "balanced")]:
            machine.succeed(f"power-profile {mode}")
            stream()
            assert board() == profile, board()

    with subtest("a mode that the user chooses during a stream stays"):
        stream(during="power-profile silent")
        assert board() == "low-power", board()

    with subtest("a session that is killed gives the mode back"):
        machine.succeed("power-profile balanced", "systemctl start remotedesktop")
        machine.succeed("systemctl kill --signal=KILL remotedesktop")
        machine.wait_until_succeeds("systemctl is-failed remotedesktop")
        assert board() == "balanced", board()

    with subtest("a stream starts when the board rejects turbo"):
        machine.succeed(f"rm {platform_profile}", "systemctl reset-failed remotedesktop")
        machine.succeed("systemctl start remotedesktop", "systemctl is-active remotedesktop")
  '';
}
