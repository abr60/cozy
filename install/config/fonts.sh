#!/usr/bin/env bash
# =============================================================================
# config/fonts.sh — Install custom fonts
# Copies fonts from Cozy/fonts/ to ~/.local/share/fonts
# Rebuilds font cache and sets system monospace font
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Fonts"

COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"
FONT_SOURCE="$COZY_DIR/fonts"
FONT_DEST="$HOME/.local/share/fonts"

if [[ ! -d "$FONT_SOURCE" ]]; then
  warn "Font source not found at $FONT_SOURCE — skipping font installation"
  exit 0
fi

if ! compgen -G "$FONT_SOURCE/*" >/dev/null; then
  warn "Font source directory is empty at $FONT_SOURCE — skipping font installation"
  exit 0
fi

mkdir -p "$FONT_DEST"

msg "Copying fonts to $FONT_DEST..."
cp -rf "$FONT_SOURCE"/. "$FONT_DEST/"
ok "Fonts copied"

# Rebuild font cache
fc-cache -f && ok "Font cache updated"

# Set JetBrains Mono NF as the system monospace font. gsettings needs a session
# bus; skip it on bare TTY installs rather than emitting a misleading warning.
if command -v gsettings &>/dev/null; then
  if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    gsettings set org.gnome.desktop.interface monospace-font-name \
      'JetBrainsMono Nerd Font Mono 11' 2>/dev/null && \
      ok "System monospace font set to JetBrainsMono Nerd Font Mono 11" || \
      warn "Could not set system monospace font via gsettings"
  else
    msg "No session bus available — skipping gsettings monospace font"
  fi
fi

ok "Font installation complete"
