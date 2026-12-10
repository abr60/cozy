#!/bin/sh
# Executed by Ly before it takes control of the TTY.
# Catppuccin Mocha palette for the Linux console (OSC ]P0..P15).

if [ "$TERM" = "linux" ]; then
    COLORS="11111b f38ba8 a6e3a1 f9e2af 89b4fa cba6f7 94e2d5 cdd6f4"
    BRIGHT="45475a eba0ac a6e3a1 fab387 b4befe f5c2e7 89dceb f5e0dc"

    i=0
    for color in $COLORS $BRIGHT; do
        printf '\033]P%x%s\007' "$i" "$color"
        i=$(( i + 1 ))
    done

    clear # avoid background artifacting after changing the palette
fi

# Ensure the console loglevel is forced to 3 so ACPI errors stay out of the TTY
# (they may re-appear after early boot, especially after resume from suspend).
if [ -x /usr/bin/dmesg ]; then
    dmesg -n 3 2>/dev/null || true
fi

# Regenerate the rain animation for the actual console resolution so it always
# fills the screen (a .dur file is a fixed-size frame, unlike built-in animations).
# Ly runs this as root without a user HOME, so accept several candidate roots;
# the systemd drop-in installed by login/ly.sh normally provides COZY_PATH.
RAIN_GEN=""
for cozy_base in "${COZY_PATH:-}" "${HOME:-}/.local/share/Cozy" /usr/share/Cozy; do
    [ -n "$cozy_base" ] || continue
    if [ -x "$cozy_base/default/ly/generate-rain.py" ]; then
        RAIN_GEN="$cozy_base/default/ly/generate-rain.py"
        break
    fi
done

log_rain() {
    if command -v logger >/dev/null 2>&1; then
        logger -t cozy-ly "$*"
    fi
}

pick_console_size() {
    best_rows=""
    best_cols=""
    best_area=0
    for tty in /dev/tty1 /dev/tty /dev/tty2 /dev/console; do
        [ -c "$tty" ] || continue
        size=$(stty size < "$tty" 2>/dev/null || true)
        [ -n "$size" ] || continue
        rows=${size%% *}
        cols=${size##* }
        case "$rows$cols" in *[!0-9]*|"") continue ;; esac
        [ "$rows" -gt 0 ] && [ "$cols" -gt 0 ] || continue
        area=$((rows * cols))
        if [ "$area" -gt "$best_area" ]; then
            best_rows=$rows
            best_cols=$cols
            best_area=$area
        fi
    done
    [ -n "$best_rows" ] && [ -n "$best_cols" ] && printf '%s %s\n' "$best_rows" "$best_cols"
}

if [ -z "$RAIN_GEN" ]; then
    log_rain "generate-rain.py not found; keeping existing rain.dur"
else
    # The early boot console can briefly report the 160x50 dummy size before the
    # real DRM driver takes over. Wait a moment for the real size to settle.
    attempt=0
    size=""
    while [ "$attempt" -lt 10 ]; do
        size=$(pick_console_size || true)
        if [ -n "$size" ]; then
            set -- $size
            if [ "$1" != "50" ] || [ "$2" != "160" ]; then
                break
            fi
        fi
        attempt=$((attempt + 1))
        sleep 0.2
    done

    set -- $size
    if [ -z "$1" ] || [ -z "$2" ]; then
        log_rain "could not read console size; keeping existing rain.dur"
    else
        err=$(python3 "$RAIN_GEN" /etc/ly/rain.dur "$2" "$1" 2>&1) && rc=0 || rc=$?
        if [ "$rc" -eq 0 ]; then
            log_rain "regenerated rain.dur for ${2}x${1} using $RAIN_GEN"
        else
            log_rain "rain regeneration failed (${2}x${1}, $RAIN_GEN): $err"
        fi
    fi
fi