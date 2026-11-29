#!/usr/bin/env bash
# =============================================================================
# Cozy - Post-Install Wizard
# Phase 1: Select  — multi-select, space to toggle
# Phase 2: Input   — collect details for steps that need them
# Phase 3: Confirm — summary table, loop back if rejected
# Phase 4: Execute — run in order with step counter
# =============================================================================

set -uo pipefail

DOTS_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
export COZY_PATH="${COZY_PATH:-$HOME/.local/share/Cozy}"
export COZY_PATH="$COZY_PATH"
export COZY_DIR="$COZY_PATH"
export INSTALL_DIR="$DOTS_DIR/install"
STATE_DIR="$HOME/.local/state/Cozy/post-install"
LOG_DIR="$HOME/.local/state/Cozy/logs"

mkdir -p "$STATE_DIR" "$LOG_DIR"

source "$INSTALL_DIR/lib/helpers.sh"
source "$INSTALL_DIR/lib/progress.sh"

# Every screen below is rendered with gum; install it before first use.
if ! has_gum; then
    msg "gum is required for the post-install wizard"
    ensure_installed gum || die "Could not install gum — install it manually and re-run"
fi

# =============================================================================
# HELPERS
# =============================================================================

is_done()   { [[ -f "$STATE_DIR/$1.done" ]]; }
mark_done() { [[ -n "$1" ]] && touch "$STATE_DIR/$1.done"; }

valid_email() {
    [[ "$1" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]
}

valid_git_name() {
    [[ -n "$1" && "$1" != -* && "$1" != *,* && "$1" != *$'\n'* && ${#1} -le 100 ]]
}

is_thinkpad() {
    local dmi="/sys/devices/virtual/dmi/id"
    for file in product_family product_name board_name sys_vendor; do
        [[ -r "$dmi/$file" ]] || continue
        grep -qi "thinkpad" "$dmi/$file" && return 0
    done
    return 1
}

show_screen() { print_logo; }

# =============================================================================
# INTRO
# =============================================================================
show_screen

gum style \
    --foreground "$C_PRIMARY" \
    --padding "0 0 0 $PADDING_LEFT" \
    "  Post-Install Setup"

echo ""

gum style \
    --foreground "$C_MUTED" \
    --padding "0 0 0 $PADDING_LEFT" \
    "  Select what you want to set up." \
    "  Completed steps are hidden. Nothing runs until you confirm."

echo ""

# =============================================================================
# PHASE 1 — MULTI-SELECT
# =============================================================================

run_selection() {
    # Build pending options with tab-separated descriptions
    local items=()

    ! is_done "extra-packages"   && items+=("Extra Packages	VSCode, Obsidian, Telegram, yazi, kdenlive...")
    ! is_done "git"              && items+=("Git Identity	Set global name and email")
    ! is_done "gpu-drivers"      && items+=("GPU Drivers	Install drivers for your hardware")
    ! is_done "hyprland-plugins" && items+=("Hyprland Plugins	Installed via hyprpm")
    is_laptop && ! is_done "fingerprint" && items+=("Fingerprint	Enroll for sudo and login")
    ! is_done "howdy"            && items+=("Howdy	Face recognition for sudo")
    is_thinkpad && ! is_done "thinkfan"    && items+=("Thinkfan	Fan curve control (ThinkPad)")
    is_thinkpad && ! is_done "easyeffects" && items+=("EasyEffects	Dolby-tuned audio presets (ThinkPad)")
    ! is_done "waydroid"         && items+=("Waydroid	Android container")
    ! is_done "wallpapers"       && items+=("Wallpapers	Clone Cozy wallpapers to ~/Walls")
    ! is_done "spicetify"        && items+=("Spicetify	Apply theme to Spotify")
    ! is_done "ssh"              && items+=("SSH Key	Generate ED25519 key")

    if [[ ${#items[@]} -eq 0 ]]; then
        gum style --foreground "$C_MUTED" --padding "0 0 0 $PADDING_LEFT" \
            "  Nothing left to do — all steps are marked done."
        exit 0
    fi

    show_screen

    gum style \
        --foreground "$C_PRIMARY" \
        --padding "0 0 0 $PADDING_LEFT" \
        "  Post-Install Setup"

    echo ""

    SELECTED=$(printf '%s\n' "${items[@]}" | gum choose \
        --no-limit \
        --header "  space to toggle  ·  enter to confirm" \
        --height 20)

    echo ""
}

# =============================================================================
# PHASE 2 — COLLECT EXTRA INPUT
# =============================================================================

collect_inputs() {
    DO_EXTRA=false
    DO_GIT=false;  GIT_NAME=""; GIT_EMAIL=""
    DO_GPU=false
    DO_PLUGINS=false
    DO_FINGERPRINT=false
    DO_HOWDY=false
    DO_THINKFAN=false
    DO_EASYEFFECTS=false
    DO_WAYDROID=false
    DO_WALLPAPERS=false
    DO_SPICETIFY=false
    DO_SSH=false;  SSH_EMAIL=""

    grep -q "^Extra Packages"    <<< "$SELECTED" && DO_EXTRA=true
    grep -q "^GPU Drivers"       <<< "$SELECTED" && DO_GPU=true
    grep -q "^Hyprland Plugins"  <<< "$SELECTED" && DO_PLUGINS=true
    grep -q "^Fingerprint"       <<< "$SELECTED" && DO_FINGERPRINT=true
    grep -q "^Howdy"             <<< "$SELECTED" && DO_HOWDY=true
    grep -q "^Thinkfan"          <<< "$SELECTED" && DO_THINKFAN=true
    grep -q "^EasyEffects"       <<< "$SELECTED" && DO_EASYEFFECTS=true
    grep -q "^Waydroid"          <<< "$SELECTED" && DO_WAYDROID=true
    grep -q "^Wallpapers"        <<< "$SELECTED" && DO_WALLPAPERS=true
    grep -q "^Spicetify"         <<< "$SELECTED" && DO_SPICETIFY=true

    if grep -q "^Git Identity" <<< "$SELECTED"; then
        DO_GIT=true
        show_screen
        gum style --foreground "$C_PRIMARY" --padding "0 0 0 $PADDING_LEFT" \
            "  Git Identity"
        echo ""
        GIT_NAME=$(gum input --placeholder "Your Name")
        GIT_EMAIL=$(gum input --placeholder "your@email.com")
        if ! valid_git_name "$GIT_NAME" || ! valid_email "$GIT_EMAIL"; then
            warn "Invalid name or email — skipping Git Identity"
            DO_GIT=false
            GIT_NAME=""
            GIT_EMAIL=""
        fi
        echo ""
    fi

    if grep -q "^SSH Key" <<< "$SELECTED"; then
        DO_SSH=true
        show_screen
        gum style --foreground "$C_PRIMARY" --padding "0 0 0 $PADDING_LEFT" \
            "  SSH Key  —  ED25519"
        echo ""
        SSH_EMAIL=$(gum input --placeholder "your@email.com")
        if ! valid_email "$SSH_EMAIL"; then
            warn "Invalid email — skipping SSH Key"
            DO_SSH=false
            SSH_EMAIL=""
        fi
        echo ""
    fi
}

# =============================================================================
# PHASE 3 — SUMMARY + CONFIRM LOOP
# =============================================================================

show_summary() {
    show_screen

    gum style --foreground "$C_ACCENT" --padding "0 0 0 $PADDING_LEFT" \
        "  Review"
    echo ""

    local rows="Step,Action"
    [[ "$DO_EXTRA"       == true ]] && rows+=$'\n'"Extra Packages,Install"
    [[ "$DO_GIT"         == true ]] && rows+=$'\n'"Git Identity,$GIT_NAME <$GIT_EMAIL>"
    [[ "$DO_GPU"         == true ]] && rows+=$'\n'"GPU Drivers,Install"
    [[ "$DO_PLUGINS"     == true ]] && rows+=$'\n'"Hyprland Plugins,Install"
    [[ "$DO_FINGERPRINT" == true ]] && rows+=$'\n'"Fingerprint,Enroll"
    [[ "$DO_HOWDY"       == true ]] && rows+=$'\n'"Howdy,Enroll"
    [[ "$DO_THINKFAN"    == true ]] && rows+=$'\n'"Thinkfan,Configure"
    [[ "$DO_EASYEFFECTS" == true ]] && rows+=$'\n'"EasyEffects,Install"
    [[ "$DO_WAYDROID"    == true ]] && rows+=$'\n'"Waydroid,Install"
    [[ "$DO_WALLPAPERS"  == true ]] && rows+=$'\n'"Wallpapers,Clone"
    [[ "$DO_SPICETIFY"   == true ]] && rows+=$'\n'"Spicetify,Apply"
    [[ "$DO_SSH"         == true ]] && rows+=$'\n'"SSH Key,$SSH_EMAIL"

    if [[ "$rows" == "Step,Action" ]]; then
        gum style --foreground "$C_MUTED" --padding "0 0 0 $PADDING_LEFT" \
            "  Nothing selected — nothing will run."
    else
        echo "$rows" | gum table \
            --border rounded \
            --border.foreground "$C_BORDER" \
            --cell.foreground "$C_MUTED" \
            --header.foreground "$C_PRIMARY" \
            -p
    fi

    echo ""
}

MAX_ATTEMPTS=3
ATTEMPT=0
while true; do
    (( ATTEMPT++ )) || true
    run_selection
    if [[ -z "${SELECTED:-}" ]]; then
        warn "Nothing selected — aborting without changes"
        exit 0
    fi
    collect_inputs
    show_summary

    if gum confirm "Run it" --affirmative="Yes" --negative="Change it"; then
        break
    fi
    if (( ATTEMPT >= MAX_ATTEMPTS )); then
        warn "Confirmation failed $MAX_ATTEMPTS times — aborting without changes"
        exit 1
    fi
    gum style --foreground "$C_MUTED" --padding "0 0 0 $PADDING_LEFT" \
        "  Starting over..."
    sleep 1
done

# =============================================================================
# PHASE 4 — EXECUTE
# =============================================================================

# Step format: target|group|label|weight-seconds|stream|marker|args
POST_STEPS=()
[[ "$DO_EXTRA"       == true ]] && POST_STEPS+=("packaging/packages|Packages|Extra Packages|180|yes|extra-packages|extra")
[[ "$DO_GIT"         == true ]] && POST_STEPS+=("@git|Identity|Git Identity|2|no|git|")
[[ "$DO_GPU"         == true ]] && POST_STEPS+=("extras/gpu-driver.sh|Hardware|GPU Drivers|60|yes|gpu-drivers|")
[[ "$DO_PLUGINS"     == true ]] && POST_STEPS+=("extras/plugins.sh|Plugins|Hyprland Plugins|30|yes|hyprland-plugins|")
[[ "$DO_FINGERPRINT" == true ]] && POST_STEPS+=("@fingerprint|Login|Fingerprint|45|yes|fingerprint|")
[[ "$DO_HOWDY"       == true ]] && POST_STEPS+=("extras/howdy.sh|Login|Howdy|60|yes|howdy|")
[[ "$DO_THINKFAN"    == true ]] && POST_STEPS+=("extras/thinkfan.sh|Hardware|Thinkfan|10|no|thinkfan|")
[[ "$DO_EASYEFFECTS" == true ]] && POST_STEPS+=("extras/easyeffects.sh|Hardware|EasyEffects|30|yes|easyeffects|")
[[ "$DO_WAYDROID"    == true ]] && POST_STEPS+=("extras/waydroid.sh|Extras|Waydroid|30|yes|waydroid|")
[[ "$DO_WALLPAPERS"  == true ]] && POST_STEPS+=("extras/wallpapers.sh|Extras|Wallpapers|60|yes|wallpapers|")
[[ "$DO_SPICETIFY"   == true ]] && POST_STEPS+=("extras/spicetify.sh|Apps|Spicetify|20|no|spicetify|")
[[ "$DO_SSH"         == true ]] && POST_STEPS+=("@ssh|Identity|SSH Key|3|no|ssh|")

NEEDS_REBOOT=false

STAMP="$(date +%Y%m%d-%H%M%S)"
PROGRESS_LOG="$LOG_DIR/post-install-$STAMP.log"
progress_init "${#POST_STEPS[@]}" "$PROGRESS_LOG" "" \
  "$(progress_steps_total "${POST_STEPS[@]}")"

run_post_step() {
    local step="$1" target group label weight stream marker args
    IFS='|' read -r target group label weight stream marker args <<< "$step"
    local -a extra=()
    if [[ -n "$args" ]]; then
        read -r -a extra <<< "$args"
    fi

    case "$target" in
        @git)
            progress_begin "$group" "$label" "$weight"
            if git config --global user.name "$GIT_NAME" &&
               git config --global user.email "$GIT_EMAIL"; then
                progress_end ok
                mark_done "$marker"
            else
                progress_end warn "could not set identity"
            fi
            ;;
        @fingerprint)
            progress_begin "$group" "$label" "$weight"
            if fprintd-enroll; then
                progress_end ok
                mark_done "$marker"
            else
                progress_end warn "enrollment failed"
            fi
            ;;
        @ssh)
            progress_begin "$group" "$label" "$weight"
            if [[ -e "$HOME/.ssh/id_ed25519" || -L "$HOME/.ssh/id_ed25519" ]]; then
                progress_end warn "key already exists"
            elif ssh-keygen -t ed25519 -C "$SSH_EMAIL" -f "$HOME/.ssh/id_ed25519" -N ""; then
                progress_end ok
                mark_done "$marker"
                if [[ -f "$HOME/.ssh/id_ed25519.pub" ]]; then
                    echo ""
                    gum style --foreground "$C_TEAL" --padding "0 0 0 $PADDING_LEFT" \
                        "  Public key (add to GitHub/GitLab):"
                    echo ""
                    gum style --foreground "$C_MUTED" --padding "0 0 0 $PADDING_LEFT" \
                        "$(cat "$HOME/.ssh/id_ed25519.pub")"
                fi
            else
                progress_end warn "key generation failed"
            fi
            ;;
        *)
            if progress_run "$target" "$label" "$group" "$weight" "$stream" warn "${extra[@]}"; then
                mark_done "$marker"
                case "$marker" in
                    gpu-drivers|hyprland-plugins|waydroid) NEEDS_REBOOT=true ;;
                esac
            fi
            ;;
    esac
}

show_screen
gum style --foreground "$C_PRIMARY" --padding "0 0 0 $PADDING_LEFT" \
    "  Executing..."
echo ""

for step in "${POST_STEPS[@]}"; do
    run_post_step "$step"
done

# =============================================================================
# DONE
# =============================================
FINAL_NOTES=(
    "Re-run: bash \"$COZY_PATH/post-install.sh\""
    "Force redo: rm \"$STATE_DIR/<step>.done\""
)
if [[ "$NEEDS_REBOOT" == true ]]; then
    FINAL_NOTES+=("Reboot recommended to apply this session's changes.")
fi
progress_summary "${FINAL_NOTES[@]}"
