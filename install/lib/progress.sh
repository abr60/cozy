#!/usr/bin/env bash
# =============================================================================
# lib/progress.sh — Compact progress reporting for Cozy installers
# Source after helpers.sh. Modes: COZY_PROGRESS=quiet|normal|verbose
# =============================================================================

PROGRESS_MODE="${COZY_PROGRESS:-normal}"
case "$PROGRESS_MODE" in
  quiet|normal|verbose) ;;
  *) PROGRESS_MODE="normal" ;;
esac

_PC_CYAN="${_CYAN:-\033[0;36m}"
_PC_GREEN="${_GREEN:-\033[0;32m}"
_PC_YELLOW="${_YELLOW:-\033[1;33m}"
_PC_RED="${_RED:-\033[0;31m}"
_PC_MUTED="${_MUTED:-\033[0;37m}"
_PC_BOLD="${_BOLD:-\033[1m}"
_PC_RESET="${_NC:-\033[0m}"

_progress_now_ms() {
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    local micros="${EPOCHREALTIME/./}"
    printf '%s\n' "${micros:0:13}"
  else
    date +%s%3N 2>/dev/null || printf '0\n'
  fi
}

_progress_duration() {
  local ms="${1:-0}"
  if (( ms < 1000 )); then
    printf '%dms' "$ms"
  elif (( ms < 60000 )); then
    printf '%ds' "$((ms / 1000))"
  else
    printf '%dm%02ds' "$((ms / 60000))" "$(((ms % 60000) / 1000))"
  fi
}

_progress_eta_ms() {
  local done_weight="${PROGRESS_DONE_WEIGHT:-0}" elapsed_ms remaining factor base_ms
  if (( done_weight <= 0 )); then
    printf '%s\n' "$(( ${PROGRESS_TOTAL_WEIGHT:-0} * 1000 ))"
    return
  fi
  elapsed_ms=$(( $(_progress_now_ms) - ${PROGRESS_START_MS:-$(_progress_now_ms)} ))
  remaining=$(( ${PROGRESS_TOTAL_WEIGHT:-0} - done_weight ))
  (( remaining < 0 )) && remaining=0
  # Scale the rough weights by observed pace, but clamp wild first-step swings.
  factor=$(( (elapsed_ms * 100) / (done_weight * 1000 + 1) ))
  if (( factor < 25 )); then factor=25; fi
  if (( factor > 400 )); then factor=400; fi
  base_ms=$(( remaining * 1000 * factor / 100 ))
  printf '%s\n' "$base_ms"
}

_progress_eta() {
  local ms
  ms="$(_progress_eta_ms)"
  if (( ms < 60000 )); then
    printf '~%ds' "$(( (ms + 999) / 1000 ))"
  elif (( ms < 3600000 )); then
    printf '~%d min' "$(( (ms + 59999) / 60000 ))"
  else
    printf '~%d h' "$(( (ms + 3599999) / 3600000 ))"
  fi
}

progress_init() {
  PROGRESS_TOTAL="${1:-0}"
  PROGRESS_LOG="${2:-$HOME/.local/state/Cozy/logs/cozy-progress.log}"
  [[ -n "${3:-}" ]] && PROGRESS_MODE="$3"
  PROGRESS_TOTAL_WEIGHT="${4:-$((PROGRESS_TOTAL * 3))}"

  PROGRESS_INDEX=0
  PROGRESS_OK=0
  PROGRESS_WARN=0
  PROGRESS_FAIL=0
  PROGRESS_SKIP=0
  PROGRESS_DONE_WEIGHT=0
  PROGRESS_ISSUES=()
  PROGRESS_START_MS="$(_progress_now_ms)"

  mkdir -p "$(dirname "$PROGRESS_LOG")" 2>/dev/null || true
  {
    printf 'Cozy progress log — %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    printf 'Mode: %s\nSteps: %s\n\n' "$PROGRESS_MODE" "$PROGRESS_TOTAL"
  } > "$PROGRESS_LOG" 2>/dev/null || true
}

progress_begin() {
  local group="${1:-Cozy}" label="${2:-step}" weight="${3:-3}"
  PROGRESS_INDEX=$((PROGRESS_INDEX + 1))
  PROGRESS_CURRENT_WEIGHT="$weight"
  PROGRESS_CURRENT_GROUP="$group"
  PROGRESS_CURRENT_LABEL="$label"
  PROGRESS_STEP_START_MS="$(_progress_now_ms)"

  if [[ "$PROGRESS_MODE" != "quiet" ]]; then
    local elapsed eta
    elapsed="$(_progress_duration $(( PROGRESS_STEP_START_MS - ${PROGRESS_START_MS:-$PROGRESS_STEP_START_MS} )))"
    eta="$(_progress_eta)"
    printf '%b[%2d/%2d]%b %s elapsed · %-8s %s → %s\n' \
      "$_PC_CYAN" "$PROGRESS_INDEX" "$PROGRESS_TOTAL" "$_PC_RESET" \
      "$elapsed" "$eta" "$group" "$label"
  fi
  printf '\n[%d/%d] %s — %s\n' \
    "$PROGRESS_INDEX" "$PROGRESS_TOTAL" "$group" "$label" >> "$PROGRESS_LOG" 2>/dev/null || true
}

progress_end() {
  local status="${1:-ok}" reason="${2:-}" ms dur symbol colour
  local step_start="${PROGRESS_STEP_START_MS:-$(_progress_now_ms)}"
  ms=$(( $(_progress_now_ms) - step_start ))
  PROGRESS_DONE_WEIGHT=$(( PROGRESS_DONE_WEIGHT + ${PROGRESS_CURRENT_WEIGHT:-3} ))
  dur="$(_progress_duration "$ms")"

  case "$status" in
    ok)
      PROGRESS_OK=$((PROGRESS_OK + 1))
      if [[ "$PROGRESS_MODE" != "quiet" ]]; then
        printf '  %b✓%b done (%s)\n' "$_PC_GREEN" "$_PC_RESET" "$dur"
      fi
      printf '  OK (%s)\n' "$dur" >> "$PROGRESS_LOG" 2>/dev/null || true
      ;;
    warn|fail|skip)
      case "$status" in
        warn)
          PROGRESS_WARN=$((PROGRESS_WARN + 1))
          symbol="!" colour="$_PC_YELLOW" word="warn"
          ;;
        fail)
          PROGRESS_FAIL=$((PROGRESS_FAIL + 1))
          symbol="✗" colour="$_PC_RED" word="fail"
          ;;
        skip)
          PROGRESS_SKIP=$((PROGRESS_SKIP + 1))
          symbol="–" colour="$_PC_MUTED" word="skip"
          ;;
      esac
      [[ -z "$reason" ]] || reason=": $reason"
      printf '  %b%s%b %s (%s)%s\n' \
        "$colour" "$symbol" "$_PC_RESET" "$word" "$dur" "$reason"
      PROGRESS_ISSUES+=("  $symbol ${PROGRESS_CURRENT_GROUP:-Cozy} → ${PROGRESS_CURRENT_LABEL:-step}${reason}")
      printf '  %s (%s)%s\n' "$word" "$dur" "$reason" >> "$PROGRESS_LOG" 2>/dev/null || true
      ;;
  esac
}

progress_skip() {
  local group="${1:-Cozy}" label="${2:-step}" weight="${3:-3}" reason="${4:-not applicable}"
  progress_begin "$group" "$label" "$weight"
  progress_end skip "$reason"
}

progress_run() {
  local script="$1" label="$2" group="$3" weight="$4" stream="$5"
  local on_fail="${6:-warn}"
  shift 6
  local install_dir="${INSTALL_DIR:-$HOME/.local/share/Cozy/install}"
  local full_path="$install_dir/$script"

  progress_begin "$group" "$label" "$weight"
  if [[ ! -f "$full_path" ]]; then
    progress_end "$on_fail" "script not found: $script"
    return 1
  fi
  if ! chmod +x "$full_path"; then
    progress_end "$on_fail" "could not mark executable: $script"
    return 1
  fi

  local ret=0
  if [[ "$stream" == "yes" || "$PROGRESS_MODE" == "verbose" ]]; then
    if [[ -w "$PROGRESS_LOG" ]]; then
      bash "$full_path" "$@" 2>&1 | tee -a "$PROGRESS_LOG"
      ret=${PIPESTATUS[0]}
    else
      bash "$full_path" "$@" 2>&1
      ret=$?
    fi
  else
    local step_log
    step_log="$(mktemp "${TMPDIR:-/tmp}/cozy-step.XXXXXX")" || {
      progress_end fail "could not create a temporary log"
      return 1
    }
    if bash "$full_path" "$@" > "$step_log" 2>&1; then
      ret=0
    else
      ret=$?
    fi
    {
      printf '\n--- %s output ---\n' "$label"
      cat "$step_log"
    } >> "$PROGRESS_LOG" 2>/dev/null || true
    if (( ret != 0 )); then
      printf '  %b┆%b last lines:\n' "$_PC_MUTED" "$_PC_RESET"
      tail -n 20 "$step_log" 2>/dev/null | sed 's/^/  ┆ /' || true
    fi
    rm -f "$step_log" || true
  fi

  if (( ret == 0 )); then
    progress_end ok
  else
    progress_end "$on_fail" "exit $ret"
  fi
  return "$ret"
}

# Step format: script|group|label|weight-seconds|stream|on-failure|args
progress_steps_total() {
  local sum=0 step script group label weight stream on_fail args
  for step in "$@"; do
    IFS='|' read -r script group label weight stream on_fail args <<< "$step"
    sum=$(( sum + ${weight:-3} ))
  done
  printf '%s\n' "$sum"
}

progress_run_steps() {
  local step script group label weight stream on_fail args ret
  for step in "$@"; do
    IFS='|' read -r script group label weight stream on_fail args <<< "$step"
    local -a extra=()
    if [[ -n "$args" ]]; then
      read -r -a extra <<< "$args"
    fi
    if ! progress_run "$script" "$label" "$group" "$weight" "$stream" "$on_fail" "${extra[@]}"; then
      if [[ "$on_fail" == "fail" ]]; then
        return 1
      fi
    fi
  done
  return 0
}

progress_warn() {
  PROGRESS_WARN=$((PROGRESS_WARN + 1))
  PROGRESS_ISSUES+=("  ! note: $*")
  printf '  %b!%b %s\n' "$_PC_YELLOW" "$_PC_RESET" "$*"
  printf '  WARN: %s\n' "$*" >> "$PROGRESS_LOG" 2>/dev/null || true
}

progress_fail() {
  PROGRESS_FAIL=$((PROGRESS_FAIL + 1))
  PROGRESS_ISSUES+=("  ✗ note: $*")
  printf '  %b✗%b %s\n' "$_PC_RED" "$_PC_RESET" "$*"
  printf '  FAIL: %s\n' "$*" >> "$PROGRESS_LOG" 2>/dev/null || true
}

progress_elapsed() {
  _progress_duration $(( $(_progress_now_ms) - ${PROGRESS_START_MS:-$(_progress_now_ms)} ))
}

progress_summary() {
  local extra=("$@")
  local elapsed
  elapsed="$(progress_elapsed)"

  printf '\n%b── SUMMARY ──%b\n' "$_PC_BOLD" "$_PC_RESET"
  printf 'Done in %s — %d ok, %d warnings, %d failed, %d skipped\n' \
    "$elapsed" "$PROGRESS_OK" "$PROGRESS_WARN" "$PROGRESS_FAIL" "$PROGRESS_SKIP"
  if (( ${#PROGRESS_ISSUES[@]} > 0 )); then
    printf 'Issues:\n'
    printf '%s\n' "${PROGRESS_ISSUES[@]}"
  fi
  printf 'Full log: %s\n' "$PROGRESS_LOG"
  if (( ${#extra[@]} > 0 )); then
    echo ""
    printf '%s\n' "${extra[@]}"
  fi
}
