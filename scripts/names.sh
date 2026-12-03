# Internal names (folders, account, service, system files), sourced by the
# other scripts:  . "$REPO_DIR/scripts/names.sh"
#
# Units set up before the rename to GlanceBook (December 2026) keep their
# original names, "family-dashboard" / `fdash` / dashboard.service, and still
# get every update; units set up since use "glancebook". Each unit is
# detected from what's actually on it, so the same scripts work on both.
# names.js is the server's copy of this.

if [ -e /etc/family-dashboard ] || [ -d /opt/family-dashboard ] || id fdash >/dev/null 2>&1; then
  SLUG=family-dashboard
  APP_USER=fdash
  SERVICE=dashboard.service
  SUDOERS_FILE=/etc/sudoers.d/dashboard-system-update
else
  SLUG=glancebook
  APP_USER=glancebook
  SERVICE=glancebook.service
  SUDOERS_FILE=/etc/sudoers.d/glancebook
fi
APP_DIR=/opt/$SLUG                       # the app (a git checkout), owned by APP_USER
APP_HOME=/var/lib/$SLUG                  # APP_USER's home
ETC_DIR=/etc/$SLUG                       # desktop-user, device-password
APT_HELPER=/usr/local/sbin/$SLUG-apt     # the one root command the app may run
POLKIT_FILE=/etc/polkit-1/rules.d/50-$SLUG.rules
PLYMOUTH_THEME=$SLUG
SERVICE_FILE=/etc/systemd/system/$SERVICE
