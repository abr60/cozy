#!/usr/bin/env bash
# =============================================================================
# extras/waydroid.sh — Configure Waydroid UFW rules and Hyprland integration
# Only runs if waydroid is installed
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Waydroid"

if ! command -v waydroid &>/dev/null; then
    warn "Waydroid not installed — skipping"
    exit 0
fi

ok "Waydroid detected"
SETUP_OK=true
INTEGRATION_OK=true

# ─── UFW rules ────────────────────────────────────────────────────────────────
# Scope every rule to the Waydroid bridge. Never enable UFW or change the
# global FORWARD policy here: that would affect every other network interface.
if is_installed ufw && command -v ufw &>/dev/null; then
    if sudo ufw status | grep -q "Status: active"; then
        if sudo ufw status | grep -q 'waydroid0'; then
            ok "Waydroid UFW rules already present"
        else
            add_ufw_rule() {
                if sudo ufw "$@"; then
                    ok "UFW rule added: $*"
                else
                    warn "Could not add UFW rule: $*"
                    SETUP_OK=false
                fi
            }
            add_ufw_rule allow in on waydroid0 to any port 53 proto udp
            add_ufw_rule allow in on waydroid0 to any port 67 proto udp
            add_ufw_rule route allow in on waydroid0
        fi
    else
        warn "UFW is not active — skipping Waydroid firewall rules"
    fi
fi

# ─── Hyprland window rule ─────────────────────────────────────────────────────
HYPR_RULES="$HOME/.config/hypr/rules.lua"
HYPR_RULE='hl.window_rule({ fullscreen = true, match = { class = "^(Waydroid)$" } })'

if [[ ! -f "$HYPR_RULES" ]]; then
    warn "Hyprland rules file missing: $HYPR_RULES"
    INTEGRATION_OK=false
elif grep -qF 'class = "^(Waydroid)$"' "$HYPR_RULES"; then
    ok "Hyprland Waydroid rule already present"
elif printf '%s\n' "$HYPR_RULE" >> "$HYPR_RULES" && grep -qF 'class = "^(Waydroid)$"' "$HYPR_RULES"; then
    ok "Hyprland Waydroid window rule added"
else
    warn "Could not add the Hyprland Waydroid rule to $HYPR_RULES"
    INTEGRATION_OK=false
fi

# ─── Zsh hide_waydroid function ───────────────────────────────────────────────
COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"
ZSH_FUNCTIONS="$COZY_DIR/zshrc/functions"
FUNC_MARKER="hide_waydroid()"

if [[ ! -f "$ZSH_FUNCTIONS" ]]; then
    warn "Zsh functions file missing: $ZSH_FUNCTIONS"
    INTEGRATION_OK=false
elif grep -qF "$FUNC_MARKER" "$ZSH_FUNCTIONS"; then
    ok "hide_waydroid function already present"
elif cat >> "$ZSH_FUNCTIONS" <<'EOF' && grep -qF "$FUNC_MARKER" "$ZSH_FUNCTIONS"; then

# Waydroid — hide app icons from launcher
hide_waydroid() {
    find "$HOME/.local/share/applications" -name "waydroid.*.desktop" \
        -exec grep -L "NoDisplay=true" {} + | \
        xargs -I {} sed -i "/\[Desktop Entry\]/a NoDisplay=true" {} 2>/dev/null
}
EOF
    ok "hide_waydroid function added to zshrc/functions"
else
    warn "Could not add hide_waydroid to $ZSH_FUNCTIONS"
    INTEGRATION_OK=false
fi

# ─── Zsh init call ────────────────────────────────────────────────────────────
ZSH_INIT="$COZY_DIR/zshrc/init"
INIT_MARKER="hide_waydroid >/dev/null 2>&1"

if [[ ! -f "$ZSH_INIT" ]]; then
    warn "Zsh init file missing: $ZSH_INIT"
    INTEGRATION_OK=false
elif grep -qF "$INIT_MARKER" "$ZSH_INIT"; then
    ok "hide_waydroid init call already present"
elif printf '\nhide_waydroid >/dev/null 2>&1 &!\n' >> "$ZSH_INIT" \
    && grep -qF "$INIT_MARKER" "$ZSH_INIT"; then
    ok "hide_waydroid init call added to zshrc/init"
else
    warn "Could not add the hide_waydroid init call to $ZSH_INIT"
    INTEGRATION_OK=false
fi

# ─── Images (resumable, hash-verified) ───────────────────────────────────────
INSTALL_DIR="${INSTALL_DIR:-$COZY_DIR/install}"
if [[ -f "$INSTALL_DIR/lib/waydroid-images.sh" ]]; then
    # A subshell keeps a `die` inside the image helper from bypassing our
    # final status check.
    if (
        source "$INSTALL_DIR/lib/waydroid-images.sh"
        waydroid_images_setup --system-type "${WAYDROID_SYSTEM_TYPE:-GAPPS}"
    ); then
        ok "Waydroid images are ready"
    else
        warn "Waydroid image setup failed"
        SETUP_OK=false
    fi
else
    warn "Waydroid image helper not found: $INSTALL_DIR/lib/waydroid-images.sh"
    SETUP_OK=false
fi

if ! $SETUP_OK || ! $INTEGRATION_OK; then
    err "Waydroid setup did not complete — firewall, integration or images need attention"
    exit 1
fi
ok "Waydroid setup complete"
