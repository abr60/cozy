#!/usr/bin/env bash
# =============================================================================
# system/acpi-loglevel.sh — Keep harmless ACPI firmware errors off the TTY
# /etc/kernel/cmdline is authoritative; never write KERNEL_CMDLINE drop-ins.
# =============================================================================

set -euo pipefail
set -f # never glob kernel command line tokens
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "ACPI Console Log Level"

CMDLINE_FILE="/etc/kernel/cmdline"
STAMP="$(date +%Y%m%d-%H%M%S)"

if ! sudo test -s "$CMDLINE_FILE"; then
  warn "$CMDLINE_FILE not found; run refresh-limine first"
  exit 0
fi

read_cmdline() {
  sudo cat "$CMDLINE_FILE" |
    tr '\n' ' ' | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'
}

CURRENT="$(read_cmdline)"
DESIRED=""
SEEN=0
for token in $CURRENT; do
  if [[ "$token" == loglevel=* ]]; then
    if (( ! SEEN )); then
      DESIRED+=" loglevel=3"
      SEEN=1
    fi
  else
    DESIRED+=" $token"
  fi
done
(( SEEN )) || DESIRED+=" loglevel=3"
DESIRED="${DESIRED# }"

if [[ "$DESIRED" != "$CURRENT" ]]; then
  sudo cp -a "$CMDLINE_FILE" "$CMDLINE_FILE.bak.cozy.$STAMP"
  printf '%s\n' "$DESIRED" | sudo tee "$CMDLINE_FILE" >/dev/null
  sudo chmod 644 "$CMDLINE_FILE"
  ok "Normalized loglevel=3 in $CMDLINE_FILE"
else
  ok "$CMDLINE_FILE already has loglevel=3"
fi

if command -v limine-mkinitcpio &>/dev/null; then
  msg "Rebuilding UKIs via limine-mkinitcpio..."
  sudo limine-mkinitcpio >/dev/null 2>&1 || warn "limine-mkinitcpio failed"
elif command -v mkinitcpio &>/dev/null; then
  msg "Rebuilding initramfs via mkinitcpio -P..."
  sudo mkinitcpio -P >/dev/null 2>&1 || warn "mkinitcpio -P failed"
fi

# Apply to current session only; boot-time value comes from rebuilt UKI/entries.
sudo dmesg -n 3 >/dev/null 2>&1 || true
ok "TTY loglevel normalized; messages remain in journalctl/dmesg"
