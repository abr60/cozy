#!/usr/bin/env bash
# =============================================================================
# extras/easyeffects.sh — Install EasyEffects DSP presets for ThinkPad T14 Gen 2
# Downloads Dolby IRS files and installs presets
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "EasyEffects DSP"

COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"
PRESET_SOURCE="$COZY_DIR/system/easyeffects/presets"
IRS_DEST="$HOME/.local/share/easyeffects/irs"
PRESET_DEST="$HOME/.local/share/easyeffects/output"
IRS_BASE_URL="https://github.com/shuhaowu/linux-thinkpad-speaker-improvements/raw/main/ThinkPadT14Gen1"

# ─── Install EasyEffects packages via the tagged package list ─────────────────
if ! command -v easyeffects &>/dev/null; then
    msg "Installing EasyEffects packages..."
    bash "$(dirname "${BASH_SOURCE[0]}")/../packaging/packages" extra --tag easyeffects
fi

mkdir -p "$IRS_DEST" "$PRESET_DEST"

irs_valid() {
    local file="$1"
    [[ -s "$file" ]] || return 1
    # curl -f rejects HTTP errors, but a proxy can still return an HTML page.
    ! head -c 128 "$file" | grep -qiE '<(!doctype|html)|<meta'
}

json_valid() {
    local file="$1"
    [[ -s "$file" ]] || return 1
    if command -v python3 &>/dev/null; then
        python3 -c 'import json, sys; json.load(open(sys.argv[1]))' "$file" &>/dev/null
    elif command -v jq &>/dev/null; then
        jq empty "$file" &>/dev/null
    else
        # No validator available: treat the file as unverified rather than valid.
        return 1
    fi
}

SETUP_FAILED=false

# ─── Download IRS files ───────────────────────────────────────────────────────
msg "Downloading Dolby IRS files for ThinkPad T14..."

declare -A IRS_FILES=(
    ["T14-Dolby-Music.irs"]="DolbyMusicBalanced.irs"
    ["T14-Dolby-Movie.irs"]="DolbyMovieBalanced.irs"
    ["T14-Dolby-Game.irs"]="DolbyGameBalanced.irs"
    ["T14-Dolby-Voice.irs"]="DolbyVoiceBalanced.irs"
)

valid_irs=0
for local_name in "${!IRS_FILES[@]}"; do
    remote_name="${IRS_FILES[$local_name]}"
    dest="$IRS_DEST/$local_name"

    if [[ -f "$dest" ]] && irs_valid "$dest"; then
        ok "Already exists: $local_name"
        valid_irs=$((valid_irs + 1))
        continue
    fi
    [[ ! -e "$dest" ]] || warn "Replacing invalid asset: $local_name"

    tmp="$(mktemp "$IRS_DEST/.${local_name}.XXXXXX")"
    if spinner "Downloading $local_name..." \
        curl -fsSL "$IRS_BASE_URL/$remote_name" -o "$tmp" && irs_valid "$tmp"; then
        mv -f "$tmp" "$dest"
        ok "Downloaded $local_name"
        valid_irs=$((valid_irs + 1))
    else
        warn "Failed to download a valid $local_name — removing partial file"
        rm -f "$tmp" "$dest"
        SETUP_FAILED=true
    fi
done

# ─── Copy presets ─────────────────────────────────────────────────────────────
PRESETS_OK=false
if [[ -d "$PRESET_SOURCE" ]]; then
    shopt -s nullglob
    jsons=("$PRESET_SOURCE"/*.json)
    shopt -u nullglob

    if [[ ${#jsons[@]} -eq 0 ]]; then
        warn "No .json presets found in $PRESET_SOURCE"
        SETUP_FAILED=true
    else
        PRESETS_OK=true
        for json in "${jsons[@]}"; do
            if ! json_valid "$json"; then
                warn "Invalid preset file: $json"
                PRESETS_OK=false
                SETUP_FAILED=true
            fi
        done
        if $PRESETS_OK && cp "${jsons[@]}" "$PRESET_DEST/"; then
            ok "EasyEffects presets installed (${#jsons[@]} file(s))"
        else
            warn "Could not install EasyEffects presets"
            SETUP_FAILED=true
        fi
    fi
else
    warn "Preset source not found at $PRESET_SOURCE — skipping"
    SETUP_FAILED=true
fi

if $SETUP_FAILED || [[ $valid_irs -ne ${#IRS_FILES[@]} ]] || ! $PRESETS_OK; then
    err "EasyEffects setup did not complete — assets are missing or invalid"
    exit 1
fi
ok "EasyEffects setup complete ($valid_irs IRS files and presets verified)"
