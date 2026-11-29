#!/usr/bin/env bash
# =============================================================================
# services/iwd-config.sh — Configure iwd MAC randomization
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "iwd Configuration"

if ! is_installed iwd; then
  warn "iwd package not installed — skipping"
  exit 0
fi
if ! unit_exists_system iwd.service; then
  warn "iwd.service unit not found — skipping"
  exit 0
fi

msg "Setting up MAC address randomization..."

sudo mkdir -p /etc/iwd
if [[ -f /etc/iwd/main.conf && ! -f /etc/iwd/main.conf.bak ]]; then
  sudo cp -a /etc/iwd/main.conf /etc/iwd/main.conf.bak
  ok "Backed up /etc/iwd/main.conf"
fi

# NetworkManager can manage Wi-Fi itself, so let iwd do it only when NM is not
# active. Override auto-detection with COZY_IWD_NETWORK_CONFIGURATION=true|false.
IWD_NETWORK_CONFIGURATION="${COZY_IWD_NETWORK_CONFIGURATION:-auto}"
case "$IWD_NETWORK_CONFIGURATION" in
  auto)
    if systemctl is-active --quiet NetworkManager.service 2>/dev/null; then
      IWD_NETWORK_CONFIGURATION=false
    else
      IWD_NETWORK_CONFIGURATION=true
    fi
    ;;
  true|false) ;;
  *)
    die "COZY_IWD_NETWORK_CONFIGURATION must be auto, true, or false"
    ;;
esac

sudo tee /etc/iwd/main.conf > /dev/null <<EOF
[General]
AddressRandomization=network
AddressRandomizationOnScan=true
EnableNetworkConfiguration=$IWD_NETWORK_CONFIGURATION

[Network]
NameResolvingServices=systemd
EnableIPv6=true
EOF
ok "Wrote /etc/iwd/main.conf (network configuration: $IWD_NETWORK_CONFIGURATION)"

# Restart when running live; enable for first boot inside arch-chroot.
if systemctl is-system-running &>/dev/null; then
  sudo systemctl restart iwd.service && ok "iwd restarted" || warn "Could not restart iwd.service"
else
  sudo systemctl enable iwd.service && ok "iwd enabled for first boot" || warn "Could not enable iwd.service"
fi
