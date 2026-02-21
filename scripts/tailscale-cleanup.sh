#!/bin/bash
set -euo pipefail

# tailscale-cleanup.sh - Delete Tailscale device(s) matching a hostname
#
# Runs locally (not on the server). Called by terraform_data provisioners
# to clear old nodes before a replacement server registers.
#
# Required env vars:
#   TS_OAUTH_CLIENT_ID     - Tailscale OAuth client ID
#   TS_OAUTH_CLIENT_SECRET - Tailscale OAuth client secret
#   TS_HOSTNAME            - Hostname to match and delete

if [[ -z "${TS_OAUTH_CLIENT_ID:-}" || -z "${TS_OAUTH_CLIENT_SECRET:-}" ]]; then
  echo "No OAuth credentials provided, skipping cleanup"
  exit 0
fi

if [[ -z "${TS_HOSTNAME:-}" ]]; then
  echo "ERROR: TS_HOSTNAME is required"
  exit 1
fi

# Exchange OAuth credentials for a bearer token
TOKEN_RESPONSE=$(curl -sf -d "client_id=${TS_OAUTH_CLIENT_ID}" \
  -d "client_secret=${TS_OAUTH_CLIENT_SECRET}" \
  "https://api.tailscale.com/api/v2/oauth/token") || {
  echo "ERROR: Failed to obtain OAuth token"
  exit 1
}

ACCESS_TOKEN=$(echo "$TOKEN_RESPONSE" | jq -r '.access_token')
if [[ -z "$ACCESS_TOKEN" || "$ACCESS_TOKEN" == "null" ]]; then
  echo "ERROR: OAuth response missing access_token"
  exit 1
fi

# List all devices on the tailnet (using "-" = tailnet of the OAuth client)
DEVICES=$(curl -sf -H "Authorization: Bearer ${ACCESS_TOKEN}" \
  "https://api.tailscale.com/api/v2/tailnet/-/devices") || {
  echo "ERROR: Failed to list devices"
  exit 1
}

# Find device IDs matching the hostname
MATCHING_IDS=$(echo "$DEVICES" | jq -r --arg h "$TS_HOSTNAME" \
  '.devices[] | select(.hostname == $h) | .id')

if [[ -z "$MATCHING_IDS" ]]; then
  echo "No device found with hostname '${TS_HOSTNAME}', nothing to clean up"
  exit 0
fi

# Delete each matching device
for DEVICE_ID in $MATCHING_IDS; do
  echo "Deleting Tailscale device ${DEVICE_ID} (hostname: ${TS_HOSTNAME})..."
  curl -sf -X DELETE -H "Authorization: Bearer ${ACCESS_TOKEN}" \
    "https://api.tailscale.com/api/v2/device/${DEVICE_ID}" || {
    echo "WARNING: Failed to delete device ${DEVICE_ID}, continuing..."
  }
  echo "Deleted device ${DEVICE_ID}"
done

echo "Tailscale cleanup complete"