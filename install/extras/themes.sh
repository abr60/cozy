#!/usr/bin/env bash
# =============================================================================
# extras/themes.sh — Symlink themes → ~/.config/Cozy/themes
# Symlinks wallpaper folders from ~/Walls/<theme>/
# NOTE: Theming system is not fully built yet — this sets up the structure
# =============================================================================

set -euo pipefail
shopt -s nullglob
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Themes"

COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"
THEME_SOURCE="$COZY_DIR/Themes"
THEME_DEST="$HOME/.config/Cozy/themes"
WALLPAPERS_BASE="$HOME/Walls"

# Only replace symlinks that Cozy itself owns. A real directory (or a link to
# somewhere else) is user data and must never be deleted.
cozy_link() {
    local link="$1" expected_base="$2" target
    [[ -L "$link" ]] || return 1
    target="$(readlink "$link")"
    [[ "$target" == /* ]] || target="$(dirname "$link")/$target"
    target="$(realpath -m -- "$target" 2>/dev/null || true)"
    # COZY_DIR may be the compatibility symlink into the checkout; compare
    # canonical paths so re-runs still recognize Cozy-owned links.
    expected_base="$(realpath -m -- "$expected_base" 2>/dev/null || printf '%s' "$expected_base")"
    [[ "$target" == "$expected_base" || "$target" == "$expected_base/"* ]]
}

replace_cozy_link() {
    local link="$1" expected_base="$2" source_dir="$3"
    if [[ ! -e "$link" && ! -L "$link" ]]; then
        ln -sfn --relative "$source_dir" "$link"
        return $?
    fi
    if cozy_link "$link" "$expected_base"; then
        rm -f "$link"
        ln -sfn --relative "$source_dir" "$link"
        return $?
    fi
    warn "Leaving non-Cozy path untouched: $link"
    return 1
}

if [[ ! -d "$THEME_SOURCE" ]]; then
    warn "No themes folder found at $THEME_SOURCE — skipping"
    exit 0
fi

mkdir -p "$THEME_DEST"

# ─── Symlink themes ───────────────────────────────────────────────────────────
found=0
LINK_FAILED=false
for theme_dir in "$THEME_SOURCE"/*/; do
    theme_name=$(basename "$theme_dir")
    theme_link="$THEME_DEST/$theme_name"

    if replace_cozy_link "$theme_link" "$THEME_SOURCE" "$theme_dir"; then
        ok "Symlinked $theme_name"
        (( found++ )) || true
    else
        LINK_FAILED=true
    fi
done

if (( found == 0 )); then
    warn "No themes found in $THEME_SOURCE"
else
    ok "$found theme(s) symlinked"
fi

# ─── Symlink wallpapers ───────────────────────────────────────────────────────
if [[ ! -d "$WALLPAPERS_BASE" ]]; then
    warn "Wallpapers not found at $WALLPAPERS_BASE — skipping wallpaper symlinks"
    exit 0
fi

found=0
for theme_wallpaper_dir in "$WALLPAPERS_BASE"/*/; do
    theme_name=$(basename "$theme_wallpaper_dir")
    theme_dir="$THEME_DEST/$theme_name"
    backgrounds_link="$theme_dir/backgrounds"

    if [[ ! -e "$theme_dir" && ! -L "$theme_dir" ]]; then
        mkdir -p "$theme_dir"
    fi
    if [[ ! -d "$theme_dir" ]]; then
        warn "Skipping $theme_name: $theme_dir is not a directory"
        LINK_FAILED=true
        continue
    fi

    if replace_cozy_link "$backgrounds_link" "$WALLPAPERS_BASE" "$theme_wallpaper_dir"; then
        ok "Wallpapers symlinked for $theme_name"
        (( found++ )) || true
    else
        LINK_FAILED=true
    fi
done

if (( found == 0 )); then
    warn "No wallpaper folders found"
else
    ok "Wallpapers symlinked for $found theme(s)"
fi

if $LINK_FAILED; then
    err "Theme linking did not complete cleanly — some paths were left untouched"
    exit 1
fi
