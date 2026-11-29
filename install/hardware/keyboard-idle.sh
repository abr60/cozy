#!/usr/bin/env bash
# =============================================================================
# hardware/keyboard-idle.sh — Install the keyboard-idle systemd user service
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Keyboard Idle"

if ! has_battery; then
  warn "No battery detected — skipping keyboard idle"
  exit 0
fi

INSTALL_DIR="${INSTALL_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)}"
COZY_PATH="${COZY_PATH:-$HOME/.local/share/Cozy}"
SERVICE_SRC="$INSTALL_DIR/config/systemd/user/keyboard-idle.service"
SERVICE_DEST="$HOME/.config/systemd/user/keyboard-idle.service"

if [[ ! -f "$SERVICE_SRC" ]]; then
  die "Keyboard-idle service source not found: $SERVICE_SRC"
fi

# Expand the unit template against the active Cozy path, not the compatibility
# symlink, so alternate COZY_PATH installs point at their own bin directory.
# Stow links ~/.config/systemd into the repo; writing through that symlink would
# modify tracked files, so unfold it before creating a user-owned unit.
SYSTEMD_DIR="$HOME/.config/systemd"
if [[ -L "$SYSTEMD_DIR" ]]; then
  stow_source="$(readlink -f -- "$SYSTEMD_DIR" 2>/dev/null || true)"
  if [[ -d "$stow_source" ]]; then
    remove_path "$SYSTEMD_DIR"
    mkdir -p "$SYSTEMD_DIR/user"
    for entry in "$stow_source"/*; do
      [[ -e "$entry" || -L "$entry" ]] || continue
      b="$(basename "$entry")"
      [[ "$b" == "user" ]] && continue
      ln -s --relative "$entry" "$SYSTEMD_DIR/$b"
    done
    for entry in "$stow_source"/user/*; do
      [[ -e "$entry" || -L "$entry" ]] || continue
      b="$(basename "$entry")"
      [[ "$b" == "keyboard-idle.service" ]] && continue
      ln -s --relative "$entry" "$SYSTEMD_DIR/user/$b"
    done
    ok "Unfolded stowed user systemd directory"
  fi
fi

mkdir -p "$SYSTEMD_DIR/user"
SERVICE_CONTENT=$(<"$SERVICE_SRC")
SERVICE_CONTENT="${SERVICE_CONTENT//@COZY_PATH@/$COZY_PATH}"
printf '%s\n' "$SERVICE_CONTENT" > "$SERVICE_DEST"
ok "Installed service : $SERVICE_DEST"
ok "ExecStart uses    : $COZY_PATH/bin/keyboard-idle"

# A TTY install may have no user systemd bus; leave the unit in place but do
# not try to enable or start it here.
if ! systemctl --user show --property=Version &>/dev/null; then
  warn "User systemd bus unavailable — unit installed but not enabled/started"
  exit 0
fi

systemctl --user daemon-reload || warn "User systemd daemon-reload failed"

if enable_user_service keyboard-idle.service; then
  ok "Enabled user service : keyboard-idle.service"
else
  warn "Failed to enable keyboard-idle.service (may already be enabled)"
fi

if systemctl --user is-active keyboard-idle.service &>/dev/null; then
  ok "keyboard-idle.service already running"
else
  systemctl --user start keyboard-idle.service \
    && ok "Started keyboard-idle.service" \
    || warn "Could not start keyboard-idle.service"
fi
