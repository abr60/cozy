#!/usr/bin/env bash
# =============================================================================
# extras/wallpapers.sh — Clone/update Walls repository and link wallpapers to themes
# Only Cozy-owned symlinks under Themes are ever replaced or backed up.
# =============================================================================
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Walls"

COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"
WALLS_DIR="${WALLS_DIR:-$HOME/Walls}"
THEMES_DIR="$COZY_DIR/Themes"
REPO_URL="https://github.com/abr60/Walls.git"

# ─── Clone or Update ──────────────────────────────────────────────────────────
SYNC_STATUS="skipped"
if [[ -d "$WALLS_DIR/.git" ]]; then
    msg "Walls repo found — pulling latest..."
    if spinner "Updating Walls..." git -C "$WALLS_DIR" pull --ff-only; then
        ok "Walls updated"
        SYNC_STATUS="updated"
    else
        warn "Pull failed — keeping existing Walls"
        SYNC_STATUS="failed"
    fi
elif [[ -d "$WALLS_DIR" && -n "$(ls -A "$WALLS_DIR" 2>/dev/null)" ]]; then
    warn "$WALLS_DIR is not a git repository — skipping remote sync"
    SYNC_STATUS="not-a-repo"
elif [[ -e "$WALLS_DIR" && ! -d "$WALLS_DIR" ]]; then
    warn "$WALLS_DIR exists but is not a directory — skipping"
    SYNC_STATUS="failed"
else
    if spinner "Cloning Walls..." git clone "$REPO_URL" "$WALLS_DIR"; then
        ok "Walls cloned to $WALLS_DIR"
        SYNC_STATUS="cloned"
    else
        warn "Clone failed — check network connection"
        SYNC_STATUS="failed"
    fi
fi

if [[ "$SYNC_STATUS" == "failed" ]]; then
    err "Walls source is unavailable — leaving theme links untouched"
    exit 1
fi
[[ -d "$WALLS_DIR" ]] || { err "Walls directory missing: $WALLS_DIR"; exit 1; }

# ─── Ensure Parent Themes Folder Exists ───────────────────────────────────────
# Themes may be a symlink into the Cozy repo; never turn a broken link into a
# real directory, and never delete theme directories (tracked or user-owned).
if [[ -L "$THEMES_DIR" && ! -d "$THEMES_DIR" ]]; then
    err "Themes symlink is broken: $THEMES_DIR"
    exit 1
fi
if [[ ! -d "$THEMES_DIR" ]]; then
    msg "Creating parent themes directory: $THEMES_DIR"
    mkdir -p "$THEMES_DIR"
fi

# ─── Link wallpaper folders to matching themes ────────────────────────────────
msg "Linking wallpaper directories..."

LINK_FAILED=false
linked=0
while IFS= read -r -d '' source_dir; do
    theme_name="$(basename "$source_dir")"
    target_theme_dir="$THEMES_DIR/$theme_name"
    target_link="$target_theme_dir/Walls"

    # Unmatched themes are intentionally left alone: their directories can be
    # tracked in the Cozy repo or customized by the user.
    if [[ ! -e "$target_theme_dir" && ! -L "$target_theme_dir" ]]; then
        mkdir -p "$target_theme_dir"
    fi
    if [[ ! -d "$target_theme_dir" ]]; then
        warn "Skipping $theme_name: $target_theme_dir is not a directory"
        LINK_FAILED=true
        continue
    fi

    rel_source="$(realpath --relative-to="$target_theme_dir" "$source_dir")"
    source_real="$(realpath -m -- "$source_dir")"

    if [[ -e "$target_link" && ! -L "$target_link" ]]; then
        warn "$target_link is a real file/directory — leaving it untouched"
        LINK_FAILED=true
        continue
    fi

    if [[ -L "$target_link" ]]; then
        current_target="$(readlink "$target_link")"
        if [[ "$current_target" != /* ]]; then
            current_target="$target_theme_dir/$current_target"
        fi
        resolved="$(realpath -m -- "$current_target" 2>/dev/null || true)"
        if [[ "$resolved" != "$source_real" ]]; then
            if [[ "$resolved" != "$WALLS_DIR" && "$resolved" != "$WALLS_DIR/"* ]]; then
                warn "Not a Cozy-owned link — leaving $target_link untouched"
                LINK_FAILED=true
                continue
            fi
            backup="$target_link.bak.$(date +%s).$$"
            if ! mv "$target_link" "$backup"; then
                warn "Could not back up $target_link"
                LINK_FAILED=true
                continue
            fi
            msg "Backed up old link: $backup"
        else
            ok "Link already correct: $target_link"
            linked=$((linked + 1))
            continue
        fi
    fi

    if ln -sfn "$rel_source" "$target_link"; then
        ok "Linked $theme_name -> $rel_source"
        linked=$((linked + 1))
    else
        warn "Could not link $theme_name"
        LINK_FAILED=true
    fi
done < <(find "$WALLS_DIR" -mindepth 1 -maxdepth 1 -type d ! -name '.git' -print0 2>/dev/null)

if (( linked == 0 )); then
    warn "No wallpaper folders found in $WALLS_DIR — no links created"
    LINK_FAILED=true
fi

if $LINK_FAILED; then
    err "Wallpaper linking did not complete cleanly — review the warnings above"
    exit 1
fi
if [[ "$SYNC_STATUS" == "not-a-repo" ]]; then
    warn "Wallpaper links refreshed from local files; $WALLS_DIR is not a git repository"
else
    ok "Wallpaper links are up to date ($linked linked)."
fi
