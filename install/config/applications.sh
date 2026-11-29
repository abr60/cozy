#!/usr/bin/env bash
# =============================================================================
# install/config/applications.sh — Deploy Cozy .desktop files
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Applications"

COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"

SRC="$COZY_DIR/system/applications"
DEST="$HOME/.local/share/applications"

# ─── Applications ─────────────────────────────────────────────────────────────

if [[ ! -d "$SRC" ]]; then
  warn "Applications directory not found: $SRC"
  exit 0
fi

mkdir -p "$DEST"

# Remember which desktop files came from Cozy so we never rewrite a
# pre-existing user file that happens to live in the same directory.
COPIED_DESKTOPS=()
while IFS= read -r -d '' src_desktop; do
  COPIED_DESKTOPS+=("$DEST/${src_desktop#"$SRC"/}")
done < <(find "$SRC" -type f -name '*.desktop' -print0 2>/dev/null)

# Copy everything exactly as-is
cp -a "$SRC"/. "$DEST"/
ok "Copied Cozy applications"

# Expand portable Icon=~ paths only in the files Cozy just installed.
# (repo templates use ~/.local/... so they work for any username)
for desktop in "${COPIED_DESKTOPS[@]}"; do
  [[ -f "$desktop" ]] || continue
  if grep -q 'Icon=~/' "$desktop"; then
    sed -i "s|Icon=~/|Icon=$HOME/|g" "$desktop"
  fi
done
ok "Expanded Icon paths in Cozy desktop files"

# Remove any top-level desktop files that also exist in hidden/
HIDDEN_DIR="$DEST/hidden"

if [[ -d "$HIDDEN_DIR" ]]; then
  while IFS= read -r -d '' hidden_file; do
    name="$(basename "$hidden_file")"
    target="$DEST/$name"

    if [[ -f "$target" ]]; then
      rm -f "$target"
      ok "Removed hidden application: $name"
    fi
  done < <(find "$HIDDEN_DIR" -type f -name '*.desktop' -print0)
fi

# ─── Update caches ────────────────────────────────────────────────────────────

update-desktop-database "$DEST" 2>/dev/null \
  && ok "Desktop database updated" \
  || true
