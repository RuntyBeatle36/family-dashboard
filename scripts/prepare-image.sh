#!/usr/bin/env bash
# Turns a fully set-up "master" Pi into a clean template for a plug-and-play
# SD card image. Run it on the Pi as the very last step, then copy the card
# (see README ▸ Making a plug-and-play SD card image).
#
#   bash scripts/prepare-image.sh
#
# Unattended (used by system/firstboot-provision.sh):
#   bash scripts/prepare-image.sh --yes [--ssh-off] [--reboot]
#     --yes      don't ask to confirm (and keep SSH unless --ssh-off)
#     --ssh-off  remove authorized SSH keys and turn SSH off
#     --reboot   reboot into the setup guide instead of powering off
#
# Every card made from the image then boots straight into the first-run
# setup guide (Wi-Fi first), as its own unique device. This script:
#   - erases the dashboard's data (events, to-dos, bulletin, settings,
#     remote-access code) and turns first-run setup back on
#   - removes this Pi's Tailscale identity (otherwise every copy would
#     share one Tailscale device)
#   - forgets saved Wi-Fi networks
#   - removes SSH host keys and the machine ID, and installs a one-time
#     boot step that regenerates them and sets a random login password, so
#     each copy is its own device (no shared password across units)
#   - optionally removes authorized SSH keys and turns SSH off
#   - takes away `user`'s passwordless sudo-for-everything (from Raspberry
#     Pi Imager), so sudo needs the unit's own password
#   - clears logs, shell history and backups, then powers off
#
# DESTRUCTIVE for this Pi's data, by design. Run by hand only.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "== Prepare this Pi as a plug-and-play image template =="
echo "This ERASES all dashboard data, Wi-Fi networks and the Tailscale"
echo "connection on this Pi, then shuts it down."
assume_yes=0; ssh_off=""; finish=poweroff
for arg in "$@"; do
  case "$arg" in
    --yes) assume_yes=1 ;;
    --ssh-off) ssh_off=y ;;
    --reboot) finish=reboot ;;
    *) echo "Unknown option: $arg"; exit 1 ;;
  esac
done

if [ "$assume_yes" != 1 ]; then
  read -r -p "Type ERASE to continue: " answer
  [ "$answer" = "ERASE" ] || { echo "Cancelled."; exit 1; }
  [ -n "$ssh_off" ] || read -r -p "Also remove SSH keys and turn SSH off in the image? (recommended before giving units away) [y/N]: " ssh_off
fi

echo "-- Stopping the dashboard --"
sudo systemctl stop dashboard.service

echo "-- Erasing dashboard data, turning first-run setup on --"
# The app folder belongs to the app's own account (setup-app-account.sh)
APP_OWNER="$(stat -c %U "$REPO_DIR")"
sudo rm -f "$REPO_DIR"/db/dashboard.db "$REPO_DIR"/db/dashboard.db-*
sudo rm -rf "$REPO_DIR"/db/backups
mkdir -p "$REPO_DIR/db"
date -u +%FT%TZ | sudo -u "$APP_OWNER" tee "$REPO_DIR/db/first-run" >/dev/null
rm -f "$HOME"/dashboard-backup-*.db "$HOME"/dashboard-reset-backup-*.db
sudo sh -c 'rm -f /var/lib/family-dashboard/dashboard-reset-backup-*.db' # the app account's home

echo "-- Removing this Pi's Tailscale identity --"
sudo rm -rf "$REPO_DIR/tailscale/state" "$REPO_DIR/tailscale/tailscaled.sock"

echo "-- Clearing the kiosk browser's saved settings --"
# Close it first, or it writes its settings back out while shutting down
pkill -x chromium 2>/dev/null || true
sleep 2
rm -rf "$HOME/.config/chromium/Default/Local Storage" \
       "$HOME/.config/chromium/Default/Session Storage" \
       "$HOME/.config/chromium/Default/Sessions"

echo "-- Forgetting Wi-Fi networks --"
nmcli -t -f NAME,TYPE connection show | while IFS=: read -r name type; do
  [ "$type" = "802-11-wireless" ] && sudo nmcli connection delete id "$name" >/dev/null || true
done
# Raspberry Pi Imager's Wi-Fi goes in through cloud-init + netplan, which
# would put it back on the next boot; its setup files on the boot partition
# (readable from any PC) hold the Wi-Fi password and the login's password
# hash. Remove them and keep cloud-init from running again.
for f in /etc/netplan/*.yaml; do
  [ -f "$f" ] && sudo grep -q wifis "$f" && sudo rm -f "$f"
done
for f in /etc/NetworkManager/system-connections/*; do   # anything nmcli missed
  [ -f "$f" ] && sudo grep -qE '^type=(wifi|802-11-wireless)' "$f" && sudo rm -f "$f"
done
if [ -f /etc/wpa_supplicant/wpa_supplicant.conf ] && sudo grep -q 'network=' /etc/wpa_supplicant/wpa_supplicant.conf; then
  sudo sed -i '/^network=/,/^}/d' /etc/wpa_supplicant/wpa_supplicant.conf
fi
for d in /boot/firmware /boot; do
  sudo rm -f "$d/network-config" "$d/user-data" "$d/meta-data" "$d/firstboot-provision.sh"
done
# cloud-init's own copies of those files, and its logs
if command -v cloud-init >/dev/null 2>&1; then sudo cloud-init clean --logs --seed >/dev/null 2>&1 || true; fi
sudo rm -rf /var/lib/cloud/instances /var/lib/cloud/instance /var/lib/cloud/seed
sudo sh -c 'rm -f /var/log/cloud-init*.log /var/log/family-dashboard-provision.log'
[ -d /etc/cloud ] && sudo touch /etc/cloud/cloud-init.disabled

echo "-- Making each copy unique on first boot --"
# family-dashboard-firstboot: new SSH host keys + a random per-device login
# password (shown on that unit's screen in Debug Options ▸ Device Login)
sudo install -o root -g root -m 755 "$REPO_DIR/system/family-dashboard-firstboot" /usr/local/sbin/family-dashboard-firstboot
sudo tee /etc/systemd/system/family-dashboard-firstboot.service >/dev/null <<'UNIT'
[Unit]
Description=Family Dashboard: make this copy its own device (SSH keys, password)
Before=ssh.service dashboard.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/family-dashboard-firstboot

[Install]
WantedBy=multi-user.target
UNIT
sudo systemctl enable family-dashboard-firstboot.service >/dev/null
sudo rm -f /etc/ssh/ssh_host_*
rm -f "$HOME/.device-password"
sudo rm -f /etc/family-dashboard/device-password
# An empty machine-id makes systemd generate a fresh one on next boot
sudo truncate -s 0 /etc/machine-id
sudo rm -f /var/lib/dbus/machine-id

if [[ "$ssh_off" =~ ^[Yy] ]]; then
  echo "-- Removing authorized SSH keys and turning SSH off --"
  rm -f "$HOME/.ssh/authorized_keys"
  sudo systemctl disable ssh.service >/dev/null 2>&1 || true
fi

# Raspberry Pi Imager's cloud-init gives `user` passwordless sudo for
# everything (90-cloud-init-users), so anything running as the desktop login
# (the kiosk browser included) could become root. It's removed as the very
# last step, since sudo asks for a password from then on; make sure the
# normal password-protected sudo rule (the sudo group) is there first.
CLOUD_SUDO=/etc/sudoers.d/90-cloud-init-users
if [ -f "$CLOUD_SUDO" ] && ! id -nG "$USER" | grep -qw sudo; then
  echo "-- Adding $USER to the sudo group --"
  sudo usermod -aG sudo "$USER"
fi

echo "-- Clearing logs, history and caches --"
sudo journalctl --rotate >/dev/null 2>&1 || true
sudo journalctl --vacuum-time=1s >/dev/null 2>&1 || true
sudo apt-get clean
rm -f "$HOME/.bash_history" "$HOME/.xsession-errors" "$HOME/.sudo_as_admin_successful"
# The pre-move app copy setup-app-account.sh keeps as a fallback, and
# install caches (npm, browser)
rm -rf "$HOME/family-dashboard.pre-move" "$HOME/.npm" "$HOME/.cache"
history -c 2>/dev/null || true

echo
if [ "$finish" = reboot ]; then
  echo "== Done. Restarting into the setup guide. =="
else
  echo "== Done. Powering off. =="
  echo "Next: copy this SD card to an image file (README ▸ Making a"
  echo "plug-and-play SD card image). Don't boot this card again before"
  echo "copying it, or it will start setting itself up."
fi
sleep 3
sudo sh -c "rm -f $CLOUD_SUDO; $finish"
