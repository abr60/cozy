#!/usr/bin/env bash
# =============================================================================
# install/lib/waydroid-images.sh — Resumable, hash-verified Waydroid image setup
# Shared by `cozy packages install waydroid` and install/extras/waydroid.sh.
# =============================================================================

set -euo pipefail

_WRI_LIB_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
declare -F msg >/dev/null 2>&1 || source "$_WRI_LIB_DIR/helpers.sh"

WRI_WORK=/var/lib/waydroid
WRI_CFG="$WRI_WORK/waydroid.cfg"
WRI_IMAGES="$WRI_WORK/images"
WRI_CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/cozy/waydroid"

wri_arch() {
  local arch
  arch="$(uname -m)"
  case "$arch" in
    aarch64) printf 'arm64\n' ;;
    *) printf '%s\n' "$arch" ;;
  esac
}

wri_cfg_value() {
  local key="$1"
  [[ -f "$WRI_CFG" ]] || return 1
  awk -v key="$key" '$1 == key { sub(/^[^=]*=[[:space:]]*/, ""); print; exit }' "$WRI_CFG"
}

# Emit filename, url, sha256, datetime, size as tab-separated fields.
wri_ota_entry() {
  jq -er '.response | max_by(.datetime) |
    [.filename, .url, .id, (.datetime | tostring), (.size | tostring)] | @tsv' <<<"$1"
}

# SourceForge rejects aria2's default User-Agent, so resolve the final mirror
# with curl first, then hand aria2 that direct URL.
wri_resolve_mirror() {
  local final
  final="$(curl -sIL --max-time 25 "$1" |
    awk 'tolower($1) == "location:" { print $2 }' | tail -1 | tr -d '\r')"
  [[ -n "$final" ]] || die "Could not resolve a SourceForge mirror for $1"
  printf '%s\n' "$final"
}

# Run from the cache directory: aria2 treats absolute -o paths as relative.
wri_download() {
  local url="$1" id="$2" filename="$3" direct
  direct="$(wri_resolve_mirror "$url")"
  msg "Downloading $filename (8 parallel connections)..."
  aria2c -x 8 -s 8 -k 1M -c \
    --max-tries=0 --retry-wait=5 --summary-interval=30 \
    --console-log-level=warn \
    --checksum="sha-256=$id" \
    -o "$filename" "$direct" || die "Download failed for $filename"
  printf '%s  %s\n' "$id" "$filename" | sha256sum -c - || die "Checksum mismatch for $filename"
}

# Waydroid's own single-stream downloader sometimes keeps running after an
# interrupted init. Refuse to race it for /var/lib/waydroid/cache_http.
wri_cache_busy() {
  local file before after
  for file in "$WRI_WORK"/cache_http/*; do
    [[ -e "$file" ]] || continue
    before="$(stat -c %s "$file" 2>/dev/null || printf '0')"
    sleep 1
    after="$(stat -c %s "$file" 2>/dev/null || printf '0')"
    [[ "$before" == "$after" ]] || return 0
  done
  return 1
}

# Upsert keys into waydroid.cfg, keeping a backup. Uses python3 because
# configparser preserves unrelated sections and missing keys on fresh installs.
wri_write_cfg() {
  local system_channel="$1" vendor_channel="$2" rom_type="$3"
  local arch="$4" vendor_type="$5" system_type="$6"
  local sys_ota="$7" ven_ota="$8" sys_dt="$9" ven_dt="${10}"
  sudo python3 - "$WRI_CFG" "$arch" "$vendor_type" \
    "$system_channel" "$vendor_channel" "$rom_type" "$system_type" \
    "$sys_ota" "$ven_ota" "$sys_dt" "$ven_dt" <<'PY'
import configparser
import os
import shutil
import sys

(path, arch, vendor_type, system_channel, vendor_channel,
 rom_type, system_type, sys_ota, ven_ota, sys_dt, ven_dt) = sys.argv[1:12]

cfg = configparser.ConfigParser()
if os.path.isfile(path):
    shutil.copy2(path, path + ".bak")
    cfg.read(path)
for section in ("waydroid", "properties"):
    if not cfg.has_section(section):
        cfg.add_section(section)

values = {
    "arch": arch,
    "vendor_type": vendor_type,
    "images_path": "/var/lib/waydroid/images",
    "system_ota": sys_ota,
    "vendor_ota": ven_ota,
    "system_datetime": sys_dt,
    "vendor_datetime": ven_dt,
}
for key, value in values.items():
    cfg.set("waydroid", key, value)

os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path, "w") as handle:
    cfg.write(handle)
PY
}

waydroid_images_setup() {
  local system_type="GAPPS" force=false dry_run=false clean=false
  while (( $# )); do
    case "$1" in
      --system-type)    system_type="${2:-}"; shift 2 ;;
      --system-type=*)  system_type="${1#*=}"; shift ;;
      --force)          force=true; shift ;;
      --dry-run)        dry_run=true; shift ;;
      --clean)          clean=true; shift ;;
      -h|--help)
        cat <<'EOF'
Usage: waydroid-images-setup [--system-type TYPE] [--force] [--dry-run] [--clean]

  --system-type TYPE  GAPPS, VANILLA or FOSS (default: GAPPS)
  --force             download and initialize even when already current
  --dry-run           show the selected builds without downloading
  --clean             delete cached zips after a successful setup
EOF
        return 0
        ;;
      *) die "Unknown option: $1" ;;
    esac
  done

  system_type="${system_type^^}"
  case "$system_type" in
    GAPPS|VANILLA|FOSS) ;;
    *) die "Invalid system type '$system_type' (expected GAPPS, VANILLA or FOSS)" ;;
  esac

  command -v waydroid >/dev/null 2>&1 || die "Waydroid is not installed"
  ensure_installed aria2
  ensure_installed jq

  local arch vendor_type system_channel vendor_channel rom_type
  arch="$(wri_arch)"
  vendor_type="$(wri_cfg_value vendor_type || printf 'MAINLINE')"
  system_channel="${WAYDROID_SYSTEM_CHANNEL:-https://ota.waydro.id/system}"
  vendor_channel="${WAYDROID_VENDOR_CHANNEL:-https://ota.waydro.id/vendor}"
  rom_type="${WAYDROID_ROM_TYPE:-lineage}"

  local sys_ota="$system_channel/$rom_type/waydroid_$arch/$system_type.json"
  local ven_ota="$vendor_channel/waydroid_$arch/$vendor_type.json"

  local sys_json ven_json sys_entry ven_entry
  sys_json="$(curl -fsSL --max-time 30 "$sys_ota")" || die "Could not read $sys_ota"
  ven_json="$(curl -fsSL --max-time 30 "$ven_ota")" || die "Could not read $ven_ota"
  sys_entry="$(wri_ota_entry "$sys_json")" || die "No system image in $sys_ota"
  ven_entry="$(wri_ota_entry "$ven_json")" || die "No vendor image in $ven_ota"

  local sys_file sys_url sys_id sys_dt sys_size
  local ven_file ven_url ven_id ven_dt ven_size
  IFS=$'\t' read -r sys_file sys_url sys_id sys_dt sys_size <<<"$sys_entry"
  IFS=$'\t' read -r ven_file ven_url ven_id ven_dt ven_size <<<"$ven_entry"

  if [[ "$dry_run" == true ]]; then
    msg "System: $sys_file ($((sys_size / 1000000)) MB, sha256 $sys_id)"
    msg "Vendor: $ven_file ($((ven_size / 1000000)) MB, sha256 $ven_id)"
    msg "Dry run only — nothing downloaded or changed"
    return 0
  fi

  local cur_sys cur_ven
  cur_sys="$(wri_cfg_value system_datetime || printf '0')"
  cur_ven="$(wri_cfg_value vendor_datetime || printf '0')"
  if [[ "$force" == false && -f "$WRI_IMAGES/system.img" && -f "$WRI_IMAGES/vendor.img" &&
        "$cur_sys" == "$sys_dt" && "$cur_ven" == "$ven_dt" ]]; then
    ok "Waydroid images already current (system $sys_dt, vendor $ven_dt)"
    return 0
  fi

  if wri_cache_busy; then
    die "A Waydroid download is still writing to $WRI_WORK/cache_http — stop it and retry"
  fi

  local cache_dir="$WRI_CACHE/$arch/$system_type"
  mkdir -p "$cache_dir"
  (
    cd "$cache_dir" || exit 1
    wri_download "$sys_url" "$sys_id" "$sys_file"
    wri_download "$ven_url" "$ven_id" "$ven_file"
  )

  sudo mkdir -p "$WRI_IMAGES"
  sudo unzip -o "$cache_dir/$sys_file" -d "$WRI_IMAGES"
  sudo unzip -o "$cache_dir/$ven_file" -d "$WRI_IMAGES"

  wri_write_cfg "$system_channel" "$vendor_channel" "$rom_type" \
    "$arch" "$vendor_type" "$system_type" "$sys_ota" "$ven_ota" "$sys_dt" "$ven_dt"

  local init_args=(-f -s "$system_type")
  [[ -n "${WAYDROID_SYSTEM_CHANNEL:-}" ]] && init_args+=(-c "$system_channel")
  [[ -n "${WAYDROID_VENDOR_CHANNEL:-}" ]] && init_args+=(-v "$vendor_channel")
  if [[ "$rom_type" != lineage ]]; then
    init_args+=(-r "$rom_type")
  fi

  msg "Initializing Waydroid ($system_type)..."
  sudo waydroid init "${init_args[@]}" || die "waydroid init failed"
  sudo waydroid status || true

  if [[ "$clean" == true ]]; then
    rm -f "$cache_dir/$sys_file" "$cache_dir/$ven_file"
  fi
  ok "Waydroid images ready (system $sys_file, vendor $ven_file)"
}
