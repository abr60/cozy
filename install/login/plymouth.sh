#!/usr/bin/env bash
# =============================================================================
# install/login/plymouth.sh — Install Cozy Plymouth theme + mkinitcpio hooks
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Plymouth Boot Splash"

COZY_DIR="${COZY_DIR:-$HOME/.local/share/Cozy}"
THEME_SRC="$COZY_DIR/default/plymouth/cozy"
THEME_DEST="/usr/share/plymouth/themes/cozy"

ensure_installed plymouth
ensure_installed ttf-liberation

# The theme is required: critical callers must see this failure.
[[ -d "$THEME_SRC" ]] || die "Plymouth theme source not found at $THEME_SRC"

BACKUP_SUFFIX="$(date +%Y%m%d-%H%M%S)"

sudo mkdir -p "$THEME_DEST"
sudo cp -a "$THEME_SRC"/. "$THEME_DEST/"
if [[ -f "$COZY_DIR/default/plymouth/plymouth.png" ]]; then
  sudo cp "$COZY_DIR/default/plymouth/plymouth.png" "$THEME_DEST/plymouth.png"
fi
ok "Theme files installed to $THEME_DEST"

sudo mkdir -p /etc/plymouth
printf '[Daemon]\nTheme=cozy\n' | sudo tee /etc/plymouth/plymouthd.conf >/dev/null
ok "Wrote /etc/plymouth/plymouthd.conf (Theme=cozy)"

# mkinitcpio drop-ins: add only the hooks Cozy needs, preserving any hooks the
# user already configured in /etc/mkinitcpio.conf or other drop-ins.
sudo mkdir -p /etc/mkinitcpio.conf.d
HOOKS_CONF=/etc/mkinitcpio.conf.d/cozy_hooks.conf
if [[ -f "$HOOKS_CONF" ]]; then
  sudo cp -a "$HOOKS_CONF" "$HOOKS_CONF.bak.cozy.$BACKUP_SUFFIX"
fi
sudo tee "$HOOKS_CONF" >/dev/null <<'HOOKS_EOF'
# Cozy boot hooks — additive; unrelated user hooks are left untouched.
_cozy_has_hook() {
  local wanted="$1" hook
  for hook in "${HOOKS[@]}"; do
    [[ "$hook" == "$wanted" ]] && return 0
  done
  return 1
}

if ! _cozy_has_hook plymouth; then
  _cozy_hooks=()
  for _cozy_hook in "${HOOKS[@]}"; do
    _cozy_hooks+=("$_cozy_hook")
    # Plymouth must run after udev so it owns the LUKS password prompt.
    [[ $_cozy_hook == udev ]] && _cozy_hooks+=(plymouth)
  done
  if [[ " ${_cozy_hooks[*]} " != *" plymouth "* ]]; then
    # No udev hook to anchor to: place plymouth after base, or first.
    _cozy_anchored=()
    for _cozy_hook in "${_cozy_hooks[@]}"; do
      _cozy_anchored+=("$_cozy_hook")
      [[ $_cozy_hook == base ]] && _cozy_anchored+=(plymouth)
    done
    if [[ " ${_cozy_anchored[*]} " != *" plymouth "* ]]; then
      _cozy_anchored=(plymouth "${_cozy_anchored[@]}")
    fi
    _cozy_hooks=("${_cozy_anchored[@]}")
    unset _cozy_anchored
  fi
  HOOKS=("${_cozy_hooks[@]}")
  unset _cozy_hooks _cozy_hook
fi

# Cozy snapshot boot needs btrfs-overlayfs; add it only when absent.
_cozy_has_hook btrfs-overlayfs || HOOKS+=(btrfs-overlayfs)

# Drop kms when NVIDIA owns every GPU (avoids pulling nouveau + 100MB GSP fw).
# Hybrid systems keep kms for iGPU early KMS at the LUKS prompt.
if _cozy_has_hook kms && [[ " ${MODULES[*]:-} " == *" nvidia_drm "* ]]; then
  _cozy_nvidia_gpu=0
  _cozy_other_gpu=0
  for _cozy_pci in "${COZY_PCI_DEVICES_PATH:-/sys/bus/pci/devices}"/*; do
    if [[ ! -r $_cozy_pci/class || ! -r $_cozy_pci/vendor ]]; then
      _cozy_other_gpu=1
      continue
    fi
    [[ $(<"$_cozy_pci/class") == "0x03"* ]] || continue
    if [[ $(<"$_cozy_pci/vendor") == "0x10de" ]]; then
      _cozy_nvidia_gpu=1
    else
      _cozy_other_gpu=1
    fi
  done
  if ((_cozy_nvidia_gpu && !_cozy_other_gpu)); then
    _cozy_without_kms=()
    for _cozy_hook in "${HOOKS[@]}"; do
      [[ $_cozy_hook == "kms" ]] || _cozy_without_kms+=("$_cozy_hook")
    done
    HOOKS=("${_cozy_without_kms[@]}")
  fi
  unset _cozy_nvidia_gpu _cozy_other_gpu _cozy_pci _cozy_without_kms _cozy_hook
fi

# Bundle vconsole.conf so Plymouth uses the configured layout at LUKS prompt,
# but only for Latin layouts — bundling Hebrew/Cyrillic/Arabic would make the
# Latin passphrase untypeable and lock the user out.
if [[ -f /etc/vconsole.conf ]]; then
  case $(. /etc/vconsole.conf && echo "${XKBLAYOUT%%,*}") in
    af | am | ara | bd | bg | by | et | ge | gr | il | in | iq | ir | kg | kh | kz | la | lk | mk | mm | mn | mv | np | rs | ru | sy | th | tj | ua) ;;
    *) FILES+=(/etc/vconsole.conf) ;;
  esac
fi

unset -f _cozy_has_hook
HOOKS_EOF
sudo grep -q 'plymouth' "$HOOKS_CONF" || die "Failed to write $HOOKS_CONF"
ok "Wrote $HOOKS_CONF (additive hooks)"

RESUME_CONF=/etc/mkinitcpio.conf.d/cozy_resume.conf
if [[ ! -f "$RESUME_CONF" ]]; then
  sudo tee "$RESUME_CONF" >/dev/null <<'RESUME_EOF'
# Resume is optional; skip it when another config already provides the hook.
[[ " ${HOOKS[*]:-} " == *" resume "* ]] || HOOKS+=(resume)
RESUME_EOF
  ok "Wrote $RESUME_CONF"
fi

msg "Rebuilding initramfs / UKIs..."
if command -v limine-mkinitcpio &>/dev/null; then
  sudo limine-mkinitcpio
  ok "UKIs rebuilt via limine-mkinitcpio"
elif command -v mkinitcpio &>/dev/null; then
  sudo mkinitcpio -P
  ok "initramfs rebuilt via mkinitcpio -P"
else
  die "No initramfs rebuild tool found — Cozy Plymouth hooks were not applied"
fi

if command -v limine-snapper-sync &>/dev/null; then
  sudo limine-snapper-sync || warn "limine-snapper-sync failed"
fi

ok "Plymouth setup complete"
