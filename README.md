# GlanceBook

A locally-hosted, wall-mounted calendar and dashboard for Raspberry Pi. Serves a touch-friendly web app to the attached screen and any phone on your home WiFi. No cloud account, no internet dependency except an optional weather fetch.

> **Names on older units.** GlanceBook was called Family Dashboard until
> December 2026. Units set up before then keep their original internal
> names: `/opt/family-dashboard`, the `fdash` account, `dashboard.service`,
> `/etc/family-dashboard`, and `family-dashboard` on Tailscale. They still
> get every update; the scripts and server detect which names a unit has
> (`scripts/names.sh`, `names.js`). Paths below use the new names.

## Features

- **Clock & date** — large, readable from across the room
- **Weather** — Open-Meteo (free, no API key), hardcoded to Corpus Christi TX
- **Grocery list** — add, check off, bulk-clear; live-updates across devices
- **Bulletin board** — post short notes from any phone on WiFi
- **Events / reminders** — upcoming events with date & optional time

## Tech stack

- Node.js + Express backend
- Plain HTML/CSS/JS frontend (no frameworks)
- SQLite via Node's built-in `node:sqlite` (requires Node 22.5+)
- PWA (Add to Home Screen on iOS & Android)

---

## Development (on any machine)

```bash
cd ~/git-projects/family-dashboard
npm install
npm run dev      # uses node --watch for auto-restart
```

Open `http://localhost:3000` in your browser.

---

## Deploy on Raspberry Pi

### New hardware — one script

```bash
curl -fsSL https://raw.githubusercontent.com/RuntyBeatle36/family-dashboard/main/scripts/provision-pi.sh | bash
sudo reboot
```

Assumes a fresh Raspberry Pi OS install (desktop + Openbox) logged in as a
user named `user`, matching `system/glancebook.service`'s `User=`/
`WorkingDirectory=`. This installs Node.js, clones the repo to
`~/glancebook`, installs Piper (TTS) + a default voice, sets up the
`glancebook.service` systemd unit (auto-start on boot, auto-restart on
crash), installs the sudoers rule the in-app self-update flow needs (see
below), sets up the Openbox kiosk autostart, and configures the GPU/display
settings covered in the rest of this section. Idempotent — safe to re-run
on an already-provisioned Pi.

`scripts/provision-pi.sh` is **not** part of the automatic self-update flow
(that's `scripts/system-update.sh`, run after every `git pull` via the
in-app updater) — it's a one-time bootstrap you run by hand on new
hardware, and never runs itself.

Find the Pi's local IP to reach it from a phone (`http://<PI_IP>:3000`):

```bash
hostname -I
```

### What it sets up, in more detail

**Systemd service** (auto-start on boot) — `system/glancebook.service`,
installed to `/etc/systemd/system/`. Enabled + started once during
provisioning; every later `git pull` reinstalls it automatically only if
its content actually changed.

**Sudoers rule** — `system/glancebook.sudoers`, installed to
`/etc/sudoers.d/glancebook`. Grants passwordless access to just
two commands: `/usr/local/sbin/glancebook-apt` (a root-owned helper
that installs Debian packages **by name only**, refusing apt options, paths
and `.deb` files, which a bare `apt-get install -y *` rule would allow and
which would amount to root) and ending the desktop session for Exit to
Terminal. `glancebook.service` is deliberately not installable by the app
(the app folder is app-writable), so service-file changes need
`setup-app-account.sh` re-run by hand.

**The app runs as its own account.** `scripts/setup-app-account.sh` (run by
`provision-pi.sh`, or by hand as the desktop user) creates a `glancebook` system
account, moves the app to `/opt/glancebook` (leaving
`~/glancebook` as a link), and installs the sudoers rule, polkit rule
and service file scoped to `glancebook` only, so the kiosk browser and anything
else running as the desktop login get none of these permissions. It checks
the dashboard comes back and undoes everything if not. SSH is unchanged:
`ssh user@glancebook` over Tailscale, or `ssh user@glancebook.local`
at home.
**A Pi set up before this keeps the old, broader rule until
`bash ~/glancebook/scripts/setup-app-account.sh` is run once, then
`sudo bash /opt/glancebook/scripts/harden-pi.sh`.**

**GPU acceleration** (Pi 4/5, 2GB+) — the dashboard leans on
`backdrop-filter: blur()` (glass panels) and a full-screen animated canvas.
Both are cheap *if* Chromium is actually GPU-compositing them, and very
expensive if it silently falls back to software rendering — same look
either way, very different performance.

- `dtoverlay=vc4-kms-v3d` in `/boot/firmware/config.txt` (full KMS driver)
- `gpu_mem=128` (2GB Pi 4 defaults too low for a compositing-heavy page)
- After it's running, open `chromium --kiosk chrome://gpu` once and check
  rasterization/compositing say "Hardware accelerated" — if they say
  "Software only", fix that before assuming the app itself is slow.

**Kiosk autostart + screen blanking** — `system/openbox-autostart`,
installed to `~/.config/openbox/autostart`. Launches Chromium in kiosk mode
with `--autoplay-policy=no-user-gesture-required` (without it, Chromium
blocks all audio — startup chime, alert beeps, TTS — until the very first
tap, since kiosk mode never gets an initial user gesture the way a normal
browser tab would), disables screen blanking/DPMS, hides the mouse cursor
via `unclutter`, and sets the display resolution.

### Optional: Wayland kiosk (recommended on Pi 4/5)

By default the kiosk runs Chromium on X11 + Openbox. On a Pi 4/5 it can
instead run on Wayland under `labwc` (the compositor Raspberry Pi OS itself
now defaults to), where Chromium composites straight to the screen through
the GPU rather than through the X server — usually smoother glass blur and
weather animation at lower CPU. Same app and same Chromium flags; only the
display stack underneath changes. Run by hand on the Pi:

```bash
bash scripts/kiosk-display.sh wayland   # then: sudo reboot
bash scripts/kiosk-display.sh status
bash scripts/kiosk-display.sh x11       # switch back, then reboot
```

It installs `labwc` + `wlr-randr`, installs `system/labwc-autostart` to
`~/.config/labwc/autostart` (the Wayland counterpart of the Openbox
autostart; kept in sync by the self-updater from then on), and swaps the
one-shot `startx` in your login profile for an equivalent one-shot `labwc`
(backing the profile up to `*.dashboard-bak` first). Exit to Terminal works
in both modes. Compare before/after with Settings ▸ Debug Tools ▸
Graphics Benchmark. If the screen stays black after switching, SSH in and run
`bash scripts/kiosk-display.sh x11 && sudo reboot`.

---

## First-run setup guide

A brand-new dashboard opens a full-screen, touch-friendly setup guide
instead of the dashboard: **Wi-Fi** (pick a network, type the password on the
on-screen keyboard) → **ZIP code** (sets weather, alerts and the Pi's time
zone; "Don't know your ZIP code?" finds it from city and state) and clock
style → **screen tuning** (runs the graphics benchmark and applies the best
settings, or skip) → done, with an offer to set up phone access. On a Pi 4
(or Pi 400 / Compute Module 4) the screen-tuning step is left out: it's
already benchmarked, so setup just applies Frosted Glass Off and Animated
Sky Full. Everything stays changeable in Settings, including **📶 Wi-Fi**.

It only appears in first-run mode (`db/first-run`), which is turned on by a
fresh `provision-pi.sh` install, `prepare-image.sh`, or **Settings ▸ Reset**
(an Advanced setting; tap the version number at the bottom of Settings 7
times to show it). Reset erases events, to-dos, bulletin, settings, the Phone Link code and
the Tailscale connection (optionally saved Wi-Fi too), keeping a backup copy
in the home folder. Updating an existing dashboard never triggers it.

Wi-Fi and time-zone changes use NetworkManager / timedatectl, allowed for
the dashboard's account by `system/50-glancebook.rules` (polkit), which
`setup-app-account.sh` installs. A Pi set up before this needs that script
run once for Settings ▸ Wi-Fi to work.

## Making a plug-and-play SD card image

Build one "master" Pi, strip it of anything personal, and copy its card.
Every card written from that image boots straight into the setup guide as
its own unique device. No keyboard, SSH or network setup needed.

1. **Build the master.** Flash Raspberry Pi OS (64-bit, with desktop) with
   Raspberry Pi Imager: username `user`, your own Wi-Fi, SSH on. Boot it,
   run the provisioning script (see *Deploy on Raspberry Pi*), reboot, and
   check the dashboard works. On a Pi 4/5, optionally switch to Wayland.
2. **Prepare it** (on the Pi, last thing you do):
   `bash scripts/prepare-image.sh`. It erases dashboard data, this Pi's
   Tailscale identity, saved Wi-Fi, SSH host keys and the machine ID (each
   copy regenerates its own), optionally your SSH keys + SSH itself, then
   powers off. **Don't boot this card again before copying it.**
   Each copy also gets its **own random login password** on first boot (no
   shared password across units). It's shown only on that unit's screen, in
   Settings ▸ Debug Tools ▸ Device Login, and saved in `~/.device-password`.
   It's also what `sudo` asks for: the script removes the passwordless
   sudo-for-everything rule Raspberry Pi Imager adds for `user`.
3. **Copy the card to an image file** on Windows with
   [Win32 Disk Imager](https://sourceforge.net/projects/win32diskimager/):
   choose a file name like `glancebook.img`, then **Read**.
4. **Shrink it** (and make it fill any card size on first boot) with
   [PiShrink](https://github.com/Drewsif/PiShrink) in WSL Ubuntu:
   ```bash
   wget https://raw.githubusercontent.com/Drewsif/PiShrink/master/pishrink.sh
   sudo bash pishrink.sh -z /mnt/c/path/to/glancebook.img
   ```
5. **Write new cards** with Raspberry Pi Imager: *Choose OS ▸ Use custom* ▸
   the `.img.gz`. **Skip** Imager's "OS customisation" (it would overwrite
   the prepared setup). First boot expands the card and restarts once, then
   the setup guide appears.

## Remote access

People can view, add and edit **calendar events only** from
anywhere: they scan a QR code or open a link, with no app or account. You
get SSH to the Pi from anywhere too.

Setup is a guided, step-by-step screen written for non-technical owners:
**Settings ▸ Phone Link ▸ Set Up Phone Link**. It works
on the wall screen itself; every link is shown as a QR code to scan with a
phone, and each step advances by itself once it's done on the phone:

1. **Connect this dashboard.** Scan, then sign in to Tailscale with a
   Google, Apple or Microsoft account (creates a free account; one time).
2. **Turn on Phone Link.** Creates the Phone Link code and the public link.
   The first time, Tailscale asks once to allow public links.
3. *(Optional, shown afterwards)* **Never sign in again.** Turn off
   Tailscale's key expiry for the Pi. If skipped, Tailscale signs the Pi out
   about every 6 months; an amber badge on the main screen appears two weeks
   before (and if the link is ever paused), and tapping it walks through the
   two-tap re-sign-in.

Then the screen shows a QR code people scan (it signs them straight
in), the link to copy/share, and the code (e.g. `K7QM-4XPD`). *Make a new
code* signs everyone out; *Turn off Phone Link* takes it down.

**On phones:** the Phone Link page is installable (app icon + web app
manifest). After the first sign-in it offers, once, to be added to the home
screen, with short steps for iPhone and a one-tap **Install** where Android
Chrome supports it (a footer button brings the steps back). On the
dashboard, **Settings ▸ Phone Link ▸ Show me how** shows illustrated
step-by-step pictures for iPhone and Android. iPhone home-screen apps don't
share Safari's sign-in, so a signed-in iPhone gets a one-time **home-screen
pass** in its page address (and manifest `start_url`); the icon's first
launch trades it for its own session. Passes are single-use, last 30 days,
and a new Phone Link code cancels them.

How it works:

- **Tailscale is installed by the normal self-update.** `scripts/system-update.sh`
  downloads the official, checksum-verified static binaries into `tailscale/`
  (gitignored) and keeps them current. The dashboard server runs `tailscaled`
  itself, unprivileged, in userspace-networking mode (`tailscale.js`). No
  root, no extra system service.
- **The public link only reaches the calendar.** Funnel points at a second,
  localhost-only server (`remote.js`, port 3001) that serves just the calendar
  page and `/api/calendar`, behind the Phone Link code. The main dashboard (port
  3000: settings, updates, Exit to Terminal) is never reachable from the
  internet. Wrong codes are throttled (5 per device, 30 overall, per 15 minutes).
- **SSH from anywhere:** install Tailscale on your laptop/phone, sign in to the
  same account, then `ssh user@glancebook`. Port 22 reaches the Pi's
  normal SSH server (key login once `harden-pi.sh` has turned passwords off);
  Tailscale SSH is deliberately off, since it could only sign in as the app
  account. The dashboard is also at `http://glancebook:3000` from your
  Tailscale devices.
- Turning Phone Link off (Settings ▸ Phone Link) deletes the code, signs everyone out,
  and takes the public link down.

---

## Security check-up

```bash
sudo bash scripts/harden-pi.sh
```

Audits and tightens the things that matter for a box sitting on your home
network with SSH and a NOPASSWD sudoers rule: enables the `ufw` firewall
(allowing SSH + port 3000, denying everything else inbound), installs
`fail2ban` against SSH brute-forcing, turns on daily unattended security
updates, hardens `sshd_config` (no root login, no empty passwords, and disables
SSH password login — but *only* once it finds a key already in
`~/.ssh/authorized_keys`, so it can never lock you out), re-validates the
app's sudoers rule against the repo's copy, and fixes a
few file permissions. Idempotent, safe to re-run any time.

It never restricts outbound traffic (GitHub/apt/Piper keep working) and
never blocks or disables SSH — deliberately **not** wired into the automatic
self-update flow, since changes like these are exactly the kind you want to
watch happen, not have run silently in the background.

---

## Text-to-speech (Piper)

Alert Read-Aloud uses [Piper](https://github.com/rhasspy/piper) for local,
offline TTS — installed by `scripts/provision-pi.sh` into `piper/` inside
the repo (not via `packages.txt`, since it's a standalone binary + voice
model rather than an apt package). `system/glancebook.service` points
`PIPER_BIN` at that exact path via `Environment=`, since a systemd
service's default `PATH` doesn't include it:

- `PIPER_BIN` (env var, default `piper` i.e. must be on `PATH` if unset — overridden to `piper/piper` by `glancebook.service`) — path to the binary
- `PIPER_MODEL` (env var, default `piper/en_US-lessac-medium.onnx`) — path to the voice model
- `PIPER_LENGTH_SCALE` (env var, default `1.15`) — server-wide default speech rate; higher is slower/clearer, lower is faster. Overridden per-request by the **Speech Rate** slider in Settings ▸ Weather & Alerts (**Reading speed**), which lets you A/B test on the Pi's actual speaker via the **Test Reading Speed** button — no redeploy needed.

To try a different voice (clarity varies noticeably between voices, not
just quality tiers), browse
[huggingface.co/rhasspy/piper-voices](https://huggingface.co/rhasspy/piper-voices)
for other `en_US-*` models, download the `.onnx` + `.onnx.json` pair onto
the Pi, and point `PIPER_MODEL` at it.

---

## PWA — Add to Home Screen

1. Open `http://<PI_IP>:3000` in Chrome (Android) or Safari (iOS)
2. Android: tap the ⋮ menu → **Add to Home screen**
3. iOS: tap the Share button → **Add to Home Screen**

The app will launch fullscreen like a native app.

---

## Backups

Every time the dashboard starts (each update, restart and reboot) it saves a
copy of all its data to `db/backups/dashboard-YYYYMMDD-HHMMSS.db`, keeping
the newest 14. To restore one, use **Settings ▸ Backups** (an Advanced
setting): it lists each backup with what's in it, and Restore (two taps)
brings back the events, to-dos and bulletin posts. Settings and the Phone Link
code are left alone, and the current data is backed up first, so a restore
can be undone. **Reset for a New Owner** and `prepare-image.sh`
delete these backups, since they hold everyone's data.

---

## Updating

Normally automatic: the dashboard checks for updates every 5 minutes and
shows an **Update available** badge — tap it, then **Update Now**, and it
pulls, reinstalls dependencies, reapplies `scripts/system-update.sh`, and
restarts itself.

**Update channels.** Every dashboard follows **Stable** by default, which
only moves when you release. Set your own dashboard to **Testing**
(Settings ▸ Debug Tools ▸ Update Channel) to get every push to `main`
straight away. Once you're happy with a change there, release it to every
Stable dashboard:

```bash
bash scripts/release.sh
```

It lists exactly what would go out and asks for a `yes`, then moves the
GitHub `stable` branch up to `main`. If `stable` can't be reached, dashboards
fall back to `main` rather than being stuck.

**Speed check after updates.** The first time a new version runs, the
dashboard measures its frame rate for a few seconds once startup settles.
If it's under 40 FPS it turns the graphics down a step at a time (Frosted
Glass first, then the Animated Sky) and leaves a note in Settings ▸
Graphics.

To update manually from a terminal instead:

```bash
cd ~/glancebook
git pull
npm install --omit=dev
bash scripts/system-update.sh
sudo systemctl restart glancebook.service
```
