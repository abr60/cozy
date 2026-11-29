#!/usr/bin/env bash
# =============================================================================
# Cozy - Update Script
# Remote-first: fetch the configured branch, snapshot local work, then re-apply
# the same setup steps as setup.sh. Usage: bash /path/to/Cozy/update.sh
# Set COZY_UPDATE_FORCE=1 to snapshot and overwrite local changes/commits.
# =============================================================================

set -uo pipefail

DOTS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
export COZY_PATH="$DOTS_DIR"
export COZY_DIR="$DOTS_DIR"
export INSTALL_DIR="$DOTS_DIR/install"
WALLPAPERS_DIR="${WALLS_DIR:-$HOME/Walls}"
REPORT_DIR="$HOME/.local/state/Cozy"
REPORT_FILE="$REPORT_DIR/update-report.txt"

source "$INSTALL_DIR/lib/helpers.sh"

mkdir -p "$REPORT_DIR"
START_TIME=$SECONDS
FAILURES=0
WARNINGS=0

report() { printf '%s\n' "$*" >> "$REPORT_FILE"; }
_plain_warn=warn
warn() {
    WARNINGS=$((WARNINGS + 1))
    _plain_warn "$@"
}
fail() {
    FAILURES=$((FAILURES + 1))
    report "FAIL: $1"
    die "$1"
}

# Write the report before any failure path can exit.
{
    echo "=============================================="
    echo " COZY UPDATE REPORT"
    echo "=============================================="
    echo " Date     : $(date '+%Y-%m-%d %H:%M:%S')"
    echo " Hostname : $(hostname)"
    echo " Kernel   : $(uname -r)"
    echo " Repo     : $DOTS_DIR"
} > "$REPORT_FILE"

# ==========================================
# 1. DEPENDENCY CHECK
# ==========================================
ensure_installed gum || fail "gum is required for the update UI"

# ==========================================
# 2. SHOW HEADER
# ==========================================
clear 2>/dev/null || true
LOGO_FILE="$INSTALL_DIR/lib/logo.txt"
[[ -f "$LOGO_FILE" ]] && cat "$LOGO_FILE" && echo ""

gum style \
    --foreground 117 --border-foreground 117 --border rounded \
    --align center --width 50 --padding "0 1" \
    "COZY UPDATE"
echo ""

# ==========================================
# 3. FETCH & CHECK
# ==========================================
msg "Fetching remote changes..."
cd "$DOTS_DIR"
[[ -d .git ]] || fail "Cozy at $DOTS_DIR is not a git clone — re-clone it to enable updates."

LOCAL=$(git rev-parse HEAD 2>/dev/null || true)
[[ -n "$LOCAL" ]] || fail "Could not resolve local HEAD — the git checkout is broken."
LOCAL_SHORT="${LOCAL:0:7}"
report " Local    : $LOCAL_SHORT"

git fetch origin || fail "Could not reach remote — check your network."

# Resolve the remote once; every log/diff/reset below uses this same ref.
REMOTE_REF=""
for ref in origin/HEAD origin/main origin/master; do
    if git rev-parse --verify -q "$ref^{commit}" >/dev/null 2>&1; then
        REMOTE_REF="$ref"
        break
    fi
done
[[ -n "$REMOTE_REF" ]] || fail "Could not resolve a remote branch (tried origin/HEAD, origin/main, origin/master)."
REMOTE=$(git rev-parse "$REMOTE_REF")
REMOTE_SHORT="${REMOTE:0:7}"
report " Remote   : $REMOTE_SHORT ($REMOTE_REF)"

# Refuse to overwrite unsaved work unless the caller explicitly allows it.
DIRTY=$(git status --porcelain --untracked-files=normal 2>/dev/null || true)
LOCAL_COMMITS=$(git rev-list --count "$REMOTE_REF..HEAD" 2>/dev/null || echo 0)
if [[ -n "$DIRTY" ]] || (( LOCAL_COMMITS > 0 )); then
    if [[ "${COZY_UPDATE_FORCE:-0}" != "1" ]]; then
        fail "Local changes or $LOCAL_COMMITS local commit(s) found — stash/commit them, or rerun with COZY_UPDATE_FORCE=1"
    fi
    warn "COZY_UPDATE_FORCE=1 — local work will be snapshotted before resetting"
    report " WARNING: Local changes or local commits detected (force enabled)"
    if [[ -n "$DIRTY" ]]; then
        STASH_MSG="Cozy update autostash $(date +%Y-%m-%dT%H:%M:%S)"
        if git stash push --include-untracked -m "$STASH_MSG"; then
            report " STASH: $STASH_MSG"
            ok "Local changes stashed: $STASH_MSG"
        else
            fail "Could not stash local changes — refusing to overwrite them"
        fi
    fi
    if (( LOCAL_COMMITS > 0 )); then
        BACKUP_REF="cozy-update-backup-$(date +%Y%m%d%H%M%S)"
        if git branch "$BACKUP_REF" HEAD; then
            report " BACKUP: local commits preserved on branch $BACKUP_REF"
            ok "Local commits preserved on branch $BACKUP_REF"
        else
            fail "Could not create a backup branch for local commits"
        fi
    fi
fi

if [[ "$LOCAL" == "$REMOTE" ]]; then
    if [[ -n "$DIRTY" ]] || (( LOCAL_COMMITS > 0 )); then
        ok "Already up to date ($LOCAL_SHORT); local work was snapshotted."
        report " Status : Already up to date — local work snapshotted."
    else
        ok "Already up to date ($LOCAL_SHORT). Nothing to do."
        report " Status : Already up to date — no changes applied."
    fi
    exit 0
fi

# ==========================================
# 4. SHOW DIFF SUMMARY
# ==========================================
section "Incoming Changes"
echo ""
git log "HEAD..$REMOTE_REF" --oneline --no-decorate || true

echo ""
CHANGED_FILES=$(git diff --name-only "HEAD...$REMOTE_REF" 2>/dev/null | head -20 || true)
if [[ -n "$CHANGED_FILES" ]]; then
    msg "Files that will change:"
    while IFS= read -r f; do
        echo -e "  ${CYAN}~${NC} $f"
    done <<< "$CHANGED_FILES"
fi

{
    echo ""
    echo " INCOMING CHANGES ($REMOTE_REF)"
    git log "HEAD..$REMOTE_REF" --oneline --no-decorate || true
    echo ""
    echo " Files changed:"
    git diff --name-only "HEAD...$REMOTE_REF" 2>/dev/null | sed 's/^/   ~ /' || true
} >> "$REPORT_FILE"

# ==========================================
# 5. RESET & PULL
# ==========================================
echo ""
msg "Applying remote state (overwriting local)..."
OLD_COMMIT="$LOCAL"

if git reset --hard "$REMOTE"; then
    ok "Reset to remote state ($LOCAL_SHORT → $REMOTE_SHORT)"
    report " RESET: $OLD_COMMIT → $REMOTE — Success"
else
    fail "git reset --hard $REMOTE_REF failed."
fi

# ==========================================
# 6. RE-APPLY SETUP STEPS
# ==========================================
run_step() {
    local script="$1"
    local label="$2"
    local full_path="$INSTALL_DIR/$script"

    echo ""
    msg "$label"

    if [[ ! -f "$full_path" ]]; then
        warn "$script not found — skipping"
        report " SKIPPED: $label"
        return
    fi

    chmod +x "$full_path"
    if bash "$full_path"; then
        ok "$label done"
        report " OK: $label"
    else
        FAILURES=$((FAILURES + 1))
        err "$label had errors"
        report " FAIL: $label had errors"
    fi
}

export INSTALL_MODE="complete"

section "Re-applying Scripts"
run_step "packaging/packages"              "Syncing packages"
run_step "config/zsh.sh"                   "Setting up Zsh"
run_step "config/dotfiles.sh"              "Symlinking config files"

# setup.sh clears plugin configs before re-linking applications.
if [[ -f "$INSTALL_DIR/extras/plugins.sh" ]]; then
    msg "Cleaning plugin configs"
    if bash "$INSTALL_DIR/extras/plugins.sh" --clean; then
        ok "Plugin configs cleaned"
    else
        warn "Plugin config cleanup had errors"
    fi
else
    warn "extras/plugins.sh not found — skipping plugin cleanup"
fi

run_step "config/applications.sh"          "Syncing applications"
run_step "system/fd-limit.sh"              "File descriptor limits"
run_step "system/file-watchers.sh"         "File watchers"
run_step "system/sudo-tries.sh"            "Sudo tries"
run_step "system/input-group.sh"           "Input group"
run_step "system/ssh-flakiness.sh"         "SSH flakiness fix"
run_step "system/network.sh"               "Network config"
run_step "system/user-dirs.sh"             "User directories"
run_step "system/firewall.sh"              "Firewall"
run_step "system/mimetypes.sh"             "Default apps"
run_step "hardware/bluetooth.sh"           "Bluetooth"
run_step "hardware/wifi-powersave.sh"      "WiFi powersave"
run_step "system/battery-timer.sh"         "Battery / screen-time timer"
run_step "hardware/fast-shutdown.sh"       "Fast shutdown"
run_step "hardware/unmount-fuse.sh"        "FUSE unmount hook"
run_step "hardware/swayosd.sh"             "SwayOSD"
run_step "hardware/recover-monitor.sh"     "Monitor recovery"
run_step "services/all.sh"                 "Syncing services"
run_step "extras/vpn.sh"                   "WireGuard VPN setup"
run_step "hardware/battery-low-hook.sh"    "Low-battery hook"
run_step "hardware/battery-saver.sh"       "Battery saver"
run_step "hardware/keyboard-idle.sh"       "Keyboard idle"
run_step "login/ly.sh"                     "Ly display manager"
run_step "login/limine.sh"                 "Limine bootloader"
run_step "login/plymouth.sh"               "Plymouth boot splash"
run_step "system/acpi-loglevel.sh"         "ACPI console log level"
run_step "login/agents.sh"                 "Agent skills and instructions"

# Extras that edit files tracked by the repo must be re-applied after reset.
if command -v hyprpm &>/dev/null; then
    run_step "extras/plugins.sh"           "Syncing Hyprland plugins"
else
    warn "hyprpm not available — skipping plugin sync"
fi
run_step "extras/waydroid.sh"              "Syncing Waydroid integration"

# ==========================================
# 7. PORTABILITY CHECK AND RELINK
# ==========================================
section "Checking Path Portability"
if bash "$DOTS_DIR/bin/libexec/cozy/maintenance/check-paths" >> "$REPORT_FILE" 2>&1; then
    ok "Path check passed"
    report " PATHS: Clean"
else
    warn "Path check found issues — see $REPORT_FILE"
    report " PATHS: Issues found"
fi

section "Relinking Cozy Paths"
if "$DOTS_DIR/bin/cozy" relink >> "$REPORT_FILE" 2>&1; then
    ok "cozy relink completed"
    report " RELINK: Completed"
else
    warn "cozy relink failed — see $REPORT_FILE"
    report " RELINK: Failed"
fi

# ==========================================
# 8. WALLPAPERS SYNC
# ==========================================
section "Wallpapers"
if [[ -d "$WALLPAPERS_DIR/.git" ]]; then
    WALLS_REF=""
    for ref in origin/HEAD origin/main origin/master; do
        if git -C "$WALLPAPERS_DIR" rev-parse --verify -q "$ref^{commit}" >/dev/null 2>&1; then
            WALLS_REF="$ref"
            break
        fi
    done
    if [[ -n "$WALLS_REF" ]]; then
        msg "Pulling latest wallpapers..."
        if git -C "$WALLPAPERS_DIR" fetch origin \
            && git -C "$WALLPAPERS_DIR" reset --hard "$WALLS_REF"; then
            ok "Wallpapers updated from $WALLS_REF"
            report " WALLPAPERS: Updated from $WALLS_REF"
        else
            warn "Wallpapers update failed — keeping existing"
            report " WALLPAPERS: Update failed"
        fi
    else
        warn "Could not resolve Walls remote branch — skipping wallpaper sync"
        report " WALLPAPERS: Remote ref unavailable"
    fi
else
    msg "Wallpapers not cloned on this machine — skipping"
    report " WALLPAPERS: Not cloned — skipped"
fi
run_step "extras/wallpapers.sh"            "Linking wallpapers"

# ==========================================
# 9. RELOAD
# ==========================================
run_step "services/reload.sh"              "Reloading UI"

# ==========================================
# 10. DONE
# ==========================================
DURATION=$(( SECONDS - START_TIME ))

if (( FAILURES > 0 )); then
    RESULT="FAILED ($FAILURES failure(s), $WARNINGS warning(s))"
elif (( WARNINGS > 0 )); then
    RESULT="COMPLETE WITH WARNINGS ($WARNINGS warning(s))"
else
    RESULT="COMPLETE"
fi

{
    echo ""
    echo "=============================================="
    echo " SUMMARY"
    echo "=============================================="
    echo " Total duration : ${DURATION}s"
    echo " Rolled forward : $LOCAL_SHORT → $REMOTE_SHORT"
    echo " Failures       : $FAILURES"
    echo " Warnings       : $WARNINGS"
    echo " Result         : $RESULT"
    echo "=============================================="
} >> "$REPORT_FILE"

echo ""
if (( FAILURES > 0 )); then
    gum style \
        --foreground "$C_ERROR" --border-foreground "$C_ERROR" --border rounded \
        --align center --width 50 --padding "1 2" \
        "✗ UPDATE FAILED" \
        "$FAILURES failure(s), $WARNINGS warning(s) — $LOCAL_SHORT → $REMOTE_SHORT"
elif (( WARNINGS > 0 )); then
    gum style \
        --foreground "$C_ACCENT" --border-foreground "$C_ACCENT" --border rounded \
        --align center --width 50 --padding "1 2" \
        "UPDATE COMPLETE WITH WARNINGS" \
        "$LOCAL_SHORT → $REMOTE_SHORT — ${DURATION}s"
else
    gum style \
        --foreground 82 --border-foreground 82 --border rounded \
        --align center --width 50 --padding "1 2" \
        "✓ UPDATE COMPLETE" \
        "$LOCAL_SHORT → $REMOTE_SHORT — ${DURATION}s"
fi

echo ""
msg "Report saved to: $REPORT_FILE"

(( FAILURES == 0 )) || exit 1
exit 0
