#!/usr/bin/env bash
# =============================================================================
# extras/gpu-driver.sh — Detect GPU and install appropriate drivers
# Handles Intel (with generation detection), AMD, and NVIDIA
# Adapted from cozy's vulkan.sh, video-acceleration.sh, and nvidia.sh
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "GPU Driver Detection"

# ─── Helper ───────────────────────────────────────────────────────────────────
pkg_add() {
    local pkgs=("$@")
    sudo pacman -S --needed --noconfirm "${pkgs[@]}"
}

# ─── Detect GPUs ──────────────────────────────────────────────────────────────
HAS_INTEL=false
HAS_AMD=false
HAS_NVIDIA=false
SETUP_FAILED=false

if ! command -v lspci &>/dev/null; then
    warn "lspci not found (install pciutils) — skipping GPU detection"
    exit 0
fi

GPU_INFO=$(lspci 2>/dev/null) || GPU_INFO=""
if [[ -z "$GPU_INFO" ]]; then
    warn "Could not read PCI device list — skipping GPU detection"
    exit 0
fi

GPU_CARDS=$(grep -iE '(VGA|Display|3D)' <<< "$GPU_INFO" || true)
if [[ -n "$GPU_CARDS" ]]; then
    while IFS= read -r line; do
        [[ -n "$line" ]] && echo "  Detected: $line"
    done <<< "$GPU_CARDS"
fi

grep -iqE '(VGA|Display|3D).*Intel'  <<< "$GPU_CARDS" && HAS_INTEL=true
grep -iqE '(VGA|Display|3D).*AMD'    <<< "$GPU_CARDS" && HAS_AMD=true
grep -iqE '(VGA|Display|3D).*NVIDIA' <<< "$GPU_CARDS" && HAS_NVIDIA=true

# ─── Vulkan ───────────────────────────────────────────────────────────────────
section "Vulkan Drivers"

VULKAN_PKGS=()
$HAS_INTEL  && VULKAN_PKGS+=(vulkan-intel)
$HAS_AMD    && VULKAN_PKGS+=(vulkan-radeon)

if [[ ${#VULKAN_PKGS[@]} -gt 0 ]]; then
    pkg_add "${VULKAN_PKGS[@]}"
    ok "Vulkan drivers installed: ${VULKAN_PKGS[*]}"
else
    warn "No Intel/AMD GPU detected for Vulkan — skipping"
fi

# ─── Intel Video Acceleration ─────────────────────────────────────────────────
section "Intel Video Acceleration"

if $HAS_INTEL; then
    INTEL_GPU=$(lspci | grep -iE '(VGA|Display|3D)' | grep -i intel || true)
    INTEL_LOWER="${INTEL_GPU,,}"

    if [[ "$INTEL_LOWER" =~ (hd\ graphics|uhd\ graphics|xe|iris|arc) ]]; then
        pkg_add intel-media-driver libvpl vpl-gpu-rt
        ok "Intel media driver installed (HD/UHD/Xe/Iris/Arc)"
    elif [[ "$INTEL_LOWER" =~ gma ]]; then
        pkg_add libva-intel-driver
        ok "Legacy Intel VA driver installed (GMA)"
    else
        # Default — T14 Gen 2 has Intel Xe integrated
        pkg_add intel-media-driver
        ok "Intel media driver installed (default)"
    fi
else
    warn "No Intel GPU detected — skipping video acceleration"
fi

# ─── AMD ──────────────────────────────────────────────────────────────────────
section "AMD Drivers"

if $HAS_AMD; then
    pkg_add mesa libva-mesa-driver mesa-vdpau
    ok "AMD Mesa drivers installed"
else
    warn "No AMD GPU detected — skipping"
fi

# ─── NVIDIA ───────────────────────────────────────────────────────────────────
section "NVIDIA Drivers"

if $HAS_NVIDIA; then
    # Resolve and validate headers before deriving any NVIDIA package names.
    # A missing/renamed headers package would otherwise produce "-headers"
    # and break the DKMS install with a confusing pacman error.
    KERNEL_PKG=$(pacman -Qqs '^linux(-zen|-lts|-hardened)?$' 2>/dev/null | head -1 || true)
    [[ -n "$KERNEL_PKG" ]] || KERNEL_PKG="linux"
    KERNEL_HEADERS="${KERNEL_PKG}-headers"

    if ! pacman -Si "$KERNEL_HEADERS" &>/dev/null && ! is_installed "$KERNEL_HEADERS"; then
        warn "Kernel headers package '$KERNEL_HEADERS' is unavailable — skipping NVIDIA DKMS setup"
        SETUP_FAILED=true
    else
        ok "Using kernel headers package: $KERNEL_HEADERS"

        # Detect GSP firmware support (Turing+ = RTX 20xx and newer)
        # GSP-capable cards have device IDs >= 0x1e00
        NVIDIA_ID=$(grep -i nvidia <<< "$GPU_INFO" | grep -oP '10de:\K[0-9a-f]+' | head -1 || true)
        GSP_SUPPORTED=false

        if [[ -n "$NVIDIA_ID" ]]; then
            # Turing (1e00+), Ampere (2200+), Ada (2600+), Hopper (2300+)
            if (( 16#$NVIDIA_ID >= 16#1e00 )); then
                GSP_SUPPORTED=true
            fi
        fi

        if $GSP_SUPPORTED; then
            msg "NVIDIA Turing+ detected — installing open kernel modules"
            NVIDIA_PKGS=(
                "$KERNEL_HEADERS"
                nvidia-open-dkms
                nvidia-utils
                lib32-nvidia-utils
                libva-nvidia-driver
            )
            GPU_ARCH="turing_plus"
        else
            msg "NVIDIA Maxwell/Pascal/Volta detected — installing proprietary modules"
            NVIDIA_PKGS=(
                "$KERNEL_HEADERS"
                nvidia-dkms
                nvidia-utils
                lib32-nvidia-utils
            )
            GPU_ARCH="legacy"
        fi

        if pkg_add "${NVIDIA_PKGS[@]}"; then
            ok "NVIDIA packages installed"
        else
            err "NVIDIA package installation failed"
            SETUP_FAILED=true
        fi

        # Early KMS modprobe config
        sudo tee /etc/modprobe.d/nvidia.conf > /dev/null << 'MODPROBE'
options nvidia_drm modeset=1
MODPROBE
        ok "NVIDIA modprobe config written"

        # mkinitcpio early loading
        sudo mkdir -p /etc/mkinitcpio.conf.d
        sudo tee /etc/mkinitcpio.conf.d/nvidia.conf > /dev/null << 'MKINIT'
MODULES+=(nvidia nvidia_modeset nvidia_uvm nvidia_drm)
MKINIT
        ok "NVIDIA mkinitcpio config written"

        # Rebuild initramfs
        msg "Rebuilding initramfs..."
        if sudo mkinitcpio -P; then
            ok "Initramfs rebuilt"
        else
            warn "mkinitcpio failed — run manually"
            SETUP_FAILED=true
        fi

        # Hyprland env vars (machine-local overrides, loaded via pcall in hyprland.lua)
        ENVS_LOCAL="$HOME/.config/hypr/envs.local.lua"
        mkdir -p "$HOME/.config/hypr"
        if ! grep -q 'NVIDIA' "$ENVS_LOCAL" 2>/dev/null; then
            if [[ "$GPU_ARCH" == "turing_plus" ]]; then
                cat >> "$ENVS_LOCAL" << 'ENVEOF'
-- NVIDIA (Turing+ with GSP firmware)
hl.env("NVD_BACKEND", "direct")
hl.env("LIBVA_DRIVER_NAME", "nvidia")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
ENVEOF
            else
                cat >> "$ENVS_LOCAL" << 'ENVEOF'
-- NVIDIA (Maxwell/Pascal/Volta)
hl.env("NVD_BACKEND", "egl")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
ENVEOF
            fi
            ok "NVIDIA environment vars added to envs.local.lua"
        fi
    fi
else
    warn "No NVIDIA GPU detected — skipping"
fi

if $SETUP_FAILED; then
    err "GPU driver setup finished with errors — review the output above"
    exit 1
fi
ok "GPU driver setup complete"
