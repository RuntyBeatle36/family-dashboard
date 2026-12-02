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
# GitHub as `user`, and reboots into the dashboard. If provisioning fails
# (e.g. no Wi-Fi yet), the service tries again on every boot until it works.
# Progress: /var/log/family-dashboard-provision.log
set -u

DESKTOP_USER=user
SELF=/boot/firmware/firstboot-provision.sh
UNIT=/etc/systemd/system/family-dashboard-provision.service
LOG=/var/log/family-dashboard-provision.log
PROVISION_URL=https://raw.githubusercontent.com/RuntyBeatle36/family-dashboard/main/scripts/provision-pi.sh
APT_WAIT=/etc/apt/apt.conf.d/90family-dashboard-lock-wait

if [ "${1:-}" != run ]; then
  # Called by cloud-init: install and start the service, don't block boot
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
  echo "== provisioning done, rebooting into the dashboard =="
  systemctl disable family-dashboard-provision.service
  rm -f "$UNIT"   # this script stays on the boot partition, unused
  systemctl daemon-reload
  systemctl reboot
else
  echo "!! provisioning didn't finish; it will try again on the next boot"
  exit 1
fi
