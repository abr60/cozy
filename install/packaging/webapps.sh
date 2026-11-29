#!/usr/bin/env bash
# =============================================================================
# install/packaging/webapps.sh — Register Cozy's default web applications
# =============================================================================

set -euo pipefail

if ! command -v webapp-install &>/dev/null; then
  echo "webapp-install is not in PATH — skipping web app registration" >&2
  exit 1
fi

webapp-install "HEY" https://app.hey.com HEY.png
webapp-install "Basecamp" https://launchpad.37signals.com Basecamp.png
webapp-install "WhatsApp" https://web.whatsapp.com/ WhatsApp.png
webapp-install "Google Photos" https://photos.google.com/ "Google Photos.png"
webapp-install "Google Contacts" https://contacts.google.com/ "Google Contacts.png"
webapp-install "Google Messages" https://messages.google.com/web/conversations "Google Messages.png"
webapp-install "Google Maps" https://maps.google.com "Google Maps.png"
webapp-install "ChatGPT" https://chatgpt.com/ ChatGPT.png
webapp-install "YouTube" https://youtube.com/ YouTube.png
webapp-install "GitHub" https://github.com/ GitHub.png
webapp-install "X" https://x.com/ X.png
webapp-install "Figma" https://figma.com/ Figma.png
webapp-install "Discord" https://discord.com/channels/@me Discord.png
webapp-install "Zoom" https://app.zoom.us/wc/home Zoom.png "webapp-handler-zoom %u" "x-scheme-handler/zoommtg;x-scheme-handler/zoomus;"
webapp-install "Fizzy" https://app.fizzy.do/ Fizzy.png
