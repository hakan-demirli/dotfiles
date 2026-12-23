{
  id = "handheld";
  description = "Handheld game console (battery, touch and gamepad, tailnet-attached)";
  kind = "nixos";
  modules = [
    "infra:system/base"
    "infra:system/laptop-base"
    "infra:system/fonts"
    "infra:system/locale"
    "infra:system/sound"
    "infra:system/bluetooth"
    "infra:system/polkit"
    "infra:system/gnupg"
    "infra:system/automount"
    "self:system/nix-settings"
    "self:services/journal-labels"
    "self:services/vector-offline-buffer"
    "self:services/sleep-report"
    "self:system/user-managed-home"
    "self:system/fleet-deploy"
    "self:system/fleet-deploy-at-night"
    "self:system/fleet-member"
    "infra:services/desktop/hyprland"
    "self:services/hyprland"
    "infra:services/tailscale"
    "self:services/sops"
    "self:services/input-profiles"
    "self:services/transmission"
    "infra:system/x86-emulation"
    "self:system/proton"
    "self:system/personal-device"
    "self:deployment-roles/handheld"
  ];
}
