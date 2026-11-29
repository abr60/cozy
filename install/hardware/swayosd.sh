#!/usr/bin/env bash
# =============================================================================
# hardware/swayosd.sh — Enable SwayOSD server service
# Provides on-screen display for volume/brightness changes
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "SwayOSD"

if ! systemctl --user show --property=Version &>/dev/null; then
  warn "User systemd bus unavailable — skipping user service setup"
  exit 0
fi

systemctl --user daemon-reload || warn "User systemd daemon-reload failed"
enable_user_service swayosd-server.service
