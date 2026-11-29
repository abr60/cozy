#!/usr/bin/env bash
# =============================================================================
# lib/rollback.sh — Restore files from a Cozy backup session
# Usage: bash ~/.local/state/Cozy/backups/<session>/rollback.sh
#    or: bash $COZY_PATH/install/lib/rollback.sh [backup-dir]
# =============================================================================

# Standalone: this script is copied into each backup session, so it carries its
# own logging helpers and does not source the install helpers.
set -uo pipefail

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

ok()   { echo -e "${GREEN} ✓${NC} $1"; }
warn() { echo -e "${YELLOW} !${NC} $1"; }
err()  { echo -e "${RED} ✗${NC} $1"; }
msg()  { echo -e "${BLUE}==>${NC} $1"; }

# findmnt --target also reports ancestor mounts; only an exact TARGET match
# (or a minimal stub that prints no path) is a mount point we must not delete.
_is_mount_point() {
    local path="${1%/}" mounted=""
    [[ -n "$path" ]] || return 1
    command -v findmnt >/dev/null 2>&1 || return 1
    mounted="$(findmnt --target "$path" --noheadings --output TARGET 2>/dev/null | head -n1 || true)"
    [[ -n "$mounted" ]] || return 1
    mounted="${mounted%/}"
    if [[ "$mounted" == "$path" ]]; then return 0; fi
    if [[ "$mounted" != /* ]]; then return 0; fi
    return 1
}

BACKUP_ROOT="$HOME/.local/state/Cozy/backups"
LEGACY_BACKUP_ROOT="$HOME/.local/share/cozy-backups"

discover_backups() {
    local root="$1" dir=""
    [[ -d "$root" ]] || return 0
    while IFS= read -r dir; do
        [[ -n "$dir" ]] && printf '%s\n' "$dir"
    done < <(
        find "$root" -mindepth 1 -maxdepth 1 -type d -name 'backup_*' -printf '%T@\t%p\n' 2>/dev/null |
            sort -rn | cut -f2-
    )
}

if [[ -n "${1:-}" ]]; then
    BACKUP_DIR="$1"
    if [[ ! -d "$BACKUP_DIR" ]]; then
        err "Backup directory not found: $BACKUP_DIR"
        exit 1
    fi
else
    BACKUP_DIR=""
    while IFS= read -r candidate; do
        if [[ -n "$candidate" && -z "$BACKUP_DIR" ]]; then
            BACKUP_DIR="$candidate"
        fi
    done < <(discover_backups "$BACKUP_ROOT"; discover_backups "$LEGACY_BACKUP_ROOT")
    if [[ -z "$BACKUP_DIR" ]]; then
        err "No backup sessions found in $BACKUP_ROOT or $LEGACY_BACKUP_ROOT"
        exit 1
    fi
    msg "Using most recent backup: $(basename "$BACKUP_DIR")"
fi

RESTORE_FILE="$BACKUP_DIR/RESTORE.txt"
if [[ ! -f "$RESTORE_FILE" ]]; then
    err "RESTORE.txt not found in $BACKUP_DIR"
    exit 1
fi

echo ""
grep -E '^(Created|Session|Machine)' "$RESTORE_FILE" | while read -r line; do msg "$line"; done
echo ""

TOTAL=$(grep -c '^[[:space:]]*Restore:' "$RESTORE_FILE" || true)
[[ "$TOTAL" =~ ^[0-9]+$ ]] || TOTAL=0
if (( TOTAL == 0 )); then
    warn "Backup is empty — nothing to restore"
    exit 0
fi

msg "Files to restore: $TOTAL"
grep '^- ' "$RESTORE_FILE" | head -10 | while read -r line; do echo "  $line"; done
echo ""

NEEDS_SUDO=false
if grep -q '^  Sudo: true' "$RESTORE_FILE" ||
   grep -q '^[[:space:]]*Restore:.*sudo' "$RESTORE_FILE"; then
  NEEDS_SUDO=true
fi

if command -v gum &>/dev/null; then
    gum confirm "Restore $TOTAL files from $(basename "$BACKUP_DIR")?" || { warn "Rollback cancelled"; exit 0; }
else
    if ! read -rp "Restore $TOTAL files? This overwrites current state. [y/N] " reply; then
        echo ""
        warn "Rollback cancelled"
        exit 0
    fi
    [[ "$reply" =~ ^[Yy]$ ]] || { warn "Rollback cancelled"; exit 0; }
fi

if [[ "$NEEDS_SUDO" == true ]]; then
    sudo -v || { err "Sudo authentication failed"; exit 1; }
fi

msg "Starting rollback..."
echo ""

RESTORED=0
FAILED=0
NEEDS_MKINITCPIO=false

# No eval: every destructive command is built from the recorded fields.
restore_entry() {
    local path="$1" backup="$2" kind="$3" needs_sudo="$4"
    local -a sudo_prefix=()
    [[ "$needs_sudo" == "true" ]] && sudo_prefix=(sudo)

    if [[ "$path" == "/" || -z "$path" ]]; then
        err "Refusing to restore to root path: $path"
        return 1
    fi
    if [[ ! -e "$backup" && ! -L "$backup" ]]; then
        err "Backup missing — refusing to delete original: $path (expected $backup)"
        return 1
    fi
    if _is_mount_point "$path"; then
        err "Refusing to restore over mount point: $path"
        return 1
    fi

    if [[ -e "$path" || -L "$path" ]]; then
        if [[ -d "$path" && ! -L "$path" ]]; then
            if (( ${#sudo_prefix[@]} > 0 )); then
                sudo rm -rf -- "$path" || return 1
            else
                rm -rf -- "$path" || return 1
            fi
        else
            if (( ${#sudo_prefix[@]} > 0 )); then
                sudo rm -f -- "$path" || return 1
            else
                rm -f -- "$path" || return 1
            fi
        fi
    fi

    local parent
    parent="$(dirname -- "$path")"
    if [[ ! -d "$parent" ]]; then
        if (( ${#sudo_prefix[@]} > 0 )); then
            sudo mkdir -p -- "$parent" || return 1
        else
            mkdir -p -- "$parent" || return 1
        fi
    fi

    if (( ${#sudo_prefix[@]} > 0 )); then
        sudo cp -aP -- "$backup" "$path" || return 1
    else
        cp -aP -- "$backup" "$path" || return 1
    fi
    [[ "$kind" == "link" ]] && ok "Restored link: $path"
    return 0
}

reset_entry() {
    ENTRY_PATH=""
    ENTRY_BACKUP=""
    ENTRY_KIND=""
    ENTRY_SUDO=""
}

reset_entry
while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ ^-\ (.*)$ ]]; then
        # Legacy backups recorded a raw path here; new backups also carry a
        # machine-readable Path: field, which takes precedence below.
        reset_entry
        ENTRY_PATH="${BASH_REMATCH[1]}"
        continue
    fi
    if [[ "$line" == '  Path: '* ]]; then
        ENTRY_PATH="${line#  Path: }"
        continue
    fi
    if [[ "$line" == '  Backup: '* ]]; then
        ENTRY_BACKUP="${line#  Backup: }"
        continue
    fi
    if [[ "$line" == '  Kind: '* ]]; then
        ENTRY_KIND="${line#  Kind: }"
        continue
    fi
    if [[ "$line" == '  Sudo: '* ]]; then
        ENTRY_SUDO="${line#  Sudo: }"
        continue
    fi
    if [[ "$line" =~ ^[[:space:]]*Restore:[[:space:]] ]]; then
        if [[ -z "$ENTRY_BACKUP" && -n "$ENTRY_PATH" ]]; then
            ENTRY_BACKUP="$BACKUP_DIR/${ENTRY_PATH#/}"
        fi
        if [[ -z "$ENTRY_SUDO" && -n "$ENTRY_PATH" ]]; then
            # Legacy RESTORE.txt files had no Sudo: field.
            if [[ "$ENTRY_PATH" == "$HOME" || "$ENTRY_PATH" == "$HOME"/* ]]; then
                ENTRY_SUDO="false"
            else
                ENTRY_SUDO="true"
            fi
        fi
        if [[ -z "$ENTRY_PATH" || -z "$ENTRY_BACKUP" ]]; then
            err "Skipping malformed restore entry: $line"
            (( FAILED++ )) || true
        else
            msg "Restoring: $ENTRY_PATH"
            if restore_entry "$ENTRY_PATH" "$ENTRY_BACKUP" "$ENTRY_KIND" "$ENTRY_SUDO"; then
                ok "Done [$((++RESTORED))/$TOTAL]"
                [[ "$ENTRY_PATH" == "/etc/mkinitcpio.conf" ]] && NEEDS_MKINITCPIO=true
            else
                err "Failed: $ENTRY_PATH"
                (( FAILED++ )) || true
            fi
        fi
        reset_entry
        echo ""
    fi
done < "$RESTORE_FILE"

if [[ "$NEEDS_MKINITCPIO" == true ]]; then
    msg "Rebuilding initramfs..."
    if sudo mkinitcpio -P; then
        ok "Initramfs rebuilt"
    else
        err "Run 'sudo mkinitcpio -P' manually"
        (( FAILED++ )) || true
    fi
fi

echo ""
if (( FAILED > 0 )); then
    warn "Rollback finished with $FAILED failure(s) — $RESTORED/$TOTAL restored"
else
    ok "Rollback complete — $RESTORED/$TOTAL files restored"
fi
msg "Original backup: $BACKUP_DIR"
if (( FAILED > 0 )); then exit 1; fi
exit 0
