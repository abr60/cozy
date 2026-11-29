#!/usr/bin/env bash
# =============================================================================
# services/animation-refresh.sh — Point animations.lua at the fast preset
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Animation Refresh"

if ! ln -sfn --relative "$HOME/.config/hypr/animations/fast.lua" "$HOME/.config/hypr/animations.lua"; then
  warn "Could not link animations.lua — skipping"
  exit 0
fi

if command -v hyprctl &>/dev/null; then
  hyprctl reload >/dev/null 2>&1 || true
else
  warn "hyprctl not found — skipping Hyprland reload"
fi
