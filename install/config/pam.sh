#!/usr/bin/env bash
# =============================================================================
# config/pam.sh — Copy PAM configuration files
# Backs up existing files before overwriting
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/backup.sh"

section "PAM Configuration"

PAM_SOURCE="$HOME/.config/hypr/assets/pam.d"
PAM_DEST="/etc/pam.d"

if [[ ! -d "$PAM_SOURCE" ]]; then
    warn "PAM source not found at $PAM_SOURCE — skipping"
    exit 0
fi

load_backup_session

COPIED_FILES=()
for f in "$PAM_SOURCE"/*; do
    [[ -f "$f" ]] || continue
    fname=$(basename "$f")
    if backup_file "$PAM_DEST/$fname"; then
        COPIED_FILES+=("$fname")
    else
        warn "Skipping PAM file without a backup: $fname"
    fi
done

if (( ${#COPIED_FILES[@]} == 0 )); then
    warn "No PAM files to install"
    exit 0
fi

msg "Copying PAM files → $PAM_DEST"
for fname in "${COPIED_FILES[@]}"; do
    sudo cp -- "$PAM_SOURCE/$fname" "$PAM_DEST/$fname"
    sudo chmod 644 "$PAM_DEST/$fname"
done

ok "PAM files installed"
