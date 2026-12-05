{
  pkgs,
  self,
  lib,
  inputs,
}:
let
  system = pkgs.stdenv.hostPlatform.system;
  inventory = self.lib.inventory;
  hostIds = lib.attrNames self.nixosConfigurations;
  configFor = hostId: self.nixosConfigurations.${hostId}.config;
  sourceIndependentHost = self.nixosConfigurations.laptop-0.extendModules {
    specialArgs.inputs = inputs // {
      self = self // {
        outPath = builtins.path {
          path = self;
          name = "bootstrap-input-stability";
        };
      };
    };
  };
  changedPasswordHost = self.nixosConfigurations.laptop-0.extendModules {
    modules = [
      {
        services.sops.bootstrap.passwordSopsFile = builtins.toFile "password.yaml" (
          builtins.readFile (self + /secrets/bootstrap/password.yaml) + "\n"
        );
      }
    ];
  };
  ownerUsernameFor =
    hostId:
    let
      ownerId = inventory.hosts.${hostId}.ownership.owner;
    in
    inventory.users.${ownerId}.system_account.username;
  passwordAccountFor =
    hostId:
    let
      deploymentRoles = inventory.hosts.${hostId}.deployment_roles;
    in
    if
      lib.any (role: lib.elem role deploymentRoles) [
        "laptop"
        "shared-server"
      ]
    then
      "owner"
    else if
      lib.any (role: lib.elem role deploymentRoles) [
        "server-dev"
        "cloud-vps-control"
      ]
    then
      "root"
    else
      throw "bootstrap-secrets: no password account policy for ${hostId}";
  passwordSecretAccountFor =
    hostId:
    if passwordAccountFor hostId == "root" then "root" else inventory.hosts.${hostId}.ownership.owner;
  passwordHashFile = account: "/run/bootstrap-secrets/${account}/password-hash";
  accounts = inputs.infra-lib.lib.mkAccounts { inherit lib; };
  passwordAccountsFor =
    hostId:
    if passwordAccountFor hostId == "root" then
      { root = "root"; }
    else
      let
        ownerId = inventory.hosts.${hostId}.ownership.owner;
        sudoGuests = lib.filterAttrs (id: account: id != ownerId && account.sudo_capable) (
          accounts.onHost inventory hostId
        );
      in
      {
        ${ownerId} = ownerUsernameFor hostId;
      }
      // lib.mapAttrs (_: account: account.account.username) sudoGuests;
  expectedPasswordAccounts = builtins.toJSON (
    lib.genAttrs hostIds (hostId: lib.attrNames (passwordAccountsFor hostId))
  );
  everyHost = predicate: lib.all (hostId: predicate hostId (configFor hostId)) hostIds;
  fleetSecretHostIds = lib.filter (
    hostId: (configFor hostId).sops.secrets ? "ssh/id_ed25519_proton"
  ) hostIds;
  everyFleetSecretHost =
    predicate: lib.all (hostId: predicate hostId (configFor hostId)) fleetSecretHostIds;
  sharedServerHostIds = lib.filter (
    hostId: lib.elem "shared-server" inventory.hosts.${hostId}.deployment_roles
  ) hostIds;
  everySharedServer =
    predicate: lib.all (hostId: predicate hostId (configFor hostId)) sharedServerHostIds;
  tailscaleBootstrapHostIds = lib.filter (
    hostId: (configFor hostId).systemd.services ? tailscale-bootstrap-secret
  ) hostIds;
  everyTailscaleBootstrapHost =
    predicate: lib.all (hostId: predicate hostId (configFor hostId)) tailscaleBootstrapHostIds;

  passwordRecipient = lib.removeSuffix "\n" (
    builtins.readFile (self + /secrets/bootstrap/password.age.pub)
  );
  tailscaleRecipient = lib.removeSuffix "\n" (
    builtins.readFile (self + /secrets/bootstrap/tailscale.age.pub)
  );
  passwordSops = builtins.readFile (self + /secrets/bootstrap/password.yaml);
  tailscaleSops = builtins.readFile (self + /secrets/bootstrap/tailscale.yaml);
  passwordIdentityPath = self + /secrets/bootstrap/password.age.key.enc;
  tailscaleIdentityPath = self + /secrets/bootstrap/tailscale.age.key.enc;
  passwordIdentityExists = builtins.pathExists passwordIdentityPath;
  tailscaleIdentityExists = builtins.pathExists tailscaleIdentityPath;
  passwordIdentity = if passwordIdentityExists then builtins.readFile passwordIdentityPath else "";
  tailscaleIdentity = if tailscaleIdentityExists then builtins.readFile tailscaleIdentityPath else "";

  checks = {
    unrelated-source-path-keeps-host-derivation =
      sourceIndependentHost.config.system.build.toplevel.drvPath == (configFor "laptop-0")
      .system.build.toplevel.drvPath;
    changed-password-input-changes-host-derivation =
      changedPasswordHost.config.system.build.toplevel.drvPath != (configFor "laptop-0")
      .system.build.toplevel.drvPath;
    password-account-policy = everyHost (
      hostId: config:
      let
        owner = config.users.users.${ownerUsernameFor hostId};
        root = config.users.users.root;
        account = passwordAccountFor hostId;
        hashFile = passwordHashFile (passwordSecretAccountFor hostId);
      in
      config.services.sops.bootstrap.passwordAccount == account
      && !config.users.mutableUsers
      && (
        if account == "owner" then
          owner.hashedPassword == null
          && owner.hashedPasswordFile == hashFile
          && root.hashedPassword == "!"
          && root.hashedPasswordFile == null
        else
          owner.hashedPassword == "!"
          && owner.hashedPasswordFile == null
          && root.hashedPassword == null
          && root.hashedPasswordFile == hashFile
          && config.services.sops.bootstrap.passwordAccounts == { root = "root"; }
      )
    );
    password-accounts-have-own-hashes = everyHost (
      _hostId: config:
      lib.all (
        account:
        config.users.users.${config.services.sops.bootstrap.passwordAccounts.${account}}.hashedPasswordFile
        == passwordHashFile account
      ) (lib.attrNames config.services.sops.bootstrap.passwordAccounts)
    );
    password-accounts-match-inventory = everyHost (
      hostId: config: config.services.sops.bootstrap.passwordAccounts == passwordAccountsFor hostId
    );
    password-runs-before-users = everyHost (
      _hostId: config: lib.elem "bootstrapPassword" config.system.activationScripts.users.deps
    );
    tailscale-is-independent = everyTailscaleBootstrapHost (
      _hostId: config:
      !config.services.tailscale.useAuthKey
      && config.services.tailscale.authKeyFile == "/run/tailscale-bootstrap/preauth-key"
      && !(builtins.hasAttr "tailscale-key" config.sops.secrets)
      && lib.elem "tailscale-bootstrap-secret.service" config.systemd.services.tailscaled-autoconnect.requires
    );
    tailscale-key-stays-file-backed = everyTailscaleBootstrapHost (
      _hostId: config:
      let
        service = config.systemd.services.tailscaled-autoconnect;
        script = config.systemd.services.tailscaled-autoconnect.script;
      in
      service.serviceConfig.LoadCredential == [
        "auth-key:/run/tailscale-bootstrap/preauth-key"
      ]
      && lib.hasInfix ''--auth-key "file:$auth_key_file"'' script
      && !lib.hasInfix "cat /run/tailscale-bootstrap/preauth-key" script
      && lib.elem "--reset" config.services.tailscale.extraUpFlags
      && service.serviceConfig.TimeoutStartSec == "60s"
    );
    munge-is-system-scoped =
      (inventory.clusters.user-0-fleet.secret_paths or { }) == { }
      && everyFleetSecretHost (
        _hostId: config:
        let
          munge = config.sops.secrets."munge-key";
        in
        builtins.hashFile "sha256" munge.sopsFile
        == builtins.hashFile "sha256" (self + /secrets/system.yaml)
        && munge.key == "munge-key"
        && munge.path == "/etc/munge/munge.key"
      );
    missing-system-key-fails = everyFleetSecretHost (
      _hostId: config:
      config.systemd.services.sops-install-secrets.unitConfig.AssertFileNotEmpty
      == config.sops.age.keyFile
    );
    shared-server-excludes-personal-system-secrets = everySharedServer (
      _hostId: config:
      !config.sops.secrets ? "ssh/id_ed25519_proton" && !config.sops.secrets ? "munge-key"
    );
    ssh-is-key-only = everyHost (
      _hostId: config:
      config.services.openssh.settings.PasswordAuthentication == false
      && config.services.openssh.settings.KbdInteractiveAuthentication == false
      && config.services.openssh.settings.PermitRootLogin == "no"
    );
    sudo-follows-host-policy = everyHost (
      hostId: config:
      let
        usesRootPassword = lib.hasInfix "Defaults:%wheel rootpw" config.security.sudo.extraConfig;
      in
      if passwordAccountFor hostId == "root" then
        config.security.sudo.wheelNeedsPassword && usesRootPassword
      else
        config.security.sudo.wheelNeedsPassword && !usesRootPassword
    );
    recipients-are-distinct =
      lib.hasPrefix "age1" passwordRecipient
      && lib.hasPrefix "age1" tailscaleRecipient
      && passwordRecipient != tailscaleRecipient;
    ciphertexts-use-own-recipient =
      lib.hasInfix passwordRecipient passwordSops
      && !lib.hasInfix tailscaleRecipient passwordSops
      && lib.hasInfix tailscaleRecipient tailscaleSops
      && !lib.hasInfix passwordRecipient tailscaleSops;
    password-envelope-exists = passwordIdentityExists;
    tailscale-envelope-exists = tailscaleIdentityExists;
    identities-are-passphrase-encrypted =
      (
        !passwordIdentityExists
        || (
          lib.hasPrefix "-----BEGIN AGE ENCRYPTED FILE-----" passwordIdentity
          && !lib.hasInfix "AGE-SECRET-KEY-" passwordIdentity
        )
      )
      && (
        !tailscaleIdentityExists
        || (
          lib.hasPrefix "-----BEGIN AGE ENCRYPTED FILE-----" tailscaleIdentity
          && !lib.hasInfix "AGE-SECRET-KEY-" tailscaleIdentity
        )
      );
    deploy-tool-exists = builtins.hasAttr "bootstrap-deploy" self.packages.${system};
  };
  failures = lib.attrNames (lib.filterAttrs (_: passed: !passed) checks);
in
pkgs.runCommand "bootstrap-secrets-contract"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.remarshal
    ];
    failureCount = toString (lib.length failures);
    failureNames = lib.concatStringsSep "," failures;
    passwordEnvelope = self + /secrets/bootstrap/password.yaml;
    inherit expectedPasswordAccounts;
  }
  ''
    if [[ "$failureCount" != 0 ]]; then
      echo "failed bootstrap secret checks: $failureNames" >&2
      exit 1
    fi

    remarshal -if yaml -of json -i "$passwordEnvelope" -o envelope.json
    missing="$(jq -r --argjson expected "$expectedPasswordAccounts" '
      . as $envelope
      | $expected
      | to_entries[]
      | .key as $host
      | .value[]
      | select(($envelope.hosts[$host][.]["password-hash"] // "") | startswith("ENC[") | not)
      | "\($host).\(.)"
    ' envelope.json)"
    if [[ -n "$missing" ]]; then
      echo "password envelope lacks hashes for:" >&2
      echo "$missing" >&2
      exit 1
    fi
    touch "$out"
  ''
