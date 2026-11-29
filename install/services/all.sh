#!/usr/bin/env bash
# install/services/all.sh — Run the service installers in order

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Run each installer in its own shell: an `exit` or changed shell option in a
# sub-script must not terminate or mutate this aggregator.
bash "$DIR/system-services.sh"
bash "$DIR/user-services.sh"
bash "$DIR/reload.sh"
bash "$DIR/animation-refresh.sh"
bash "$DIR/iwd-config.sh"
