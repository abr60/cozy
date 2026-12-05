#!/usr/bin/env bash
# =============================================================================
# install/login/limine.sh — Deploy Limine + snapper (Cozy)
#
# Cozy keeps /etc/kernel/cmdline as the single source of truth for kernel
# arguments. Limine config files must never define KERNEL_CMDLINE: when they do,
# limine-entry-tool ignores /etc/kernel/cmdline and can generate a rootless
# boot entry (emergency shell).
#
# Idempotent; used by setup.sh, update.sh and `cozy refresh limine`.
# Boot changes are risky — test on a non-critical machine first.
# =============================================================================

set -euo pipefail
set -f # never glob kernel command line tokens
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Limine Bootloader Config"

# --repair-efi: explicitly delete Limine NVRAM entries whose ESP no longer
# exists on this machine, then recreate the entry. Never runs by default.
REPAIR_EFI=0
for arg in "$@"; do
  case "$arg" in
    --repair-efi) REPAIR_EFI=1 ;;
    -h | --help)
      echo "Usage: $0 [--repair-efi]"
      exit 0
      ;;
    *) die "Unknown argument: $arg" ;;
  esac
done

# ─── Preflight ───────────────────────────────────────────────────────────────
[[ -r /etc/arch-release ]] && command -v pacman &>/dev/null ||
  die "Limine setup requires Arch Linux with pacman"
[[ -d /sys/firmware/efi ]] ||
  die "Limine setup requires a UEFI boot (no /sys/firmware/efi)"

ESP_FOUND=""
for esp in /boot /boot/efi /efi; do
  [[ -d "$esp" ]] || continue
  if findmnt -n "$esp" &>/dev/null; then
    ESP_FOUND="$esp"
    break
  fi
done
[[ -n "$ESP_FOUND" ]] || die "No mounted EFI System Partition found in /boot, /boot/efi or /efi"
if [[ "$ESP_FOUND" != "/boot" ]]; then
  die "Cozy expects the EFI System Partition mounted at /boot (found $ESP_FOUND)"
fi

COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"
DEFAULT_CONF="$COZY_DIR/default/limine/default.conf"
LIMINE_HEADER="$COZY_DIR/default/limine/limine.conf"
SNAPPER_ROOT="$COZY_DIR/default/snapper/root"
LIMINE_CONF="/boot/limine.conf"
DEFAULT_LIMINE="/etc/default/limine"
CMDLINE_FILE="/etc/kernel/cmdline"
DROPIN_DIR="/etc/limine-entry-tool.d"
STAMP="$(date +%Y%m%d-%H%M%S)"
TMP_DIR="$(mktemp -d)"

ROLLBACK_NEEDED=1
HAD_DEFAULT=0
HAD_CMDLINE=0
HAD_LIMINE=0
TOUCHED_DEFAULT=0
TOUCHED_CMDLINE=0
TOUCHED_LIMINE=0
HOOK_INSTALLED_NOW=0
RETIRED_DROPINS=()
STRIPPED_DROPINS=()
REMOVED_LIMINE_CONFIGS=()

is_btrfs_root() {
  [[ "$(findmnt -n -o FSTYPE / 2>/dev/null)" == btrfs ]]
}

normalize_cmdline() {
  tr '\n' ' ' | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'
}

# Keep the first occurrence of single-valued keys so a stale legacy drop-in can
# never override (or duplicate alongside) the authoritative /etc/kernel/cmdline.
dedupe_cmdline_keys() {
  local keys="root rootflags rootfstype resume resume_offset" \
    token key out=() seen="" is_key
  for token in $CMDLINE; do
    is_key=0
    for key in $keys; do
      if [[ "$token" == "$key="* || "$token" == "$key" ]]; then
        is_key=1
        break
      fi
    done
    if ((is_key)); then
      case " $seen " in
        *" $key "*) continue ;;
      esac
      seen+=" $key"
    fi
    out+=("$token")
  done
  CMDLINE="${out[*]}"
}

# Read the current /etc/kernel/cmdline (or derive it from /proc/cmdline).
read_cmdline() {
  if sudo test -s "$CMDLINE_FILE"; then
    sudo cat "$CMDLINE_FILE" | normalize_cmdline
  else
    sed -E 's/(^|[[:space:]])(BOOT_IMAGE|initrd|BOOT_IF)=[^[:space:]]*//g' /proc/cmdline | normalize_cmdline
  fi
}

add_cmdline_flag() {
  local flag="$1"
  [[ " $CMDLINE " == *" $flag "* ]] || CMDLINE+=" $flag"
}

set_cmdline_key() {
  local key="$1" value="$2" token out=()
  for token in $CMDLINE; do
    [[ "$token" == "$key="* ]] && continue
    out+=("$token")
  done
  out+=("$key=$value")
  CMDLINE="${out[*]}"
}

# Append KERNEL_CMDLINE values from a legacy drop-in to the live cmdline.
extract_dropin_cmdline() {
  local file="$1"
  sudo sed -nE 's/^[[:space:]]*KERNEL_CMDLINE\[[^]]+\][[:space:]]*\+?=[[:space:]]*"(.*)"[[:space:]]*$/\1/p' "$file" 2>/dev/null || true
}

write_cmdline() {
  if [[ "$CMDLINE" == "$CURRENT_CMDLINE" ]]; then
    ok "$CMDLINE_FILE already correct"
    return
  fi
  if sudo test -f "$CMDLINE_FILE"; then
    sudo cp -a "$CMDLINE_FILE" "$CMDLINE_FILE.bak.cozy.$STAMP"
    HAD_CMDLINE=1
  fi
  printf '%s\n' "$CMDLINE" | sudo tee "$CMDLINE_FILE" >/dev/null
  sudo chmod 644 "$CMDLINE_FILE"
  ok "Updated $CMDLINE_FILE"
  TOUCHED_CMDLINE=1
}

cleanup() {
  local rc=$?
  trap - EXIT
  if [[ "$ROLLBACK_NEEDED" == "1" ]]; then
    if [[ "$TOUCHED_LIMINE" == "1" ]]; then
      if [[ "$HAD_LIMINE" == "1" ]]; then
        sudo cp -a "$LIMINE_CONF.bak.cozy.$STAMP" "$LIMINE_CONF" 2>/dev/null || true
      else
        sudo rm -f "$LIMINE_CONF" 2>/dev/null || true
      fi
    fi
    if [[ "$TOUCHED_DEFAULT" == "1" ]]; then
      if [[ "$HAD_DEFAULT" == "1" ]]; then
        sudo cp -a "$DEFAULT_LIMINE.bak.cozy.$STAMP" "$DEFAULT_LIMINE" 2>/dev/null || true
      else
        sudo rm -f "$DEFAULT_LIMINE" 2>/dev/null || true
      fi
    fi
    if [[ "$TOUCHED_CMDLINE" == "1" ]]; then
      if [[ "$HAD_CMDLINE" == "1" ]]; then
        sudo cp -a "$CMDLINE_FILE.bak.cozy.$STAMP" "$CMDLINE_FILE" 2>/dev/null || true
      fi
    fi
    local dropin
    for dropin in "${RETIRED_DROPINS[@]:-}"; do
      [[ -n "$dropin" ]] || continue
      sudo cp -a "$dropin.bak.cozy.$STAMP" "$dropin" 2>/dev/null || true
    done
    for dropin in "${STRIPPED_DROPINS[@]:-}"; do
      [[ -n "$dropin" ]] || continue
      sudo cp -a "$dropin.bak.cozy.$STAMP" "$dropin" 2>/dev/null || true
    done
    for dropin in "${REMOVED_LIMINE_CONFIGS[@]:-}"; do
      [[ -n "$dropin" ]] || continue
      sudo cp -a "$dropin.bak.cozy.$STAMP" "$dropin" 2>/dev/null || true
    done
    if [[ "$TOUCHED_LIMINE$TOUCHED_DEFAULT$TOUCHED_CMDLINE" == *1* ]] ||
      ((${#RETIRED_DROPINS[@]} + ${#STRIPPED_DROPINS[@]} + ${#REMOVED_LIMINE_CONFIGS[@]})); then
      warn "Rolled back Limine configs after failure"
    fi
  fi
  rm -rf "$TMP_DIR" 2>/dev/null || sudo rm -rf "$TMP_DIR" 2>/dev/null || true
  exit "$rc"
}
trap cleanup EXIT

# ─── Validate templates ──────────────────────────────────────────────────────
[[ -f "$DEFAULT_CONF" ]] || die "Missing $DEFAULT_CONF"
[[ -f "$LIMINE_HEADER" ]] || die "Missing $LIMINE_HEADER"
if grep -q '^[[:space:]]*KERNEL_CMDLINE\[' "$DEFAULT_CONF"; then
  die "$DEFAULT_CONF must not define KERNEL_CMDLINE (it would hide /etc/kernel/cmdline)"
fi

# ─── Read the kernel cmdline and refuse to run from a snapshot ───────────────
ROOT_FSROOT="$(findmnt -n -o FSROOT / | head -n1)"
ROOT_UUID="$(findmnt -n -o UUID / | head -n1)"
ROOT_PARTUUID="$(findmnt -n -o PARTUUID / | head -n1)"
ROOT_SOURCE="$(findmnt -n -o SOURCE / | head -n1)"
ROOT_FSTYPE="$(findmnt -n -o FSTYPE / | head -n1)"

if [[ "$ROOT_FSROOT" == *".snapshots"* ]]; then
  die "Refusing to rewrite the boot config while running from a snapshot. Boot the normal system first."
fi

CMDLINE="$(read_cmdline)"
CURRENT_CMDLINE="$CMDLINE"

# ─── Migrate legacy KERNEL_CMDLINE drop-ins into /etc/kernel/cmdline ─────────
MIGRATED_PARAMS=""
if [[ -d "$DROPIN_DIR" ]]; then
  for dropin in "$DROPIN_DIR"/*.conf; do
    [[ -e "$dropin" ]] || continue
    case "$(basename "$dropin")" in
      cozy-defaults.conf | cozy-uki.conf) continue ;;
    esac
    values="$(extract_dropin_cmdline "$dropin")"
    [[ -n "$values" ]] && MIGRATED_PARAMS+=" $values"
  done
fi
[[ -n "$MIGRATED_PARAMS" ]] && CMDLINE+=" $MIGRATED_PARAMS"
dedupe_cmdline_keys

# ─── Complete and validate the cmdline ───────────────────────────────────────
if [[ ! "$CMDLINE" =~ (^|[[:space:]])root=([^[:space:]]+) ]] &&
  [[ ! "$CMDLINE" =~ (^|[[:space:]])cryptdevice=([^[:space:]]+) ]]; then
  if [[ -n "$ROOT_UUID" && "$ROOT_SOURCE" != /dev/mapper/* ]]; then
    warn "No root= parameter found; deriving it from the mounted root"
    CMDLINE+=" root=UUID=$ROOT_UUID"
    if [[ "$ROOT_FSTYPE" == btrfs && "$ROOT_FSROOT" != "/" ]]; then
      CMDLINE+=" rootflags=subvol=${ROOT_FSROOT#/}"
    fi
    CMDLINE+=" rw rootfstype=$ROOT_FSTYPE"
  else
    die "Could not determine root= for this system; refusing to write a rootless boot config"
  fi
fi

if [[ "$CMDLINE" =~ (^|[[:space:]])root=UUID=([^[:space:]]+) ]]; then
  [[ "${BASH_REMATCH[2]}" == "$ROOT_UUID" ]] ||
    die "root=UUID=${BASH_REMATCH[2]} does not match the mounted root (UUID=$ROOT_UUID)"
elif [[ "$CMDLINE" =~ (^|[[:space:]])root=PARTUUID=([^[:space:]]+) ]]; then
  [[ "${BASH_REMATCH[2]}" == "$ROOT_PARTUUID" ]] ||
    die "root=PARTUUID=${BASH_REMATCH[2]} does not match the mounted root (PARTUUID=$ROOT_PARTUUID)"
elif [[ "$CMDLINE" =~ (^|[[:space:]])cryptdevice=([^[:space:]]+) ]]; then
  : # LUKS; root= is validated by the initramfs/cryptsetup
else
  die "Refusing to write a rootless boot config"
fi

if [[ "$CMDLINE" =~ (^|[[:space:]])rootflags=subvol=([^[:space:],]+) ]]; then
  cmd_subvol="${BASH_REMATCH[2]#/}"
  [[ "$cmd_subvol" == "${ROOT_FSROOT#/}" ]] ||
    die "rootflags=subvol=$cmd_subvol does not match the mounted root (${ROOT_FSROOT#/})"
elif [[ "$ROOT_FSTYPE" == btrfs && "$ROOT_FSROOT" != "/" ]]; then
  CMDLINE+=" rootflags=subvol=${ROOT_FSROOT#/}"
fi

# Cozy mounts root read-write: drop every ro token and keep exactly one rw.
CMDLINE_RW=0
CMDLINE_TOKENS=()
for token in $CMDLINE; do
  [[ "$token" == "ro" ]] && continue
  if [[ "$token" == "rw" ]]; then
    ((CMDLINE_RW)) && continue
    CMDLINE_RW=1
  fi
  CMDLINE_TOKENS+=("$token")
done
((CMDLINE_RW)) || CMDLINE_TOKENS+=("rw")
CMDLINE="${CMDLINE_TOKENS[*]}"
CMDLINE_ROOTFSTYPE=""
for token in $CMDLINE; do
  [[ "$token" == rootfstype=* ]] && CMDLINE_ROOTFSTYPE="${token#rootfstype=}"
done
if [[ -n "$CMDLINE_ROOTFSTYPE" ]]; then
  [[ "$CMDLINE_ROOTFSTYPE" == "$ROOT_FSTYPE" ]] ||
    die "rootfstype=$CMDLINE_ROOTFSTYPE does not match the mounted root ($ROOT_FSTYPE)"
else
  CMDLINE+=" rootfstype=$ROOT_FSTYPE"
fi

add_cmdline_flag quiet
add_cmdline_flag splash
set_cmdline_key loglevel 3
set_cmdline_key systemd.show_status false
set_cmdline_key rd.udev.log_level 0
set_cmdline_key vt.global_cursor_default 0
set_cmdline_key initramfs_async 0

dedupe_cmdline_keys
CMDLINE="$(printf '%s\n' "$CMDLINE" | normalize_cmdline)"
write_cmdline

# ─── Retire legacy Cozy drop-ins / strip KERNEL_CMDLINE from others ──────────
if [[ -d "$DROPIN_DIR" ]]; then
  for dropin in "$DROPIN_DIR"/*.conf; do
    [[ -e "$dropin" ]] || continue
    case "$(basename "$dropin")" in
      cozy-defaults.conf | cozy-uki.conf)
        sudo cp -a "$dropin" "$dropin.bak.cozy.$STAMP"
        sudo rm -f "$dropin"
        RETIRED_DROPINS+=("$dropin")
        ok "Retired legacy $(basename "$dropin")"
        ;;
      *)
        if sudo grep -q '^[[:space:]]*KERNEL_CMDLINE\[' "$dropin"; then
          sudo cp -a "$dropin" "$dropin.bak.cozy.$STAMP"
          sudo sed -i -E '/^[[:space:]]*KERNEL_CMDLINE\[/d' "$dropin"
          STRIPPED_DROPINS+=("$dropin")
          warn "Removed KERNEL_CMDLINE from $(basename "$dropin") (migrated to $CMDLINE_FILE)"
        fi
        ;;
    esac
  done
fi

if sudo grep -RqE '^[[:space:]]*KERNEL_CMDLINE\[' "$DEFAULT_LIMINE" "$DROPIN_DIR" 2>/dev/null; then
  die "KERNEL_CMDLINE is still defined in a Limine config; refusing to generate a rootless boot entry"
fi

# ─── Write /etc/default/limine ───────────────────────────────────────────────
sudo mkdir -p /etc/default
if sudo test -f "$DEFAULT_LIMINE"; then
  sudo cp -a "$DEFAULT_LIMINE" "$DEFAULT_LIMINE.bak.cozy.$STAMP"
  HAD_DEFAULT=1
fi
sudo cp "$DEFAULT_CONF" "$DEFAULT_LIMINE"
sudo chmod 644 "$DEFAULT_LIMINE"
TOUCHED_DEFAULT=1
ok "Wrote $DEFAULT_LIMINE"

# ─── Prepare the Limine config and remove configs that can shadow it ─────────
# Never blank the live config before the rebuild: seed it only when missing, then
# replace it atomically with header + generated entries once the rebuild passed.
if sudo test -f "$LIMINE_CONF"; then
  sudo cp -a "$LIMINE_CONF" "$LIMINE_CONF.bak.cozy.$STAMP"
  HAD_LIMINE=1
else
  sudo cp "$LIMINE_HEADER" "$LIMINE_CONF"
  sudo chmod 644 "$LIMINE_CONF"
  TOUCHED_LIMINE=1
  ok "Seeded $LIMINE_CONF with the Cozy header"
fi

for cfg in /boot/EFI/arch-limine/limine.conf /boot/EFI/BOOT/limine.conf \
  /boot/EFI/limine/limine.conf /boot/limine/limine.conf; do
  sudo test -f "$cfg" || continue
  sudo cp -a "$cfg" "$cfg.bak.cozy.$STAMP"
  sudo rm -f "$cfg"
  REMOVED_LIMINE_CONFIGS+=("$cfg")
  ok "Removed conflicting Limine config $cfg"
done

if [[ -f "$COZY_DIR/default/limine/limine.png" ]]; then
  sudo cp "$COZY_DIR/default/limine/limine.png" /boot/limine.png
  ok "Deployed /boot/limine.png"
fi

# ─── Packages ────────────────────────────────────────────────────────────────
ensure_installed limine
ensure_installed efibootmgr
# objcopy lets us verify the root= embedded in generated UKIs.
ensure_installed binutils

if ! is_installed limine-mkinitcpio-hook; then
  command -v yay &>/dev/null ||
    die "yay is required to install limine-mkinitcpio-hook"
  msg "Installing limine-mkinitcpio-hook..."
  yay -S --needed --noconfirm limine-mkinitcpio-hook ||
    die "Failed to install limine-mkinitcpio-hook"
  HOOK_INSTALLED_NOW=1
else
  ok "limine-mkinitcpio-hook already installed"
fi

if is_btrfs_root; then
  ensure_installed snapper
  if ! is_installed limine-snapper-sync; then
    command -v yay &>/dev/null ||
      die "yay is required to install limine-snapper-sync"
    msg "Installing limine-snapper-sync..."
    yay -S --needed --noconfirm limine-snapper-sync ||
      die "Failed to install limine-snapper-sync"
  else
    ok "limine-snapper-sync already installed"
  fi
fi

# ─── Snapper root config (btrfs) ─────────────────────────────────────────────
if is_btrfs_root && command -v snapper &>/dev/null; then
  if ! sudo snapper --csvout list-configs 2>/dev/null |
    awk -F, 'NR>1 {gsub(/"/, "", $1); print $1}' | grep -qx root; then
    sudo snapper -c root create-config / ||
      warn "snapper create-config failed; snapshots may need manual setup"
  fi
  if [[ -f "$SNAPPER_ROOT" && -d /etc/snapper/configs ]]; then
    sudo cp "$SNAPPER_ROOT" /etc/snapper/configs/root
    ok "Applied Cozy snapper root config"
  fi
  sudo btrfs quota disable / 2>/dev/null || true
  if command -v limine-snapper-sync &>/dev/null && command -v systemctl &>/dev/null; then
    sudo systemctl enable limine-snapper-sync.service 2>/dev/null ||
      warn "Could not enable limine-snapper-sync.service"
    ok "Enabled limine-snapper-sync.service"
  fi
fi

# ─── Rebuild UKIs and boot entries ───────────────────────────────────────────
run_limine_rebuild() {
  if command -v limine-update &>/dev/null; then
    sudo limine-update
  elif command -v limine-mkinitcpio &>/dev/null; then
    sudo limine-mkinitcpio
  else
    die "Neither limine-update nor limine-mkinitcpio is available"
  fi
}

if ((HOOK_INSTALLED_NOW)) && sudo grep -Eq '^/' "$LIMINE_CONF"; then
  ok "Boot entries generated by limine-mkinitcpio-hook install"
else
  msg "Rebuilding UKIs and boot entries..."
  run_limine_rebuild
fi

verify_uki_cmdlines() {
  local uki tmp found=0 verified=0 pattern='*.efi'
  # Prefer Cozy-generated UKIs; ignore leftover archinstall UKIs that Limine no
  # longer references.
  if sudo find /boot/EFI/Linux -maxdepth 1 -type f -name 'cozy_*.efi' 2>/dev/null | grep -q .; then
    pattern='cozy_*.efi'
  fi
  while IFS= read -r uki; do
    found=1
    tmp="$TMP_DIR/uki-cmdline"
    # The .cmdline PE section is authoritative. If objcopy cannot read it (old
    # binutils, UKI without the section), fall back to scanning the binary for
    # the plain-text kernel command line.
    if command -v objcopy &>/dev/null &&
      sudo objcopy -O binary --only-section=.cmdline "$uki" "$tmp" 2>/dev/null; then
      verified=1
      if ! grep -Eq '(^|[[:space:]])(root=|cryptdevice=)' "$tmp"; then
        warn "UKI $uki does not embed root=/cryptdevice="
        return 1
      fi
    elif sudo grep -aqE 'root=(UUID=|PARTUUID=|/dev/)|cryptdevice=' "$uki"; then
      verified=1
    else
      warn "UKI $uki does not embed root=/cryptdevice="
      return 1
    fi
  done < <(sudo find /boot/EFI/Linux -maxdepth 1 -type f -name "$pattern" 2>/dev/null | sort)
  ((found)) || return 0
  ((verified)) || return 1
  return 0
}

# limine-entry-tool omits the embedded cmdline for signed UKIs when snapper is
# used; the boot entry carries the cmdline instead.
sb_snapper_mode() {
  command -v sbctl &>/dev/null || return 1
  command -v snapper &>/dev/null || return 1
  local fstype
  fstype="$(findmnt -n -o FSTYPE / 2>/dev/null)"
  [[ "$fstype" == btrfs || "$fstype" == overlay ]] || return 1
  [[ "$(sbctl setup --print-state --json 2>/dev/null)" == *'"installed": true'* ]]
}

entry_has_root_cmdline() {
  sudo grep -Eq '^[[:space:]]*cmdline:.*(root=|cryptdevice=)' "$LIMINE_CONF"
}

if ! sudo grep -Eq '^/' "$LIMINE_CONF"; then
  die "No boot entries were generated in $LIMINE_CONF"
fi

# ─── Deploy Cozy header + generated entries atomically ───────────────────────
# The live file kept its old content through the rebuild; only now replace it,
# writing to a same-directory temp file so a crash cannot leave a header-only
# config with no boot entries.
sudo cp -a "$LIMINE_CONF" "$TMP_DIR/generated.conf"
sudo chmod 644 "$TMP_DIR/generated.conf"
awk 'seen || /^\// { seen = 1; print }' "$TMP_DIR/generated.conf" >"$TMP_DIR/entries.conf"
[[ -s "$TMP_DIR/entries.conf" ]] || die "Generated entry section is empty"
{
  cat "$LIMINE_HEADER"
  printf '\n'
  cat "$TMP_DIR/entries.conf"
} >"$TMP_DIR/final.conf"
grep -Eq '^/' "$TMP_DIR/final.conf" ||
  die "Final Limine config has no boot entries"
sudo cp "$TMP_DIR/final.conf" "$LIMINE_CONF.cozy.new"
sudo chmod 644 "$LIMINE_CONF.cozy.new"
sudo mv "$LIMINE_CONF.cozy.new" "$LIMINE_CONF"
sync
TOUCHED_LIMINE=1
ok "Deployed Cozy header with generated boot entries to $LIMINE_CONF"

if grep -q '^ENABLE_UKI=yes' "$DEFAULT_LIMINE"; then
  if verify_uki_cmdlines; then
    ok "UKIs embed a valid root command line"
  elif sb_snapper_mode && entry_has_root_cmdline; then
    ok "UKIs use the cmdline stored in $LIMINE_CONF (Secure Boot + snapper)"
  else
    warn "Rebuilding once to embed the validated /etc/kernel/cmdline"
    run_limine_rebuild
    if ! verify_uki_cmdlines; then
      if entry_has_root_cmdline; then
        ok "UKIs use the cmdline stored in $LIMINE_CONF"
      else
        die "Generated UKIs lack root=/cryptdevice= and no entry cmdline is available; refusing to declare this boot config safe"
      fi
    fi
  fi
else
  entry_has_root_cmdline ||
    die "No Limine entry contains root=/cryptdevice="
fi
ok "Boot entries contain a valid root command line"

# ─── Register / repair the UEFI entry ────────────────────────────────────────
ESP_PARTUUID="$(findmnt -n -o PARTUUID "$ESP_FOUND" | head -n1)"

limine_entries_for_current_esp() {
  efibootmgr -v 2>/dev/null |
    grep -F "GPT,${ESP_PARTUUID}" |
    grep -Fqi '\EFI\limine\'
}

# Limine entries whose referenced ESP partition no longer exists on this
# machine. Entries pointing at a different but present ESP are left alone.
limine_stale_entries() {
  local line num guid
  while IFS= read -r line; do
    [[ "$line" =~ ^Boot([0-9A-Fa-f]{4}) ]] || continue
    num="${BASH_REMATCH[1]}"
    printf '%s\n' "$line" | grep -Fqi -e '\EFI\limine\' -e '\EFI\arch-limine\' ||
      continue
    guid="$(printf '%s\n' "$line" |
      grep -oE 'GPT,[0-9A-Fa-f-]{36}' | head -n1 | cut -d, -f2)"
    [[ -n "$guid" ]] || continue
    [[ "$guid" == "$ESP_PARTUUID" ]] && continue
    [[ -e "/dev/disk/by-partuuid/$guid" ]] && continue
    printf '%s %s\n' "$num" "$guid"
  done < <(efibootmgr -v 2>/dev/null)
}

if command -v efibootmgr &>/dev/null; then
  STALE_ENTRIES="$(limine_stale_entries)"
  if [[ -n "$STALE_ENTRIES" ]]; then
    if ((REPAIR_EFI)); then
      BACKUP_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/Cozy"
      mkdir -p "$BACKUP_DIR" 2>/dev/null || BACKUP_DIR="/tmp"
      efibootmgr -v >"$BACKUP_DIR/efibootmgr-$STAMP.txt" ||
        die "Could not back up efibootmgr output; refusing to delete NVRAM entries"
      ok "Backed up NVRAM entries to $BACKUP_DIR/efibootmgr-$STAMP.txt"
      while read -r num guid; do
        [[ -n "$num" ]] || continue
        warn "Removing stale Limine entry Boot$num (missing ESP $guid)"
        sudo efibootmgr -b "$num" -B || warn "Could not remove Boot$num"
      done <<<"$STALE_ENTRIES"
    else
      warn "Stale Limine NVRAM entries reference ESPs that no longer exist:"
      while read -r num guid; do
        [[ -n "$num" ]] && warn "  Boot$num -> $guid"
      done <<<"$STALE_ENTRIES"
      warn "Run 'cozy refresh limine --repair-efi' to back up and remove them"
    fi
  fi
fi

if command -v limine-install &>/dev/null; then
  sudo limine-install || die "limine-install failed"
  if command -v efibootmgr &>/dev/null; then
    if limine_entries_for_current_esp; then
      ok "Limine NVRAM entry points at the current ESP ($ESP_PARTUUID)"
    else
      warn "No Limine NVRAM entry points at the current ESP ($ESP_PARTUUID)"
      warn "The UEFI fallback /boot/EFI/BOOT/BOOTX64.EFI is still available"
    fi
  fi
fi

if sudo test -f /boot/EFI/BOOT/BOOTX64.EFI; then
  ok "UEFI fallback /boot/EFI/BOOT/BOOTX64.EFI present"
else
  warn "UEFI fallback /boot/EFI/BOOT/BOOTX64.EFI is missing"
fi

# ─── Refresh snapshot entries ────────────────────────────────────────────────
if command -v limine-snapper-sync &>/dev/null; then
  sudo limine-snapper-sync || warn "limine-snapper-sync failed"
fi

ROLLBACK_NEEDED=0
ok "Limine setup complete — boot entries verified in $LIMINE_CONF"
