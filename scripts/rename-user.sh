#!/usr/bin/env bash
# Rename the primary user on a running NixOS machine, after changing
# myNixOS.users.name in the host's configuration.nix.
#
#   cd /etc/nixos && git pull
#   sudo bash scripts/rename-user.sh <old> <new>
#
# It keeps the account: same uid, password, groups (wheel, so sudo still
# works) and files; /home/<old> moves to /home/<new>. Steps:
#   1. builds the new system first (nothing changes if that fails);
#   2. hands over to a root systemd unit, because a user can't be renamed
#      while it has processes, and this ends every session of <old>,
#      including the SSH or desktop session this is started from;
#   3. the unit renames the user, activates the new system and exits.
# Then log in again as <new>. The log is /var/log/rename-user.log.
set -euo pipefail
# systemd-run units get a bare PATH without NixOS's tools (id, usermod, ...).
export PATH=/run/wrappers/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:$PATH

old=${1:?usage: rename-user.sh <old> <new>}
new=${2:?usage: rename-user.sh <old> <new>}
flake=${FLAKE:-/etc/nixos}
log=/var/log/rename-user.log
out=/root/rename-user-system

[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }

if [ "${RENAME_USER_PHASE:-}" != apply ]; then
  id "$old" >/dev/null 2>&1 || { echo "no user $old" >&2; exit 1; }
  ! id "$new" >/dev/null 2>&1 || { echo "user $new already exists" >&2; exit 1; }
  [ ! -e "/home/$new" ] || { echo "/home/$new already exists" >&2; exit 1; }

  host=$(hostname)
  echo "Building $flake#$host ..."
  nix --extra-experimental-features 'nix-command flakes' build \
    "path:$flake#nixosConfigurations.$host.config.system.build.toplevel" \
    --out-link "$out"

  # The new system must define <new> (with its SSH key), or this would
  # end in a user the config doesn't know, and SSH logins would stop.
  if [ ! -e "$out/etc/ssh/authorized_keys.d/$new" ]; then
    echo "The built system has no SSH key for $new: is myNixOS.users.name = \"$new\" set for $host?" >&2
    rm -f "$out"
    exit 1
  fi

  echo "Build OK. Handing over: this session of $old ends now."
  echo "Log back in as $new in about a minute. Log: $log"
  systemd-run --unit=rename-user --collect \
    --setenv=RENAME_USER_PHASE=apply --setenv=FLAKE="$flake" \
    bash "$(readlink -f "$0")" "$old" "$new"
  exit 0
fi

# --- apply phase: runs as a root systemd unit, outside any user session ---
exec >>"$log" 2>&1
echo "=== $(date -Is) rename $old -> $new"
sleep 3

# Keep SSH working even if activation fails after the rename: the key
# file NixOS wrote for <old> is copied for <new>. Activation replaces it.
keys=/etc/ssh/authorized_keys.d
if [ -e "$keys/$old" ] && [ ! -e "$keys/$new" ]; then
  install -m 0444 "$keys/$old" "$keys/$new"
fi

loginctl terminate-user "$old" 2>/dev/null || true
systemctl stop "user@$(id -u "$old").service" 2>/dev/null || true
for _ in $(seq 20); do
  pkill -KILL -u "$old" 2>/dev/null || true
  pgrep -u "$old" >/dev/null || break
  sleep 1
done

usermod -l "$new" -d "/home/$new" -m "$old"
if getent group "$old" >/dev/null; then groupmod -n "$new" "$old"; fi
echo "renamed: $(id "$new")"

nix-env -p /nix/var/nix/profiles/system --set "$out"
"$out/bin/switch-to-configuration" switch || echo "WARNING: activation reported errors"
rm -f "$out"
echo "=== $(date -Is) done; log in as $new"
