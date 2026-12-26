{ pkgs, inputs, ... }:
let
  teaLogin.GITEA_INSTANCE_URL = inputs.self.lib.forge.web;
in
{
  home = {
    packages = [ pkgs.tea ];
    sessionVariables = teaLogin;
    file.".claude/settings.json".source = ../config/claude/settings.json;
  };

  systemd.user.sessionVariables = teaLogin;

  programs = {
    gh = {
      enable = true;
      gitCredentialHelper.enable = false;
      settings = {
        git_protocol = "https";
        aliases.prcu = "pr create --base unstable --fill";
      };
    };

    direnv = {
      enable = true;
      nix-direnv.enable = true;
    };
  };
}
