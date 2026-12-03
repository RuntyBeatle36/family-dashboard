// Internal names for this unit (the server's copy of scripts/names.sh).
// Units set up before the rename to GlanceBook (December 2026) keep their
// original "family-dashboard" names, including their Tailscale name, which
// the family's phones already use; units set up since use "glancebook".
const fs = require('fs');

const LEGACY = fs.existsSync('/etc/family-dashboard') || fs.existsSync('/opt/family-dashboard');
const SLUG = LEGACY ? 'family-dashboard' : 'glancebook';

module.exports = {
  LEGACY,
  SLUG,
  ETC_DIR: `/etc/${SLUG}`,
  TAILSCALE_HOSTNAME: SLUG,
};
