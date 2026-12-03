#!/usr/bin/env bash
# One-time bootstrap for a FRESH Raspberry Pi OS install — takes it from a
# blank OS to a fully working, auto-starting GlanceBook kiosk.
#
# Run this by hand, once, when setting up a new Pi:
#   bash scripts/provision-pi.sh
# or, before the repo is even cloned yet:
#   curl -fsSL https://raw.githubusercontent.com/RuntyBeatle36/family-dashboard/main/scripts/provision-pi.sh | bash
#
# Idempotent — every step checks whether it's already done before acting,
# so it's safe to re-run (e.g. if it's interrupted, or to pick up new steps
# added here later).
#
# NOT wired into the app's automatic self-update flow (that's
# scripts/system-update.sh, run by /api/update-apply after every git pull)
# — this script is never invoked by the running app itself, only by a human
# setting up new hardware. Running it again on an already-provisioned Pi is
# safe (everything it does is check-before-act) but pointless.
#
# Assumes Raspberry Pi OS (Debian/apt-based) with the desktop + Openbox
# environment, matching how the currently-deployed Pi is actually set up
# (see system/glancebook.service, system/openbox-autostart) — not the older
# LightDM/chromium-browser instructions previously in the README.

set -uo pipefail

REPO_URL="https://github.com/RuntyBeatle36/family-dashboard.git"
REPO_DIR="$HOME/glancebook"
[ -d "$HOME/family-dashboard/.git" ] && REPO_DIR="$HOME/family-dashboard"   # set up before the rename
PIPER_RELEASE="2023.11.14-2"
PIPER_VOICE_BASE="https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium"

echo "== GlanceBook: provisioning this Pi =="
echo

# ── 1. Node.js (v22.5+ required — node:sqlite doesn't exist before that) ──
NODE_MAJOR="$(command -v node >/dev/null 2>&1 && node -e 'console.log(process.versions.node.split(".")[0])' || echo 0)"
if [ "$NODE_MAJOR" -lt 22 ]; then
  echo "-- Installing Node.js 24.x --"
  curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -
  sudo apt-get install -y nodejs
else
  echo "-- Node.js already installed ($(node -v)), skipping --"
fi

# ── 2. Clone the repo (skip if already present) ─────────────────────
if [ ! -d "$REPO_DIR/.git" ]; then
  echo "-- Cloning repo to $REPO_DIR --"
  git clone "$REPO_URL" "$REPO_DIR"
else
  echo "-- Repo already present at $REPO_DIR, skipping clone --"
fi
cd "$REPO_DIR"

# ── 3. App dependencies ──────────────────────────────────────────────
echo "-- npm install --"
npm install --omit=dev

# ── 4. Piper (TTS) — standalone binary + voice model, not an apt package ──
if [ ! -x "$REPO_DIR/piper/piper" ]; then
  echo "-- Installing Piper (TTS engine) --"
  ARCH="$(uname -m)"
  case "$ARCH" in
    aarch64) PIPER_ASSET="piper_linux_aarch64.tar.gz" ;;
    armv7l)  PIPER_ASSET="piper_linux_armv7l.tar.gz" ;;
    x86_64)  PIPER_ASSET="piper_linux_x86_64.tar.gz" ;;
    *)
      echo "!! Unrecognized architecture '$ARCH' — skipping Piper install."
      echo "!! Read Aloud won't work until it's installed manually (see README)."
      PIPER_ASSET=""
      ;;
  esac
  if [ -n "$PIPER_ASSET" ]; then
    curl -fsSL -o /tmp/piper.tar.gz \
      "https://github.com/rhasspy/piper/releases/download/$PIPER_RELEASE/$PIPER_ASSET"
    tar -xzf /tmp/piper.tar.gz -C "$REPO_DIR"
    rm -f /tmp/piper.tar.gz
    chmod +x "$REPO_DIR/piper/piper"
  fi
else
  echo "-- Piper binary already present, skipping --"
fi
if [ -x "$REPO_DIR/piper/piper" ] && [ ! -f "$REPO_DIR/piper/en_US-lessac-medium.onnx" ]; then
  echo "-- Downloading default voice model (en_US-lessac-medium) --"
  curl -fsSL -o "$REPO_DIR/piper/en_US-lessac-medium.onnx" "$PIPER_VOICE_BASE/en_US-lessac-medium.onnx"
  curl -fsSL -o "$REPO_DIR/piper/en_US-lessac-medium.onnx.json" "$PIPER_VOICE_BASE/en_US-lessac-medium.onnx.json"
else
  echo "-- Voice model already present (or Piper unavailable), skipping --"
fi

# ── 5. First-run setup guide on a brand-new install ────────────────
# Only when there's no database yet — re-running this on a Pi that's
# already in use must never drop it back into setup.
if [ ! -f "$REPO_DIR/db/dashboard.db" ]; then
  mkdir -p "$REPO_DIR/db"
  date -u +%FT%TZ > "$REPO_DIR/db/first-run"
fi

# ── 5b. Kiosk session: tty1 autologin → startx → Openbox → Chromium ──
# Stock Raspberry Pi OS boots to its own desktop (LightDM + labwc), which
# never reads ~/.config/openbox/autostart, so the kiosk wouldn't launch.
# Switch to the console-autologin + startx setup the rest of the scripts
# expect (scripts/kiosk-display.sh can then move it to Wayland/labwc).
# Skipped if a session line is already in place (an already-set-up Pi).
PROFILE_FILE="$HOME/.bash_profile"
if ! grep -qsE 'startx|family-dashboard wayland kiosk' "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; then
  echo "-- Setting up the kiosk session (console autologin + Openbox) --"
  sudo apt-get install -y --no-install-recommends \
    xserver-xorg xinit openbox x11-xserver-utils chromium alsa-utils
  if command -v raspi-config >/dev/null 2>&1; then
    sudo raspi-config nonint do_boot_behaviour B2   # console, auto-login
  else
    sudo systemctl set-default multi-user.target
    sudo mkdir -p /etc/systemd/system/getty@tty1.service.d
    printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin %s --noclear %%I $TERM\n' "$(id -un)" |
      sudo tee /etc/systemd/system/getty@tty1.service.d/autologin.conf >/dev/null
  fi
  # bash reads ~/.bash_profile instead of ~/.profile when it exists, so keep
  # ~/.profile's settings by sourcing it first.
  if [ ! -f "$PROFILE_FILE" ]; then
    printf '[ -f ~/.profile ] && . ~/.profile\n' > "$PROFILE_FILE"
  fi
  cat >> "$PROFILE_FILE" <<'EOF'

# GlanceBook kiosk: start the desktop on the touchscreen's console
if [ -z "$DISPLAY" ] && [ "$(tty)" = /dev/tty1 ]; then
  startx
fi
EOF
  # startx would otherwise pick the image's default session manager
  [ -f "$HOME/.xinitrc" ] || printf 'exec openbox-session\n' > "$HOME/.xinitrc"
else
  echo "-- Kiosk session already set up, skipping --"
fi
mkdir -p "$HOME/.config/openbox"   # so system-update.sh can install the autostart

# Branded boot screen (logo instead of rainbow square + boot text)
bash "$REPO_DIR/scripts/boot-splash.sh" || echo "!! Boot screen setup failed, continuing (the dashboard works without it)"

# Kiosk browser policy: no "Save password?" (e.g. after typing the Wi-Fi
# password in the setup guide), autofill, translate or sign-in pop-ups
if ! cmp -s "$REPO_DIR/system/chromium-policy.json" /etc/chromium/policies/managed/glancebook.json; then
  echo "-- Installing the kiosk browser policy --"
  sudo install -D -m 644 "$REPO_DIR/system/chromium-policy.json" /etc/chromium/policies/managed/glancebook.json
  sudo rm -f /etc/chromium/policies/managed/family-dashboard.json   # pre-rename copy
fi

# ── 6. System packages + kiosk autostart ────────────────────────────
# Reuses the same script the in-app self-update flow runs, so there's one
# source of truth for "what a correctly-configured Pi looks like." Runs as
# the desktop user here, so it can install the kiosk autostart in this
# account's home (the app account can't, later).
bash "$REPO_DIR/scripts/system-update.sh"

# ── 6b. The app's own account, the system pieces, and the service ───
# Moves the app to /opt/glancebook under the `glancebook` account and
# installs the package helper, sudoers/polkit rules and glancebook.service
# for it, then starts it (undoing everything if it doesn't come up).
bash "$REPO_DIR/scripts/setup-app-account.sh"

# ── 7. GPU acceleration (cheap glass/canvas effects only if Chromium is
#      actually hardware-compositing, not silently falling back to software) ──
CONFIG_TXT="/boot/firmware/config.txt"
[ -f "$CONFIG_TXT" ] || CONFIG_TXT="/boot/config.txt" # older Raspberry Pi OS
if [ -f "$CONFIG_TXT" ]; then
  echo "-- Checking GPU config in $CONFIG_TXT --"
  grep -q '^dtoverlay=vc4-kms-v3d' "$CONFIG_TXT" || echo "dtoverlay=vc4-kms-v3d" | sudo tee -a "$CONFIG_TXT" >/dev/null
  grep -q '^gpu_mem=' "$CONFIG_TXT" || echo "gpu_mem=128" | sudo tee -a "$CONFIG_TXT" >/dev/null
else
  echo "!! Couldn't find $CONFIG_TXT — set dtoverlay=vc4-kms-v3d and gpu_mem=128 manually."
fi

echo
echo "== Provisioning done. =="
echo "Dashboard should now be running at http://localhost:3000"
echo "A reboot is recommended so the GPU config and kiosk autostart take effect:"
echo "  sudo reboot"
