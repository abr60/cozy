#!/usr/bin/env bash
# =============================================================================
# install/config/docker.sh — Configure Docker logging, DNS and group access
# =============================================================================

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

section "Docker Configuration"

TARGET_USER="${SUDO_USER:-${USER:-$(whoami)}}"
BACKUP_SUFFIX="$(date +%Y%m%d-%H%M%S)"

# Configure Docker daemon: limit log size and use the host's DNS resolver.
sudo mkdir -p /etc/docker
if [[ -f /etc/docker/daemon.json ]]; then
  sudo cp -a /etc/docker/daemon.json "/etc/docker/daemon.json.bak.cozy.$BACKUP_SUFFIX"
fi
sudo tee /etc/docker/daemon.json >/dev/null <<'EOF'
{
    "log-driver": "json-file",
    "log-opts": { "max-size": "10m", "max-file": "5" },
    "dns": ["172.17.0.1"],
    "bip": "172.17.0.1/16"
}
EOF
ok "Wrote /etc/docker/daemon.json"

# Expose systemd-resolved to the Docker network.
sudo mkdir -p /etc/systemd/resolved.conf.d
RESOLVED_DROPIN=/etc/systemd/resolved.conf.d/20-docker-dns.conf
if [[ -f "$RESOLVED_DROPIN" ]]; then
  sudo cp -a "$RESOLVED_DROPIN" "$RESOLVED_DROPIN.bak.cozy.$BACKUP_SUFFIX"
fi
printf '[Resolve]\nDNSStubListenerExtra=172.17.0.1\n' | sudo tee "$RESOLVED_DROPIN" >/dev/null
if unit_exists_system systemd-resolved.service; then
  sudo systemctl restart systemd-resolved.service || warn "Could not restart systemd-resolved.service"
fi

# Prevent Docker from holding up network-online.target at boot.
sudo mkdir -p /etc/systemd/system/docker.service.d
sudo tee /etc/systemd/system/docker.service.d/no-block-boot.conf >/dev/null <<'EOF'
[Unit]
DefaultDependencies=no
EOF
sudo systemctl daemon-reload

# Apply the new daemon.json right away instead of waiting for a reboot.
if unit_exists_system docker.service; then
  sudo systemctl restart docker.service || warn "Could not restart docker.service — restart it manually"
  ok "Docker daemon restarted with the new configuration"
fi

# Start Docker on demand.
sudo systemctl enable docker.socket

# Give the invoking user privileged Docker access.
if [[ -n "$TARGET_USER" && "$TARGET_USER" != "root" ]]; then
  sudo usermod -aG docker "$TARGET_USER" && ok "Added $TARGET_USER to the docker group"
else
  warn "No non-root target user found — skipping docker group membership"
fi
