#!/usr/bin/env bash
# =============================================================================
# lib/steps.sh — Shared install step definitions
# Source after helpers.sh and progress.sh.
# Fields: script|group|label|weight-seconds|stream|on-failure|args
# =============================================================================

SETUP_STEPS=(
  "packaging/packages|Packages|Installing core packages|180|yes|fail|"
  "config/zsh.sh|Shell|Setting up Zsh|3|no|warn|"
  "config/dotfiles.sh|Config|Symlinking config files|8|no|fail|"
  "extras/plugins.sh|Config|Cleaning plugin configs|3|no|warn|--clean"
  "config/applications.sh|Config|Setting up applications|10|no|warn|"
  "system/fd-limit.sh|System|File descriptor limits|2|no|warn|"
  "system/file-watchers.sh|System|File watchers|2|no|warn|"
  "system/sudo-tries.sh|System|Sudo tries|2|no|warn|"
  "system/input-group.sh|System|Input group|2|no|warn|"
  "system/ssh-flakiness.sh|System|SSH flakiness fix|2|no|warn|"
  "system/network.sh|System|Network config|2|no|warn|"
  "system/user-dirs.sh|System|User directories|2|no|warn|"
  "system/firewall.sh|System|Firewall|3|no|warn|"
  "system/mimetypes.sh|System|Default apps|2|no|warn|"
  "hardware/bluetooth.sh|Hardware|Bluetooth|3|no|warn|"
  "hardware/wifi-powersave.sh|Hardware|WiFi powersave|2|no|warn|"
  "system/battery-timer.sh|Hardware|Battery / screen-time timer|2|no|warn|"
  "hardware/fast-shutdown.sh|Hardware|Fast shutdown|2|no|warn|"
  "hardware/unmount-fuse.sh|Hardware|FUSE unmount hook|2|no|warn|"
  "hardware/swayosd.sh|Hardware|SwayOSD|3|no|warn|"
  "hardware/recover-monitor.sh|Hardware|Monitor recovery|2|no|warn|"
  "services/all.sh|Services|Syncing services|15|no|warn|"
  "extras/vpn.sh|Services|WireGuard VPN setup|10|yes|warn|"
  "hardware/battery-low-hook.sh|Services|Low-battery hook|2|no|warn|"
  "hardware/battery-saver.sh|Services|Battery saver|2|no|warn|"
  "hardware/battery-charge-threshold.sh|Services|Battery charge threshold|2|no|warn|"
  "hardware/keyboard-idle.sh|Services|Keyboard idle|2|no|warn|"
  "login/ly.sh|Login|Ly display manager|20|yes|warn|"
  "login/limine.sh|Login|Limine bootloader|45|yes|fail|"
  "login/plymouth.sh|Login|Plymouth boot splash|20|yes|fail|"
  "system/acpi-loglevel.sh|Login|ACPI console log level|2|no|warn|"
  "login/agents.sh|Login|Agent skills and instructions|5|no|warn|"
)

UPDATE_TAIL_STEPS=(
  "extras/waydroid.sh|Extras|Syncing Waydroid integration|20|no|warn|"
  "extras/wallpapers.sh|Wallpapers|Linking wallpapers|10|yes|warn|"
  "services/reload.sh|UI|Reloading UI|5|no|warn|"
)

UPDATE_PLUGIN_STEP="extras/plugins.sh|Plugins|Syncing Hyprland plugins|15|no|warn|"
