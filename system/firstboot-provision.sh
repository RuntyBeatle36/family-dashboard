#!/bin/bash
# Hands-off first boot for a card written with Raspberry Pi Imager (with its
# OS customisation: username `user`, Wi-Fi, etc.). Copy this file to the
# card's boot partition and add to Imager's `user-data` file:
#
#   runcmd:
#     - [bash, /boot/firmware/firstboot-provision.sh]
#
# cloud-init then runs it once, as root, on first boot. It installs a
# service that waits for the network, runs scripts/provision-pi.sh from
# GitHub as `user`, then scripts/prepare-image.sh, which erases the Wi-Fi
# used for setup (and Imager's setup files on the boot partition) and
# reboots into the first-run setup guide, ready for its new owner. If
# provisioning fails (e.g. no Wi-Fi yet), it tries again on every boot.
# Progress: /var/log/family-dashboard-provision.log (cleared at the end)
set -u

DESKTOP_USER=user
SELF=/usr/local/sbin/family-dashboard-provision  # copy off the boot partition, which gets cleaned
SSH_OFF=1   # 1: turn SSH off for the new owner; 0: keep it (per-device random password)
UNIT=/etc/systemd/system/family-dashboard-provision.service
LOG=/var/log/family-dashboard-provision.log
PROVISION_URL=https://raw.githubusercontent.com/RuntyBeatle36/family-dashboard/main/scripts/provision-pi.sh
APT_WAIT=/etc/apt/apt.conf.d/90family-dashboard-lock-wait

if [ "${1:-}" != run ]; then
  # Called by cloud-init: install and start the service, don't block boot
  install -m 755 "$0" "$SELF"
  cat > "$UNIT" <<EOF
[Unit]
Description=Family Dashboard first-boot provisioning
Wants=network-online.target
After=network-online.target cloud-final.service

[Service]
Type=oneshot
ExecStart=/bin/bash $SELF run
StandardOutput=append:$LOG
StandardError=append:$LOG
TimeoutStartSec=infinity

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable family-dashboard-provision.service
  systemctl start --no-block family-dashboard-provision.service
  exit 0
fi

echo "== $(date) family-dashboard first-boot provisioning =="

# First boot: apt may be busy (daily updates), so wait for its lock
echo 'DPkg::Lock::Timeout "900";' > "$APT_WAIT"

for i in $(seq 1 60); do
  curl -fsS -o /dev/null --max-time 10 "$PROVISION_URL" && break
  echo "waiting for the network ($i)..."; sleep 10
done

ok=0
for attempt in 1 2 3; do
  echo "-- provisioning, attempt $attempt --"
  runuser -l "$DESKTOP_USER" -c "set -o pipefail; curl -fsSL '$PROVISION_URL' | bash" || true
  if curl -fsS -o /dev/null --max-time 10 http://localhost:3000 && \
     grep -qs startx "/home/$DESKTOP_USER/.bash_profile"; then
    ok=1; break
  fi
  sleep 30
done

rm -f "$APT_WAIT"
if [ "$ok" = 1 ]; then
  echo "== provisioning done; erasing setup Wi-Fi and preparing for the new owner =="
  systemctl disable family-dashboard-provision.service
  rm -f "$UNIT"
  systemctl daemon-reload
  flags="--yes --reboot"; [ "$SSH_OFF" = 1 ] && flags="$flags --ssh-off"
  # Ends by rebooting into the setup guide (Wi-Fi first)
  runuser -l "$DESKTOP_USER" -c "bash /opt/family-dashboard/scripts/prepare-image.sh $flags" && exit 0
  echo "!! prepare-image.sh failed; rebooting anyway"
  systemctl reboot
else
  echo "!! provisioning didn't finish; it will try again on the next boot"
  exit 1
fi
