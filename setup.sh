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
source "$INSTALL_DIR/lib/progress.sh"
source "$INSTALL_DIR/lib/steps.sh"

STAMP="$(date +%Y%m%d-%H%M%S)"
PROGRESS_LOG="$HOME/.local/state/Cozy/logs/setup-$STAMP.log"
progress_init "${#SETUP_STEPS[@]}" "$PROGRESS_LOG" "" \
  "$(progress_steps_total "${SETUP_STEPS[@]}")"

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
echo "Progress appears as [step/total]; full output is logged to:"
echo "  $PROGRESS_LOG"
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
if ! progress_run_steps "${SETUP_STEPS[@]}"; then
    progress_summary "Stopped: a required step failed. Check the log above, fix it, then re-run."
    exit 1
fi

# ==========================================
# 6. DONE
# ==========================================
progress_summary \
    "Next: bash \"$COZY_PATH/post-install.sh\"" \
    "Reboot recommended before using the new login stack."

echo ""
if ask_yes_no "Reboot now?"; then
    sudo reboot || warn "Reboot failed — reboot manually when ready."
else
    msg "Reboot skipped — reboot manually when ready."
fi