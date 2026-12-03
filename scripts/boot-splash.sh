#!/usr/bin/env bash
# Branded boot screen: from power-on to the dashboard, the screen shows the
# GlanceBook logo (system/plymouth/glancebook) instead of the
# rainbow square, Raspberry logos, scrolling boot text and login messages.
#
# Run as the desktop user (it uses sudo), by provision-pi.sh or by hand:
#   bash scripts/boot-splash.sh
# Idempotent; takes effect on the next boot. The slow part (rebuilding the
# initramfs so the splash can start early) only runs when the theme changed.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$REPO_DIR/system/plymouth/glancebook"
DEST=/usr/share/plymouth/themes/glancebook
BOOT=/boot/firmware; [ -d "$BOOT" ] || BOOT=/boot
CMDLINE="$BOOT/cmdline.txt"
CONFIG="$BOOT/config.txt"
SET_THEME=/usr/sbin/plymouth-set-default-theme   # sbin: not on a normal user's PATH

if [ ! -x "$SET_THEME" ]; then
  echo "-- Installing Plymouth (boot screen) --"
  sudo apt-get install -y plymouth plymouth-themes
fi

# ── Theme files ─────────────────────────────────────────────────────
changed=0
if ! sudo diff -rq "$SRC" "$DEST" >/dev/null 2>&1; then
  echo "-- Installing the GlanceBook boot screen --"
  sudo mkdir -p "$DEST"
  sudo cp "$SRC"/* "$DEST"/
  sudo chmod 644 "$DEST"/*
  changed=1
fi
if [ "$("$SET_THEME")" != glancebook ] || [ "$changed" = 1 ]; then
  echo "-- Making it the default (rebuilds the initramfs, about a minute) --"
  sudo "$SET_THEME" -R glancebook >/dev/null
  sudo rm -rf /usr/share/plymouth/themes/family-dashboard   # the theme from before the rename
fi

# ── Kernel command line: splash on, text off ────────────────────────
# One line; console moves to tty3 so kernel text never hits the screen
# (the kiosk's console login on tty1 is unaffected).
if [ -f "$CMDLINE" ]; then
  line="$(head -1 "$CMDLINE")"
  new="$(printf '%s' "$line" | sed -E 's/(^| )console=tty1( |$)/\1console=tty3\2/')"
  for tok in quiet splash plymouth.ignore-serial-consoles logo.nologo vt.global_cursor_default=0 loglevel=3; do
    case " $new " in *" $tok "*) ;; *) new="$new $tok" ;; esac
  done
  if [ "$new" != "$line" ]; then
    echo "-- Updating $CMDLINE (backup: cmdline.txt.bak) --"
    sudo cp "$CMDLINE" "$CMDLINE.bak"
    printf '%s\n' "$new" | sudo tee "$CMDLINE" >/dev/null
  fi
fi

# ── No rainbow square from the firmware ─────────────────────────────
if [ -f "$CONFIG" ] && ! grep -q '^disable_splash=1' "$CONFIG"; then
  echo "disable_splash=1" | sudo tee -a "$CONFIG" >/dev/null
fi

# ── Keep the splash on screen until the dashboard draws over it ─────
sudo mkdir -p /etc/systemd/system/plymouth-quit.service.d
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/plymouth quit --retain-splash\n' |
  sudo tee /etc/systemd/system/plymouth-quit.service.d/glancebook.conf >/dev/null
sudo rm -f /etc/systemd/system/plymouth-quit.service.d/family-dashboard.conf   # pre-rename copy

# ── Quiet console autologin (no "login:" / issue text flashing by) ──
AUTOLOGIN=/etc/systemd/system/getty@tty1.service.d/autologin.conf
if [ -f "$AUTOLOGIN" ]; then
  user="$(grep -oE -- '--autologin [^ ]+' "$AUTOLOGIN" | awk '{print $2}' | head -1)"
  if [ -n "$user" ]; then
    printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin %s --skip-login --nonewline --noissue --noclear %%I $TERM\n' "$user" |
      sudo tee /etc/systemd/system/getty@tty1.service.d/zz-glancebook-quiet.conf >/dev/null
    sudo rm -f /etc/systemd/system/getty@tty1.service.d/zz-family-dashboard-quiet.conf   # pre-rename copy
  fi
fi
touch "$HOME/.hushlogin"   # no "Linux ... / last login" banner
# startx's own messages off the screen too (they're in Xorg's log anyway)
for f in "$HOME/.bash_profile" "$HOME/.profile"; do
  [ -f "$f" ] && sed -i -E 's/^([[:space:]]*)startx[[:space:]]*$/\1startx >\/dev\/null 2>\&1/' "$f"
done

sudo systemctl daemon-reload
echo "-- Boot screen ready (shows from the next boot) --"
