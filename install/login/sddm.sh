#!/usr/bin/env bash
# =============================================================================
# install/login/sddm.sh — Install SDDM with autologin into Hyprland via uwsm
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "SDDM Display Manager"

TARGET_USER="${SUDO_USER:-${USER:-$(whoami)}}"

# ─── Install SDDM ─────────────────────────────────────────────────────────────
# ensure_installed takes a single package, so call it once per package.
for pkg in sddm qt6-svg qt6-virtualkeyboard qt6-multimedia-ffmpeg; do
  ensure_installed "$pkg"
done

# ─── Wayland config ───────────────────────────────────────────────────────────
sudo mkdir -p /etc/sddm.conf.d

sudo tee /etc/sddm.conf.d/10-wayland.conf > /dev/null << 'EOF'
[General]
DisplayServer=wayland

[Wayland]
CompositorCommand=uwsm start hyprland
EOF
ok "Wayland config written"

# ─── Autologin ────────────────────────────────────────────────────────────────
sudo tee /etc/sddm.conf.d/20-autologin.conf > /dev/null << EOF
[Autologin]
User=$TARGET_USER
Session=hyprland-uwsm
EOF
ok "Autologin configured for $TARGET_USER"

# ─── Disable competing display managers ──────────────────────────────────────
for unit in greetd.service ly.service; do
  if unit_exists_system "$unit"; then
    sudo systemctl disable --now "$unit" 2>/dev/null && ok "Disabled $unit" || warn "Could not disable $unit"
  fi
done

while IFS= read -r unit; do
  [[ -n "$unit" ]] || continue
  sudo systemctl disable --now "$unit" 2>/dev/null && ok "Disabled $unit" || warn "Could not disable $unit"
done < <(systemctl list-unit-files --no-legend --plain 'ly@*.service' 2>/dev/null | awk '{print $1}')

# ─── Enable SDDM ──────────────────────────────────────────────────────────────
sudo systemctl enable sddm.service
ok "SDDM enabled — will start on next reboot"
