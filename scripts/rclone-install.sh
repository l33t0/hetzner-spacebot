#!/bin/bash
set -euo pipefail

if command -v rclone &>/dev/null; then
  echo "rclone already installed: $(rclone version | head -1)"
  exit 0
fi

echo "Installing rclone..."
curl -fsSL https://rclone.org/install.sh | bash
echo "rclone installed: $(rclone version | head -1)"