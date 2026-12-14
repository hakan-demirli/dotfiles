![Desktop](https://github.com/user-attachments/assets/3922fbba-ec02-4a65-9da7-54690810e899)

|          |                                                         |
| -------- | ------------------------------------------------------- |
| Distro   | NixOS                                                   |
| Desktop  | Hyprland + Quickshell                                   |
| Editor   | Helix + Tmux                                            |
| Files    | Yazi                                                    |
| Keyboard | [TBK Mini](https://github.com/Bastardkb/TBK-Mini) + QMK |

## Layout

| Path                                          | Purpose                                                           |
| --------------------------------------------- | ----------------------------------------------------------------- |
| `inventory/`                                  | Users, hosts, clusters, networks, roles, access tiers, and alerts |
| `modules/hosts/`                              | Host-specific NixOS modules                                       |
| `modules/hardware/`                           | Machine-model modules and power tuning                            |
| `modules/{deployment-roles,services,system}/` | Reusable NixOS behavior                                           |
| `modules/home/`                               | Rootless, standalone Home Manager tree                            |
| `modules/pkgs/`                               | Packages shared by NixOS and Home Manager                         |
| `modules/theme/`                              | Theme tokens and templates                                        |
| `modules/diagrams/`                           | Diagram builds                                                    |
| `modules/devices/`                            | Self-contained non-NixOS device builds                            |
| `modules/nix/`                                | Flake outputs, checks, installers, and codegen                    |
| `secrets/`                                    | SOPS-encrypted data and age identity envelopes                    |

## Develop

```bash
nix develop
nix flake check
nix run .#inventory-dump
nix build .#intent-report
nix build .#diagrams
```

Open pull requests into `unstable` on Forgejo. GitHub is a backup copy.

## NixOS

```bash
sudo nixos-rebuild switch --flake .#<host>
```

The OCI security list of vps-oracle-0 follows its NixOS firewall: `nix run .#vps-oracle-0-security-list` shows the drift and `-- --apply` removes it.

### Fresh Install

1. Boot a NixOS ISO, clone this repository, and verify the target disk with
   `lsblk` against `inventory/hosts/<owner>/<host>.nix`.
2. Partition it: `nix run github:nix-community/disko -- --mode disko --flake .#<host>`.
3. Install the mandatory password identity, optionally including Tailscale:
   `nix run .#bootstrap-deploy -- /mnt [--with-tailscale]`.
4. Install: `nixos-install --root /mnt --flake .#<host> --no-root-passwd`.
5. Reboot.

ARM: `nix build .#kexec --system aarch64-linux`, run `result` as root on the host, then install as above.

Remote: `nix run .#install-<host>` and type `WIPE <host>`.

### Retroid Pocket 6

`handheld-0` boots from the microSD card through [OpenABL](https://github.com/OpenHandheldCollective/OpenABL). Android on the internal storage stays.

1. In Android, copy the SM8550 folder of an OpenABL release to the internal storage. In Settings > Handheld Settings > Advanced > Run script as root, run `backup_abl.sh`, keep `abl_a.img` and `abl_b.img` off the device, then run `flash_abl.sh`.
2. On a builder that runs aarch64 binaries through binfmt (server-dev-3), stage the identities on a tmpfs, so that they never reach the store:
   `mkdir -p /tmp/handheld-0/persist`, `sudo mount -t tmpfs -o mode=0700 tmpfs /tmp/handheld-0/persist`, then `sudo nix run .#bootstrap-deploy -- /tmp/handheld-0 --with-tailscale`.
3. Build the image in the working directory: `sudo nix run .#image-handheld-0 -- --post-format-files /tmp/handheld-0/persist/system /persist/system`, then `sudo umount /tmp/handheld-0/persist`.
4. Write the card: `zstdcat main.raw.zst | sudo dd of=/dev/sdX bs=4M conv=fsync status=progress`.
5. Put the card in the device and hold Volume Down at power-on. In the OpenABL menu, set Boot source to SD card and Boot mode to Linux, then select Start. The menu shows one entry per NixOS generation.

The root file system grows to the whole card on the first two boots. As on the laptops, the root rolls back at each boot and the home keeps only the paths of the home storage policy, so keep games, ROMs and saves under `~/Desktop`, `~/Documents` or `~/Downloads`. `power-profile turbo|balanced|silent` caps the CPU and GPU and moves the fan trips 10 C down, keeps them, or moves them 10 C up. `power-profile leds RRGGBB|off` sets the joystick LEDs, and `power-profile charge-limit 55..100|off` stops charging at that level. The profile and the LEDs reset at boot. x86 Linux programs and `wine` run through FEX.

The Back button freezes the app of the focused window with all its processes, and thaws it again (`game_pause.py toggle`). An app without its own systemd scope gets one at the first pause. The Home and Back buttons act when you release them. Hold Home and press Back to open the control center for the gamepad: the D-pad or the left stick moves, A selects, B closes, and the game gets no gamepad input until the menu closes. The shell is 4/3 larger than on the laptops so that its controls are large enough to touch.

[Pegasus](https://pegasus-frontend.org) starts with the session and lists the games for the gamepad. Each game is a folder `~/Desktop/Games/<Title>` with a launch script `<Title>.sh`, which runs in that folder, for example `umu-run ./game.exe` or `exec ./start.sh` for a GOG game. Pegasus finds new folders by itself, and its play statistics reset at each boot.

The Device panel shows the hottest temperature and the fan speed, and sets the power profile and the joystick LEDs. Its Controls row selects the gamepad profile (`input-profile set gamepad|swapped|desktop|motion`): the plain gamepad, the gamepad with A/B and X/Y swapped, mouse and keyboard for desktop programs, or a DualSense Edge that gives games the gyroscope and accelerometer. The gamepad rumbles in every profile, and the motion sensors run only in the motion profile. The selection resets at each boot. While the gamepad is in use, the session does not lock or switch the screen off.

A short press of the power button suspends the device to idle, and the next press wakes it. The game continues where it stopped, and a game that the Back button paused stays paused. A long press powers off.

## Home Manager

```bash
home-manager switch --flake '.#<user>@<host>'
```

Without Nix:

```bash
nix build '.#homeConfigurations."user-0@headless".config.home.portablehome'
./result/deploy.sh --dry-run user@host
./result/deploy.sh user@host
```

## Secrets

| Area              | Encrypted data                                   | Identity source                              | Installed key                                              |
| ----------------- | ------------------------------------------------ | -------------------------------------------- | ---------------------------------------------------------- |
| Login bootstrap   | `secrets/bootstrap/password.yaml`                | `secrets/bootstrap/password.age.key.enc`     | `/persist/system/var/lib/sops-nix/bootstrap-password.key`  |
| Tailnet bootstrap | `secrets/bootstrap/tailscale.yaml`               | `secrets/bootstrap/tailscale.age.key.enc`    | `/persist/system/var/lib/sops-nix/bootstrap-tailscale.key` |
| System services   | `secrets/system.yaml`                            | `secrets/system.age.key.enc`                 | `/persist/system/var/lib/sops-nix/key.txt`                 |
| Borrowed hosts    | `secrets/hosts/<host>.yml`                       | SSH host key, `keys.age` in the inventory    | `/etc/ssh/ssh_host_ed25519_key`                            |
| Home Manager      | `modules/home/users/user-0/secrets/secrets.yaml` | `secrets/identities/home-user-0.age.key.enc` | `~/.config/sops/age/keys.txt`                              |
| Laptop Wi-Fi      | `secrets/wifi/credentials.yaml`                  | `secrets/wifi/age.key.enc`                   | `~/.config/sops/age/wifi.key`                              |

Install the keys as the target user:

```bash
nix run path:.#deploy-home-secrets
nix run path:.#deploy-system-secrets
```

## Tailnet

Hosts join with the pre-auth key in `secrets/bootstrap/tailscale.yaml` (`bootstrap-deploy --with-tailscale`).

```bash
nix build .#diagrams-tailnet
sudo headscale nodes tag -i <id> -t tag:first,tag:second
```

To retire a host, set `state = "retired"` in its inventory file. Headscale then expires its node. Do not delete the node.

A guest device gets its own short-lived key:

```bash
sudo headscale preauthkeys create --user <id> --expiration 24h
```

Hosts that this repository does not manage are in `inventory/routed-hosts/`.

## Non-NixOS Devices

| Device                  | Build                                         | Deployment                                                           |
| ----------------------- | --------------------------------------------- | -------------------------------------------------------------------- |
| GL.iNet `router-0`      | `nix run .#router-0-firmware`                 | `nix run .#router-0-firmware-flash` then `nix run .#router-0-config` |
| Sipeed `kvm-desk-0`     | `nix build .#kvm-desk-0-config-overlay-empty` | Flash vendor firmware manually and push overlays over SSH            |
| Pebble `pebble-round-2` | `nix build .#pebble-round-2-firmware`         | Sideload `result/firmware.pbz` through the mobile app                |
