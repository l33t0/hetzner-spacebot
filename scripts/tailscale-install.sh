#!/bin/bash
set -euo pipefail

if command -v tailscale &>/dev/null; then
  echo "Tailscale already installed: $(tailscale version)"
  exit 0
fi

echo "Installing Tailscale..."
curl -fsSL https://tailscale.com/install.sh | sh

# Ensure systemd picks up the new tailscaled.service unit
systemctl daemon-reload
systemctl enable --now tailscaled

echo "Tailscale installed: $(tailscale version)"