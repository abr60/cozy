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
source "$INSTALL_DIR/lib/progress.sh"
source "$INSTALL_DIR/lib/steps.sh"

mkdir -p "$REPORT_DIR"

STAMP="$(date +%Y%m%d-%H%M%S)"
PROGRESS_LOG="$HOME/.local/state/Cozy/logs/update-$STAMP.log"
UPDATE_STEPS=("${SETUP_STEPS[@]}")
SKIPPED_NOTES=()
if command -v hyprpm &>/dev/null; then
    UPDATE_STEPS+=("$UPDATE_PLUGIN_STEP")
else
    SKIPPED_NOTES+=("Skipped: Hyprland plugins (hyprpm not available)")
fi
UPDATE_STEPS+=("${UPDATE_TAIL_STEPS[@]}")

# Path check, relink, and wallpaper pull are inline steps, not install scripts.
UPDATE_INLINE_STEPS=3
UPDATE_INLINE_WEIGHT=36
progress_init $(( ${#UPDATE_STEPS[@]} + UPDATE_INLINE_STEPS )) "$PROGRESS_LOG" "" \
  "$(( $(progress_steps_total "${UPDATE_STEPS[@]}") + UPDATE_INLINE_WEIGHT ))"

report() { printf '%s\n' "$*" >> "$REPORT_FILE"; }
warn() {
    report "WARN: $*"
    progress_warn "$@"
}
fail() {
    report "FAIL: $1"
    progress_fail "$1"
    progress_summary "Update stopped before completion."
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
        report " Status : Already up to date — local work snapshotted."
        progress_summary \
            "Already up to date ($LOCAL_SHORT); local work was snapshotted." \
            "Report: $REPORT_FILE"
    else
        report " Status : Already up to date — no changes applied."
        progress_summary \
            "Already up to date ($LOCAL_SHORT). Nothing to do." \
            "Report: $REPORT_FILE"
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
export INSTALL_MODE="complete"
progress_run_steps "${UPDATE_STEPS[@]}"

# ==========================================
# 7. PORTABILITY CHECK AND RELINK
# ==========================================
progress_begin "Paths" "Checking path portability" 3
if bash "$DOTS_DIR/bin/libexec/cozy/maintenance/check-paths" >> "$REPORT_FILE" 2>&1; then
    progress_end ok
    report " PATHS: Clean"
else
    progress_end warn "see $REPORT_FILE"
    report " PATHS: Issues found"
fi

progress_begin "Paths" "Relinking Cozy paths" 3
if "$DOTS_DIR/bin/cozy" relink >> "$REPORT_FILE" 2>&1; then
    progress_end ok
    report " RELINK: Completed"
else
    progress_end warn "see $REPORT_FILE"
    report " RELINK: Failed"
fi

# ==========================================
# 8. WALLPAPERS SYNC
# ==========================================
progress_begin "Wallpapers" "Pulling wallpaper repository" 30
if [[ -d "$WALLPAPERS_DIR/.git" ]]; then
    WALLS_REF=""
    for ref in origin/HEAD origin/main origin/master; do
        if git -C "$WALLPAPERS_DIR" rev-parse --verify -q "$ref^{commit}" >/dev/null 2>&1; then
            WALLS_REF="$ref"
            break
        fi
    done
    if [[ -z "$WALLS_REF" ]]; then
        progress_end warn "remote ref unavailable"
        report " WALLPAPERS: Remote ref unavailable"
    elif git -C "$WALLPAPERS_DIR" fetch origin \
        && git -C "$WALLPAPERS_DIR" reset --hard "$WALLS_REF"; then
        progress_end ok
        report " WALLPAPERS: Updated from $WALLS_REF"
    else
        progress_end warn "fetch or reset failed"
        report " WALLPAPERS: Update failed"
    fi
else
    progress_end skip "not cloned on this machine"
    report " WALLPAPERS: Not cloned — skipped"
fi

# ==========================================
# 9. DONE
# ==========================================
FAILURES=$PROGRESS_FAIL
WARNINGS=$PROGRESS_WARN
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
    echo " Total duration : $(progress_elapsed)"
    echo " Rolled forward : $LOCAL_SHORT → $REMOTE_SHORT"
    echo " Failures       : $FAILURES"
    echo " Warnings       : $WARNINGS"
    echo " Result         : $RESULT"
    echo "=============================================="
} >> "$REPORT_FILE"

progress_summary \
    "Rolled forward: $LOCAL_SHORT → $REMOTE_SHORT" \
    "Report: $REPORT_FILE" \
    "${SKIPPED_NOTES[@]}"

(( FAILURES == 0 )) || exit 1
exit 0
