set -euo pipefail

umask 077

usage() {
  cat << 'EOF'
Usage: kvm-desk-0-config [options]

Options:
  --repo PATH        Dotfiles repository (default: current directory)
  --kvm-host HOST    KVM address (default: the tailnet name of the device)
  --with-tailscale   Also install the headscale pre-auth key
  --force            Push even when the device already matches
  --check            Resolve and render everything, then stop without pushing
  -h, --help         Show this help
EOF
}

log() { printf '[kvm-desk-0-config] %s\n' "$*" >&2; }
die() {
  log "ERROR: $*"
  exit 1
}

repo="$(pwd -P)"
kvm_host=${K0_DEFAULT_HOST:?internal error: K0_DEFAULT_HOST unset}
with_tailscale=0
force=0
check_only=0

while (($# > 0)); do
  case $1 in
    --repo)
      repo=$2
      shift 2
      ;;
    --kvm-host)
      kvm_host=$2
      shift 2
      ;;
    --with-tailscale)
      with_tailscale=1
      shift
      ;;
    --force)
      force=1
      shift
      ;;
    --check)
      check_only=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      die "unknown argument: $1"
      ;;
  esac
done

repo="$(realpath -m "$repo")"
[[ -f $repo/flake.nix ]] || die "repository is not a flake: $repo"

ssh_opts=(-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new)
# shellcheck disable=SC2029
on_kvm() { ssh "${ssh_opts[@]}" "root@$kvm_host" "$@"; }

stage="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/kvm-desk-0-config.XXXXXX")"
chmod 0700 "$stage"
trap 'rm -rf "$stage"' EXIT

log "staging overlay from $K0_OVERLAY"
mkdir -p "$stage/root"
cp -a "$K0_OVERLAY/root/." "$stage/root/"
chmod -R u+w "$stage/root"

install -Dm0600 "$K0_AUTHORIZED_KEYS" "$stage/root/root/.ssh/authorized_keys"

log "decrypting kvm deploy secrets"
operator_key="$HOME/.config/sops/age/keys.txt"
[[ -s $operator_key ]] || die "operator identity is missing: $operator_key"
SOPS_AGE_KEY_FILE="$operator_key" sops --decrypt "$repo/secrets/kvm-desk-0/deploy.yaml" \
  | remarshal -if yaml -of json > "$stage/deploy.json" \
  || die "could not decrypt secrets/kvm-desk-0/deploy.yaml"

secret() {
  python3 -c '
import json, sys
value = json.load(open(sys.argv[1]))
for key in sys.argv[2:]:
    value = value[key]
if not isinstance(value, str) or not 32 <= len(value) <= 72 or not value.isascii() or not value.isprintable():
    raise SystemExit("/".join(sys.argv[2:]) + " must be 32 to 72 printable ASCII characters")
sys.stdout.write(value)
' "$stage/deploy.json" "$@"
}

secret authentication root_password | openssl passwd -6 -stdin > "$stage/root-password-hash" \
  || die "could not resolve the kvm root password"
[[ $(cat "$stage/root-password-hash") == \$6\$* ]] || die "could not hash the kvm root password"

secret web admin_password | mkpasswd --method=bcrypt --rounds=10 --stdin > "$stage/web-password-hash" \
  || die "could not resolve the kvm web password"
[[ $(cat "$stage/web-password-hash") == \$2* ]] || die "could not hash the kvm web password"
python3 -c '
import json, sys
json.dump({"username": "admin", "password": open(sys.argv[1]).read().strip()}, sys.stdout)
' "$stage/web-password-hash" > "$stage/web-account"

secret_material="$stage/secret-material"
cp "$stage/deploy.json" "$secret_material"

if ((with_tailscale)); then
  envelope="$repo/secrets/bootstrap/tailscale.age.key.enc"
  expected="$(tr -d '\n' < "$repo/secrets/bootstrap/tailscale.age.pub")"
  ts_key="$HOME/.config/sops/age/bootstrap-tailscale.key"

  if [[ ! -s $ts_key ]] || [[ $(age-keygen -y "$ts_key" 2> /dev/null) != "$expected" ]]; then
    [[ -s $envelope ]] || die "tailscale identity envelope is missing: $envelope"
    log "PASSPHRASE FOR: bootstrap-tailscale (headscale pre-auth key)"
    ts_key="$stage/tailscale.key"
    age --decrypt --output "$ts_key" "$envelope" || die "could not decrypt the tailscale identity"
    chmod 0600 "$ts_key"
    [[ $(age-keygen -y "$ts_key") == "$expected" ]] \
      || die "tailscale identity has the wrong recipient"
  fi

  SOPS_AGE_KEY_FILE="$ts_key" sops --decrypt \
    --extract '["headscale"]["bootstrap-preauth-key"]' \
    "$repo/secrets/bootstrap/tailscale.yaml" > "$stage/root/etc/tailscale/authkey" \
    || die "could not decrypt the headscale pre-auth key"
  chmod 0600 "$stage/root/etc/tailscale/authkey"
  cat "$stage/root/etc/tailscale/authkey" >> "$secret_material"
fi

(cd "$stage/root" && find . -type f -o -type l | LC_ALL=C sort | sed 's|^\./||') > "$stage/manifest"

tar --mtime=@0 --owner=0 --group=0 --numeric-owner --hard-dereference \
  -C "$stage/root" -czf "$stage/overlay.tar.gz" --files-from "$stage/manifest"

tree_digest=$(sha256sum "$stage/overlay.tar.gz" | cut -d' ' -f1)
secret_digest=$(sha256sum "$secret_material" | cut -d' ' -f1)
stamp="${tree_digest:0:32}${secret_digest:0:32}"
log "overlay digest ${tree_digest:0:16}... ($(wc -l < "$stage/manifest") files)"

if ((check_only)); then
  log "check passed; nothing was pushed"
  exit 0
fi

on_kvm true 2> /dev/null || die "cannot reach root@$kvm_host over ssh"

current=$(on_kvm 'cat /etc/kvm-deploy/stamp 2>/dev/null' || true)
if [[ $current == "$stamp" ]] && ((! force)); then
  log "device already matches this configuration; nothing to do"
  exit 0
fi

log "pushing overlay to root@$kvm_host"
on_kvm 'umask 077; cat > /tmp/kvm-overlay.tar.gz' < "$stage/overlay.tar.gz"
on_kvm 'umask 077; cat > /tmp/kvm-manifest' < "$stage/manifest"
on_kvm 'umask 077; cat > /tmp/kvm-root-password-hash' < "$stage/root-password-hash"
on_kvm 'umask 077; cat > /tmp/kvm-web-account' < "$stage/web-account"

log "applying on the device"
on_kvm "STAMP='$stamp' sh -s" << 'REMOTE'
set -eu
umask 022

install -d -m 0700 /etc/kvm-deploy /etc/tailscale /root/.ssh
tar -xzf /tmp/kvm-overlay.tar.gz -C /

if ! sshd -t || ! sshd -T | grep -qx 'passwordauthentication no'; then
  rm -f /etc/ssh/sshd_config.d/10-fleet.conf
  echo "sshd does not accept /etc/ssh/sshd_config.d/10-fleet.conf; it was removed" >&2
  exit 1
fi

printf 'root:%s\n' "$(cat /tmp/kvm-root-password-hash)" | chpasswd -e
install -m 0644 /tmp/kvm-web-account /etc/kvm/pwd

if [ -f /etc/kvm-deploy/manifest ]; then
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    grep -qxF "$path" /tmp/kvm-manifest || rm -f "/$path"
  done < /etc/kvm-deploy/manifest
fi
install -m 0600 /tmp/kvm-manifest /etc/kvm-deploy/manifest
rm -f /tmp/kvm-overlay.tar.gz /tmp/kvm-manifest /tmp/kvm-root-password-hash /tmp/kvm-web-account

hostname -F /etc/hostname
systemctl daemon-reload
systemctl try-reload-or-restart ssh.service
systemctl start kvm-tailscale-bootstrap.service

printf '%s' "$STAMP" > /etc/kvm-deploy/stamp
chmod 0600 /etc/kvm-deploy/stamp
REMOTE

on_kvm true 2> /dev/null || die "cannot reach root@$kvm_host over ssh after the push"

log "configuration applied to root@$kvm_host"
