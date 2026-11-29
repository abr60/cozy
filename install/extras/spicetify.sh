#!/usr/bin/env bash
# install/extras/spicetify.sh — Apply the Cozy Spicetify theme to Spotify
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Spicetify"

THEME_DIR="$HOME/.config/spicetify/Themes/caelestia"
TEMPLATE_DIR="$HOME/.config/matugen/templates"

[[ -f "$THEME_DIR/user.css" ]] || die "user.css is missing in $THEME_DIR"
[[ -f "$TEMPLATE_DIR/spicetify.ini" ]] || die "spicetify.ini is missing in $TEMPLATE_DIR"
command -v spicetify &>/dev/null || die "spicetify is not installed — install it before applying the theme"
if ! command -v spotify &>/dev/null && [[ ! -x /opt/spotify/spotify ]]; then
    die "Spotify is not installed — install it before applying the theme"
fi

FAILED=false
run_spicetify() {
    local label="$1"; shift
    if "$@"; then
        ok "$label"
    else
        warn "$label failed"
        FAILED=true
    fi
}

# Never make /opt/spotify world-writable: Spicetify works from the user's
# config directory, and loosening system directories is both unnecessary and
# a security risk.
msg "Clearing stale Spicetify backups..."
run_spicetify "spicetify restore backup" spicetify restore backup
run_spicetify "spicetify clear" spicetify clear

msg "Applying the caelestia theme..."
run_spicetify "spicetify config" spicetify config current_theme caelestia color_scheme caelestia inject_css 1 replace_colors 1
run_spicetify "spicetify backup apply" spicetify backup apply

if $FAILED; then
    err "Spicetify pipeline had errors — theme may not be applied"
    exit 1
fi
ok "Spicetify pipeline successfully initialized."
