#!/usr/bin/env bash
# =============================================================================
# install/login/default_keyring.sh — Initialize GNOME Keyring template files
# =============================================================================

set -euo pipefail

BACKUP_SUFFIX="$(date +%Y%m%d-%H%M%S)"

# Define target paths
KEYRING_DIR="$HOME/.local/share/keyrings"
KEYRING_FILE="$KEYRING_DIR/Default_keyring.keyring"
DEFAULT_FILE="$KEYRING_DIR/default"

echo "Initializing GNOME Keyring template structure..."

# Ensure the parent keyrings directory exists
mkdir -p "$KEYRING_DIR"

# Keep a timestamped copy of any existing keyring before replacing it.
for target in "$KEYRING_FILE" "$DEFAULT_FILE"; do
  if [[ -f "$target" ]]; then
    cp -a "$target" "$target.bak.cozy.$BACKUP_SUFFIX"
    echo "Backed up $target"
  fi
done

# Generate the Default keyring metadata template. Locking is left at the
# daemon's secure defaults unless explicitly opted out by the environment.
cat << EOF > "$KEYRING_FILE"
[keyring]
display-name=Default keyring
ctime=$(date +%s)
mtime=0
EOF

if [[ "${COZY_KEYRING_DISABLE_LOCK:-0}" == "1" ]]; then
  cat << EOF >> "$KEYRING_FILE"
lock-on-idle=false
lock-after=false
EOF
fi

# Direct the keyring manager to target the custom template by default
echo "Default_keyring" > "$DEFAULT_FILE"

# Enforce secure Linux file permissions required by the keyring daemon
chmod 700 "$KEYRING_DIR"
chmod 600 "$KEYRING_FILE"
chmod 644 "$DEFAULT_FILE"

echo "GNOME Keyring initialized successfully with correct permissions."
