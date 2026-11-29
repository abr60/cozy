#!/usr/bin/env bash
# =============================================================================
# services/reload.sh — Reload Hyprland and restart key components
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Reloading UI"

# A TTY install has no Hyprland socket; skip the live reload instead of erroring.
if command -v hyprctl &>/dev/null; then
  hyprctl reload 2>/dev/null && ok "Hyprland reloaded" || warn "Hyprland not running — skipping"
else
  warn "hyprctl not found — skipping Hyprland reload"
fi

# Restart Waybar
if pgrep -x waybar &>/dev/null; then
  pkill waybar 2>/dev/null || true
  sleep 0.5
  # Launch in the background, then verify the process actually came back.
  # `cmd &disown && ok` would report success from `disown` even if cmd failed.
  uwsm-app -- waybar >/dev/null 2>&1 &
  disown
  sleep 0.5
  if pgrep -x waybar &>/dev/null; then
    ok "Waybar restarted"
  else
    warn "Waybar failed to restart"
  fi
else
  warn "Waybar not running — skipping"
fi

# Restart Walker
if command -v walker &>/dev/null; then
  pkill walker 2>/dev/null || true
  ok "Walker stopped (will restart on next invoke)"
fi

ok "UI reload complete"
