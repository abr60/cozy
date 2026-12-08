#!/usr/bin/env bash
# =============================================================================
# hardware/battery-charge-threshold.sh — Enable UPower charge threshold on BAT0
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Battery Charge Threshold"

if ! has_battery; then
  warn "No battery detected — skipping charge threshold"
  exit 0
fi

if ! command -v busctl &>/dev/null; then
  warn "busctl not found — skipping charge threshold"
  exit 0
fi

device="/org/freedesktop/UPower/devices/battery_BAT0"

supported=$(busctl get-property org.freedesktop.UPower "$device" \
  org.freedesktop.UPower.Device ChargeThresholdSupported 2>/dev/null | awk '{print $2}') || true
if [[ "${supported:-}" != "true" ]]; then
  warn "Battery does not report UPower charge-threshold support — skipping"
  exit 0
fi

busctl call org.freedesktop.UPower "$device" \
  org.freedesktop.UPower.Device EnableChargeThreshold b true

start=$(cat /sys/class/power_supply/BAT0/charge_control_start_threshold 2>/dev/null || true)
end=$(cat /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null || true)
if [[ "$start" == "75" && "$end" == "80" ]]; then
  ok "Charge threshold enabled (start=${start}% end=${end}%)"
else
  warn "Threshold call sent, but sysfs reports start='${start:-?}' end='${end:-?}' (expected 75/80)"
fi

echo "Charge to 100% once (then re-enable limit):"
echo "  busctl call org.freedesktop.UPower $device org.freedesktop.UPower.Device EnableChargeThreshold b false"
echo "  # after charging is done, re-enable the limit:"
echo "  busctl call org.freedesktop.UPower $device org.freedesktop.UPower.Device EnableChargeThreshold b true"
echo "  # verify after each command:"
echo "  cat /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold"
