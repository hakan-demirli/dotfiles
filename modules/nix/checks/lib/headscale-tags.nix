{
  pkgs,
  self,
  inputs,
}:
let
  testlib = import (inputs.infra-lib + "/modules/nix/checks/lib/lib.nix") { inherit pkgs; };
  aclFile = "${self.packages.${pkgs.stdenv.hostPlatform.system}.headscale-acl}/policy.hujson";
  expected = self.lib.intent.hostPolicyTags.vps-oracle-0;
in
pkgs.testers.runNixOSTest {
  name = "headscale-tags";
  globalTimeout = 420;

  nodes = {
    headscale = {
      imports = [
        (testlib.mkHeadscaleNode { inherit aclFile; })
        (self + /modules/services/headscale-tags.nix)
      ];
      _module.args = { inherit inputs; };
      environment.systemPackages = [ pkgs.jq ];
    };
    vps = {
      imports = [ (testlib.mkTailscaleNode { }) ];
      networking.hostName = pkgs.lib.mkForce "vps-oracle-0";
      services.tailscale.useRoutingFeatures = "both";
    };
    stranger = {
      imports = [ (testlib.mkTailscaleNode { }) ];
      networking.hostName = pkgs.lib.mkForce "laptop-1";
    };
  };

  testScript = ''
    import json

    start_all()
    ${testlib.snippets.bootHeadscale}
    for node in (vps, stranger):
        node.wait_for_unit("tailscaled.service")

    def nodes():
        found = json.loads(headscale.succeed("headscale nodes list --output json"))
        return {node["given_name"]: node for node in found}

    def join(node, tag, *flags):
        key = headscale.succeed(f"headscale preauthkeys create --expiration 1h --tags {tag}").strip()
        node.succeed(f"tailscale up --login-server=https://headscale --auth-key={key} {' '.join(flags)}")

    # The node had its tags before the inventory made it an exit node.
    join(vps, "tag:metrics", "--advertise-exit-node")
    join(stranger, "tag:bootstrap")

    before = nodes()["vps-oracle-0"]
    assert before["tags"] == ["tag:metrics"] and not before.get("approved_routes"), before

    headscale.succeed("systemctl restart headscale-tags.service")

    with subtest("a node gets the tags and the exit routes of the inventory"):
        after = nodes()["vps-oracle-0"]
        assert sorted(after["tags"]) == ${builtins.toJSON (pkgs.lib.sort pkgs.lib.lessThan expected)}, after
        assert sorted(after["approved_routes"]) == ["0.0.0.0/0", "::/0"], after

    with subtest("a node that only says its name gets no rights"):
        assert nodes()["laptop-1"]["tags"] == ["tag:bootstrap"], nodes()

    with subtest("a second run changes nothing"):
        headscale.succeed("systemctl restart headscale-tags.service")
        assert nodes()["vps-oracle-0"]["tags"] == after["tags"]
  '';
}
