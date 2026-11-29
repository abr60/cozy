#!/usr/bin/env bash
# =============================================================================
# Cozy - Setup Entry Point
# Usage: bash /path/to/COZY/setup.sh
# =============================================================================

set -euo pipefail

DOTS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
export COZY_PATH="${COZY_PATH:-$HOME/.local/share/Cozy}"
export COZY_PATH="$COZY_PATH"
export COZY_DIR="$COZY_PATH"
LEGACY_COZY_DIR="$HOME/.local/share/Cozy"
export INSTALL_DIR="$DOTS_DIR/install"

source "$INSTALL_DIR/lib/helpers.sh"
source "$INSTALL_DIR/lib/backup.sh"

# ==========================================
# 1. PLAIN-TEXT PREFLIGHT (before any package install)
# ==========================================
printf '%s\n' "WARNING: SYSTEM MODIFICATION"
echo "This script will make changes to your system:"
echo "  • Symlink dotfiles into ~/.config via Stow"
echo "  • Install core packages via pacman and yay"
echo "  • Set up fonts, binaries, and desktop apps"
echo "  • Configure system settings and services"
echo "  • Set up WireGuard VPN (sudoers, configs, DNS)"
echo "  • Set up Ly, Plymouth, and Limine"
echo "  • Change your default shell to Zsh"
echo ""
echo "Optional steps (GPU drivers, plugins, wallpapers, Git identity, Howdy,"
echo "Spicetify etc.) are set up separately by post-install.sh."
echo ""
echo "A missing dependency (gum) is installed with sudo pacman."
if ! read -rp "Proceed and install missing dependencies? [y/N] " reply; then
    echo ""
    msg "Aborted."
    exit 0
fi
[[ "$reply" =~ ^[Yy]$ ]] || { msg "Aborted."; exit 0; }

ensure_installed gum || die "gum is required for setup"

# ==========================================
# 2. SPLASH — colored, centered logo
# ==========================================
# Set TTY background to deep forest shadow
printf "\e]P0$C_TTY_BG"

print_logo

# ==========================================
# 3. LINK COZY AND KEEP THE COZY COMPATIBILITY PATH
# ==========================================
if ! init_backup_session; then
    warn "Backup session could not be initialized — continuing without backups"
fi

msg "Linking Cozy to $COZY_PATH..."
mkdir -p "$(dirname "$COZY_PATH")"
if [[ -e "$COZY_PATH" && ! -L "$COZY_PATH" ]]; then
    die "$COZY_PATH exists (directory or file); move it before linking Cozy"
fi
if [[ "$COZY_PATH" != "$DOTS_DIR" ]]; then
    # Relative target keeps the link valid if the home directory moves.
    ln -sfnT --relative "$DOTS_DIR" "$COZY_PATH"
fi
if [[ "$LEGACY_COZY_DIR" != "$COZY_PATH" ]]; then
    if [[ -e "$LEGACY_COZY_DIR" && ! -L "$LEGACY_COZY_DIR" ]]; then
        warn "Leaving existing Cozy path untouched: $LEGACY_COZY_DIR"
    else
        ln -sfnT --relative "$DOTS_DIR" "$LEGACY_COZY_DIR"
    fi
fi
mkdir -p "$HOME/.local/state/Cozy/toggles/hypr"
ok "Cozy linked; legacy Cozy alias retained when safe"

# ==========================================
# 4. MAKE ALL SCRIPTS EXECUTABLE
# ==========================================
msg "Setting permissions..."
find "$DOTS_DIR" -type f \( \
    -name "*.sh" \
    -o -name "*.bash" \
    -o -path "*/bin/*" \
    -o -path "*/scripts/*" \
\) -exec chmod +x {} +
chmod +x "$DOTS_DIR/setup.sh" "$DOTS_DIR/update.sh" "$DOTS_DIR/post-install.sh"
ok "Permissions set"

# ==========================================
# 5. RUN INSTALL STEPS
# ==========================================
START_TIME=$SECONDS

# ── Packages ──────────────────────────────────────────────────────────────────
run_step "packaging/packages"             "Installing core packages"        true

# ── Shell ─────────────────────────────────────────────────────────────────────
run_step "config/zsh.sh"                  "Setting up Zsh"                  false || true

# ── Configs & dotfiles ────────────────────────────────────────────────────────
run_step "config/dotfiles.sh"             "Symlinking config files"         true

run_step "extras/plugins.sh" "Cleaning plugin configs" false "" --clean || true

run_step "config/applications.sh"         "Setting up applications"         false || true

# ── System tweaks ─────────────────────────────────────────────────────────────
run_step "system/fd-limit.sh"             "File descriptor limits"          false || true
run_step "system/file-watchers.sh"        "File watchers"                   false || true
run_step "system/sudo-tries.sh"           "Sudo tries"                      false || true
run_step "system/input-group.sh"          "Input group"                     false || true
run_step "system/ssh-flakiness.sh"        "SSH flakiness fix"               false || true
run_step "system/network.sh"              "Network config"                  false || true
run_step "system/user-dirs.sh"            "User directories"                false || true
run_step "system/firewall.sh"             "Firewall"                        false || true
run_step "system/mimetypes.sh"            "Default apps"                    false || true

# ── Hardware ──────────────────────────────────────────────────────────────────
run_step "hardware/bluetooth.sh"          "Bluetooth"                       false || true
run_step "hardware/wifi-powersave.sh"     "WiFi powersave"                  false || true
run_step "system/battery-timer.sh"        "Battery / screen-time timer"     false || true
run_step "hardware/fast-shutdown.sh"      "Fast shutdown"                   false || true
run_step "hardware/unmount-fuse.sh"       "FUSE unmount hook"               false || true
run_step "hardware/swayosd.sh"            "SwayOSD"                         false || true
run_step "hardware/recover-monitor.sh"    "Monitor recovery"                false || true

# ── Services ──────────────────────────────────────────────────────────────────
run_step "services/all.sh"    "services"                 false || true
run_step "extras/vpn.sh" "WireGuard VPN setup"          false || true
run_step "hardware/battery-low-hook.sh" "Low-battery hook" false || true
run_step "hardware/battery-saver.sh"    "Battery saver" false || true
run_step "hardware/keyboard-idle.sh"    "Keyboard idle" false || true

# ── Login / Boot Stack ────────────────────────────────────────────────────────
run_step "login/ly.sh"                    "Ly display manager"              false || true
run_step "login/limine.sh"                "Limine bootloader"               true
run_step "login/plymouth.sh"              "Plymouth"                        true
run_step "system/acpi-loglevel.sh"        "ACPI console log level"          false || true
run_step "login/agents.sh"                "Agent skills and instructions"    false || true

# ==========================================
# 6. DONE
# ==========================================
DURATION=$(( SECONDS - START_TIME ))
echo ""
gum style \
    --foreground "$C_SUCCESS" --border-foreground "$C_SUCCESS" --border rounded \
    --align center --width "$TERM_WIDTH" --padding "1 2" \
    "✓ BASE INSTALL DONE!" \
    "Finished in ${DURATION}s"

echo ""
gum style \
    --foreground "$C_TEAL" \
    --padding "0 0 0 $PADDING_LEFT" \
    "  Run the post-install wizard after login:" \
    "  bash \"$COZY_PATH/post-install.sh\"" \
    "  Git, timezone, plugins, wallpapers, GPU drivers," \
    "  Howdy, Spicetify and more."

echo ""
if gum confirm "Reboot now?"; then
    sudo reboot || warn "Reboot failed — reboot manually when ready."
else
    msg "Reboot skipped — reboot manually when ready."
fi