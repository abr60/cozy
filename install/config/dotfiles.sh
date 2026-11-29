#!/usr/bin/env bash
# =============================================================================
# config/dotfiles.sh — Symlink config/ → ~/.config via GNU Stow
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/backup.sh"

section "Config Symlinks (Stow)"

# Resolve real path — Stow doesn't handle symlinked source dirs reliably
COZY_REAL="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
CONFIG_DEST="$HOME/.config"
STOW_DIR="$COZY_REAL/config"

ensure_installed stow

if [[ ! -d "$STOW_DIR" ]]; then
    die "$STOW_DIR not found — cannot stow"
fi

# ─── Select which top-level config entries Stow is allowed to link ────────────
# Stow owns the package "config"; --ignore keeps unselected nodes (notably nvim,
# whose LazyVim config lives standalone at ~/.config/nvim) out of the package.
STOW_NAMES=()
for d in "$STOW_DIR"/*/; do
    [[ -d "$d" ]] || continue
    b="$(basename "$d")"
    [[ "$b" == "nvim" ]] && continue
    STOW_NAMES+=("$b")
done
# Files at the package root (starship.toml, gtkrc, ...) stay in the selection;
# Stow links them into ~/.config just like the selected subdirectories.
TOPLEVEL_NAMES=()
for f in "$STOW_DIR"/*; do
    [[ -f "$f" || -L "$f" ]] || continue
    b="$(basename "$f")"
    TOPLEVEL_NAMES+=("$b")
    STOW_NAMES+=("$b")
done

IGNORE_NAMES=()
for d in "$STOW_DIR"/*/; do
    b="$(basename "$d")"
    selected=false
    for name in "${STOW_NAMES[@]}"; do
        if [[ "$name" == "$b" ]]; then selected=true; break; fi
    done
    [[ "$selected" == false ]] && IGNORE_NAMES+=("$b")
done
IGNORE_REGEX=""
if (( ${#IGNORE_NAMES[@]} > 0 )); then
    IGNORE_REGEX="^($(IFS='|'; printf '%s' "${IGNORE_NAMES[*]}"))$"
fi

# ─── Remove stale links left by older runs that stowed the whole package ─────
NVIM_LINK="$CONFIG_DEST/nvim"
if [[ -L "$NVIM_LINK" ]]; then
    nvim_source="$(readlink -f -- "$STOW_DIR/nvim" 2>/dev/null || true)"
    if [[ -n "$nvim_source" && "$(readlink -f -- "$NVIM_LINK" 2>/dev/null || true)" == "$nvim_source" ]]; then
        remove_path "$NVIM_LINK" && ok "Removed stale nvim stow link: $NVIM_LINK"
    fi
fi

# ─── Remove existing targets to prevent Stow fold conflicts ──────────────────
msg "Clearing existing config targets..."
for dir in "${STOW_NAMES[@]}"; do
    target="$CONFIG_DEST/$dir"
    if [[ -e "$target" || -L "$target" ]]; then
        # Back up first: never discard an existing config without a restore path.
        if ! backup_file "$target"; then
            warn "Could not back up $target — leaving it untouched"
            continue
        fi
        if [[ -d "$target" && ! -L "$target" ]]; then
            remove_path "$target" --dir || { warn "Could not clear: $target"; continue; }
        else
            remove_path "$target" || { warn "Could not clear: $target"; continue; }
        fi
        ok "Cleared: $target (backup saved)"
    fi
done

# ─── Stow only the selected entries ───────────────────────────────────────────
mkdir -p "$CONFIG_DEST"
msg "Running stow..."
cd "$COZY_REAL"
if [[ -n "$IGNORE_REGEX" ]]; then
    stow --target="$CONFIG_DEST" --verbose=1 --ignore="$IGNORE_REGEX" config
else
    stow --target="$CONFIG_DEST" --verbose=1 config
fi
ok "Stow complete — selected config entries linked from $STOW_DIR"

# Repair any top-level file Stow could not link (e.g. after a partial run).
for name in "${TOPLEVEL_NAMES[@]}"; do
    target="$CONFIG_DEST/$name"
    if [[ ! -e "$target" && ! -L "$target" ]]; then
        ln -s --relative "$STOW_DIR/$name" "$target"
    fi
done

# ─── GTK bookmarks (template → per-user) ────────────────────────────────────
# config/gtk-3.0/bookmarks is user-specific (contains $HOME) and is
# gitignored; generate it from the matugen template if missing. Never write it
# through the Stow symlink into the repository source.
GTK_BOOKMARKS_SRC="$STOW_DIR/matugen/templates/gtk-3.0/bookmarks"
GTK_DIR="$CONFIG_DEST/gtk-3.0"
GTK_BOOKMARKS_DST="$GTK_DIR/bookmarks"
if [[ -f "$GTK_BOOKMARKS_SRC" ]]; then
    if [[ -L "$GTK_DIR" ]]; then
        gtk_stow_source="$(readlink -f -- "$GTK_DIR" 2>/dev/null || true)"
        if [[ -d "$gtk_stow_source" ]]; then
            remove_path "$GTK_DIR" || warn "Could not unfold: $GTK_DIR"
            mkdir -p "$GTK_DIR"
            for entry in "$gtk_stow_source"/*; do
                [[ -f "$entry" || -L "$entry" || -d "$entry" ]] || continue
                b="$(basename "$entry")"
                [[ "$b" == "bookmarks" ]] && continue
                ln -s --relative "$entry" "$GTK_DIR/$b"
            done
            ok "Unfolded $GTK_DIR for generated bookmarks"
        fi
    fi
    if [[ -d "$GTK_DIR" && ! -L "$GTK_DIR" ]]; then
        mkdir -p "$GTK_DIR"
        # Expand $HOME placeholder in template to actual home path
        sed "s|\$HOME|$HOME|g" "$GTK_BOOKMARKS_SRC" > "$GTK_BOOKMARKS_DST"
        ok "GTK bookmarks generated at $GTK_BOOKMARKS_DST"
    else
        warn "Could not prepare $GTK_DIR for generated bookmarks"
    fi
fi

# ─── Script permissions ───────────────────────────────────────────────────────
find "$CONFIG_DEST/hypr/scripts" -type f -exec chmod +x {} + 2>/dev/null || true
ok "Script permissions updated"

# ─── Output directories ───────────────────────────────────────────────────────
mkdir -p "$HOME/Pictures/Screenshots"
mkdir -p "$HOME/Videos/Screen Recordings"
ok "Output directories created"

# ─── Animation symlink default ────────────────────────────────────────────────
ANIM_DIR="$CONFIG_DEST/hypr/animations"
ANIM_LINK="$CONFIG_DEST/hypr/animations.lua"
if [[ -d "$ANIM_DIR" && ! -L "$ANIM_LINK" ]]; then
    ln -sfn --relative "$ANIM_DIR/fast.lua" "$ANIM_LINK"
    ok "Animation symlink set to fast.lua (default)"
fi
