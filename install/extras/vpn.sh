#!/usr/bin/env bash
# install/extras/vpn.sh — Provision WireGuard VPN (sudoers, configs, DNS, Waybar menu)
# =============================================================================

set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

TARGET_USER="${SUDO_USER:-${USER:-$(whoami)}}"
if [[ "$TARGET_USER" == "root" ]]; then
    die "Run Cozy VPN setup as your normal user, not as root."
fi

USER_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
[[ -n "$USER_HOME" && -d "$USER_HOME" ]] || die "Could not resolve home directory for $TARGET_USER"

SCRIPTS_DIR="$USER_HOME/.config/matugen/bin"
STAGING_DIR="$USER_HOME/.config/waybar/assets/vpn-servers"
MENU_DIR="$USER_HOME/.config/waybar/menu"
MENU_FILE="$MENU_DIR/vpn_menu.xml"
ACTION_FILE="$USER_HOME/.config/waybar/modules/network.jsonc"
WG_DIR="/etc/wireguard"
SUDOERS_FILE="/etc/sudoers.d/wireguard-nopasswd"
NM_DROPIN="/etc/NetworkManager/conf.d/systemd-resolved.conf"
RESOLV_CONF="/etc/resolv.conf"
RESOLVED_STUB="/run/systemd/resolve/stub-resolv.conf"

export PATH="$SCRIPTS_DIR:$PATH"

SETUP_OK=true
WARNINGS=0

section "VPN dependencies"
for pkg in wireguard-tools systemd-resolvconf curl; do
    if ! is_installed "$pkg"; then
        if ! ensure_installed "$pkg" || ! is_installed "$pkg"; then
            warn "Could not install required package: $pkg"
            SETUP_OK=false
        fi
    fi
done

section "DNS provider"
if unit_exists_system systemd-resolved.service; then
    enable_system_service systemd-resolved.service
    sudo systemctl start systemd-resolved.service || warn "Could not start systemd-resolved"
else
    warn "systemd-resolved.service not installed — wg-quick DNS will fail"
fi

if systemctl is-active --quiet NetworkManager.service; then
    sudo mkdir -p "$(dirname "$NM_DROPIN")"
    printf '[main]\ndns=systemd-resolved\n' | sudo tee "$NM_DROPIN" >/dev/null
    sudo nmcli general reload || warn "Could not reload NetworkManager; a reboot may be needed"
    ok "NetworkManager delegates DNS to systemd-resolved"
elif systemctl is-active --quiet systemd-networkd.service; then
    ok "systemd-networkd active — resolved receives link DNS automatically"
else
    warn "No active network manager detected; resolved fallback DNS will be used"
fi

if [[ -L "$RESOLV_CONF" ]]; then
    if [[ "$(readlink -f "$RESOLV_CONF")" == "$RESOLVED_STUB" ]]; then
        ok "/etc/resolv.conf already uses the resolved stub"
    else
        warn "/etc/resolv.conf is symlinked elsewhere ($(readlink "$RESOLV_CONF")) — leaving it alone"
    fi
else
    if [[ -e "$RESOLV_CONF" ]]; then
        sudo cp -a "$RESOLV_CONF" "$RESOLV_CONF.pre-cozy-vpn" || true
    fi
    sudo ln -sfn "$RESOLVED_STUB" "$RESOLV_CONF"
    ok "/etc/resolv.conf now points at the resolved stub"
fi

section "Passwordless WireGuard control"
TEMP_SUDOERS="$(mktemp)"
trap 'rm -f "$TEMP_SUDOERS"' EXIT
cat > "$TEMP_SUDOERS" <<EOF
# Cozy VPN — passwordless WireGuard control for $TARGET_USER
# Only the shipped configs under /etc/wireguard may be brought up or down.
$TARGET_USER ALL=(root) NOPASSWD: /usr/bin/wg-quick up /etc/wireguard/*.conf
$TARGET_USER ALL=(root) NOPASSWD: /usr/bin/wg-quick down /etc/wireguard/*.conf
$TARGET_USER ALL=(root) NOPASSWD: /usr/bin/wg show
$TARGET_USER ALL=(root) NOPASSWD: /usr/bin/wg show *
EOF
if ! visudo -cf "$TEMP_SUDOERS" >/dev/null; then
    die "Generated sudoers rule failed validation — refusing to install it"
fi
sudo install -m 440 -o root -g root "$TEMP_SUDOERS" "$SUDOERS_FILE"
ok "Installed $SUDOERS_FILE"

section "WireGuard configs"
mkdir -p "$STAGING_DIR" "$MENU_DIR" "$SCRIPTS_DIR"
sudo mkdir -p "$WG_DIR"
sudo chmod 755 "$WG_DIR"

valid=0
skipped=0
for conf in "$STAGING_DIR"/*.conf; do
    [[ -f "$conf" ]] || continue
    base="$(basename "$conf")"
    if grep -q '^\[Interface\]' "$conf" \
        && grep -q '^\[Peer\]' "$conf" \
        && grep -qE '^PrivateKey[[:space:]]*=' "$conf" \
        && grep -qE '^Endpoint[[:space:]]*=' "$conf"; then
        sudo install -m 600 -o root -g root "$conf" "$WG_DIR/$base"
        valid=$((valid + 1))
    else
        warn "Skipping invalid config: $base"
        skipped=$((skipped + 1))
    fi
done
sudo chmod 600 "$WG_DIR"/*.conf 2>/dev/null || true
if (( valid > 0 )); then
    ok "Synced $valid config(s) to $WG_DIR (skipped $skipped invalid)"
else
    warn "No valid WireGuard configs were installed in $WG_DIR"
    SETUP_OK=false
fi

section "Waybar menu"
if [[ -x "$SCRIPTS_DIR/generate-vpn-menu" ]]; then
    "$SCRIPTS_DIR/generate-vpn-menu"
else
    warn "generate-vpn-menu missing — VPN menu not regenerated"
fi
if [[ -x "$SCRIPTS_DIR/generate-menu" ]]; then
    "$SCRIPTS_DIR/generate-menu"
fi
if pgrep -x waybar >/dev/null 2>&1; then
    pkill -RTMIN+12 waybar || true
fi

if [[ -f "$ACTION_FILE" ]]; then
    known="$(grep -oE '"vpn_[a-z0-9_]+"[[:space:]]*:' "$ACTION_FILE" | tr -d '" :' | sort -u || true)"
    for conf in "$WG_DIR"/*.conf; do
        [[ -f "$conf" ]] || continue
        name="$(basename "$conf" .conf)"
        id="vpn_$(printf '%s' "$name" | tr '[:upper:] .-' '[:lower:]___' | tr -cd '[:alnum:]_')"
        if ! grep -qx "$id" <<< "$known"; then
            warn "No menu action for '$name' — add \"$id\" to $ACTION_FILE"
        fi
    done
fi

section "Verification"
if sudo -n /usr/bin/wg show >/dev/null 2>&1; then
    ok "Passwordless sudo for wg works"
else
    warn "wg show still needs a password — sudoers rule may not be active yet"
    SETUP_OK=false
fi
if [[ -f "$MENU_FILE" ]] && grep -q 'GtkMenuItem' "$MENU_FILE"; then
    ok "VPN menu ready at $MENU_FILE"
else
    warn "VPN menu missing at $MENU_FILE"
    (( WARNINGS++ )) || true
fi
if systemctl is-active --quiet systemd-resolved.service; then
    ok "systemd-resolved is active"
else
    warn "systemd-resolved is not active"
    (( WARNINGS++ )) || true
fi

if ! $SETUP_OK; then
    err "VPN setup did not complete — prerequisites, sudoers or configs are invalid"
    exit 1
fi
if (( WARNINGS > 0 )); then
    warn "VPN setup finished with $WARNINGS warning(s) — review the output above"
fi
ok "VPN setup complete — connect from the Waybar VPN menu or with: cozy-vpn-toggle <server>"
