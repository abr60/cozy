#!/usr/bin/env bash
# =============================================================================
# hardware/wifi-powersave.sh — Disable WiFi powersave on AC, enable on battery
# Uses udev rules to react to power supply changes automatically
# T14 Gen 2 specific — only runs if battery is present
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "WiFi Powersave Rules"

if ! has_battery; then
  warn "No battery detected — skipping WiFi powersave rules"
  exit 0
fi

RULES_FILE="/etc/udev/rules.d/99-wifi-powersave.rules"
COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"
WIFI_BIN="$COZY_DIR/bin/wifi-powersave"

DESIRED_RULES=$(cat << EOF
SUBSYSTEM=="power_supply", ATTR{type}=="Mains", ATTR{online}=="0", RUN+="/usr/bin/systemd-run --no-block --collect --unit=cozy-wifi-powersave-on $WIFI_BIN on"
SUBSYSTEM=="power_supply", ATTR{type}=="Mains", ATTR{online}=="1", RUN+="/usr/bin/systemd-run --no-block --collect --unit=cozy-wifi-powersave-off $WIFI_BIN off"
EOF
)

# Compare content, not just existence: COZY_DIR may have changed since install.
if [[ -f "$RULES_FILE" ]] && [[ "$(sudo cat "$RULES_FILE" 2>/dev/null)" == "$DESIRED_RULES" ]]; then
  ok "WiFi powersave rules already current — skipping"
  exit 0
fi

printf '%s\n' "$DESIRED_RULES" | sudo tee "$RULES_FILE" > /dev/null
sudo udevadm control --reload
sudo udevadm trigger --subsystem-match=power_supply

ok "WiFi powersave rules installed"
ok "WiFi will disable powersave on AC, enable on battery"
