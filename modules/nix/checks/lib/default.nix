{
  pkgs,
  self,
  lib,
  inputs,
  ...
}:
{
  alert-rules = import ./alert-rules.nix { inherit pkgs self; };
  bootstrap-authentication = import ./bootstrap-authentication.nix { inherit pkgs self inputs; };
  bootstrap-secrets = import ./bootstrap-secrets.nix {
    inherit
      pkgs
      self
      lib
      inputs
      ;
  };
  codegen-smoke = import ./codegen-smoke.nix { inherit pkgs self inputs; };
  console-sleep = import ./console-sleep.nix { inherit pkgs self lib; };
  desktop-agent = import ./desktop-agent.nix { inherit pkgs; };
  desktop-agent-types = import ./desktop-agent-types.nix { inherit pkgs; };
  device-lock-cli = import ./device-lock-cli.nix { inherit pkgs; };
  generated-headscale-policy = import ./generated-headscale-policy.nix {
    inherit pkgs self inputs;
  };
  github-mirrors = import ./github-mirrors.nix { inherit pkgs; };
  grafana-navigation = import ./grafana-navigation.nix { inherit pkgs self; };
  file-transfer = import ./file-transfer.nix { inherit pkgs self lib; };
  forgejo-backup = import ./forgejo-backup.nix { inherit pkgs; };
  forgejo-repositories = import ./forgejo-repositories.nix { inherit pkgs self inputs; };
  game-library = import ./game-library.nix { inherit pkgs; };
  game-pause = import ./game-pause.nix { inherit pkgs; };
  game-saves = import ./game-saves.nix { inherit pkgs; };
  gamepad-idle-inhibit = import ./gamepad-idle-inhibit.nix { inherit pkgs self; };
  gamepad-rumble = import ./gamepad-rumble.nix { inherit pkgs self; };
  intent = import ./intent.nix { inherit pkgs self; };
  inventory-eval = import ./inventory-eval.nix { inherit pkgs self lib; };
  installers = import ./installers.nix { inherit pkgs self; };
  input-profiles = import ./input-profiles.nix { inherit pkgs self; };
  headscale-tags = import ./headscale-tags.nix { inherit pkgs self inputs; };
  home-profile-policy = import ./home-profile-policy.nix {
    inherit
      inputs
      lib
      pkgs
      self
      ;
  };
  home-storage-activation = import ./home-storage-activation.nix { inherit pkgs self inputs; };
  home-storage-policy = import ./home-storage-policy.nix {
    inherit
      pkgs
      self
      lib
      inputs
      ;
  };
  home-ownership-policy = import ./home-ownership-policy.nix {
    inherit
      pkgs
      self
      lib
      inputs
      ;
  };
  home-state-automation = import ./home-state-automation.nix { inherit pkgs self; };
  fleet-home-upgrade = import ./fleet-home-upgrade.nix { inherit pkgs self inputs; };
  memory-policy = import ./memory-policy.nix { inherit pkgs self lib; };
  quickshell-fit = import ./quickshell-fit.nix { inherit pkgs; };
  quickshell-launcher = import ./quickshell-launcher.nix { inherit pkgs; };
  quickshell-load = import ./quickshell-load.nix { inherit pkgs; };
  quickshell-prompts = import ./quickshell-prompts.nix { inherit pkgs; };
  remote-desktop-cli = import ./remote-desktop-cli.nix { inherit pkgs; };
  rp6-power-profile = import ./rp6-power-profile.nix { inherit pkgs self; };
  sleep-report = import ./sleep-report.nix { inherit pkgs self; };
  ssh-targets = import ./ssh-targets.nix { inherit pkgs; };
  stream-power-profile = import ./stream-power-profile.nix { inherit pkgs self; };
  umu-run = import ./umu-run.nix { inherit pkgs; };
  wifi-profiles = import ./wifi-profiles.nix { inherit pkgs; };
}
