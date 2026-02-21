# tailscale.tf - Auth key management and device cleanup

# =============================================================================
# Auth Key (managed by provider, auto-rotates on expiry)
# =============================================================================

resource "tailscale_tailnet_key" "server" {
  reusable      = true
  ephemeral     = true
  preauthorized = true
  tags          = ["tag:spacebot"]
  description   = "spacebot-server"

  recreate_if_invalid = "always"
}

# =============================================================================
# Device Cleanup (deletes old node before new server registers)
# =============================================================================
#
# When the server is replaced, the old ephemeral node lingers for 30min-48hr.
# The new server would register as "spacebot-server-1" instead of "spacebot-server",
# breaking Tailscale serve URLs.
#
# This resource triggers replacement in lockstep with the server (same user_data hash).
# The destroy-then-create lifecycle means:
#   1. Destroy provisioner deletes old Tailscale device
#   2. Create provisioner runs as belt-and-suspenders
#   3. New server registers with the clean hostname

resource "terraform_data" "tailscale_cleanup" {
  triggers_replace = [sha256(local.user_data)]

  input = {
    oauth_client_id     = data.sops_file.secrets.data["ts_oauth_client_id"]
    oauth_client_secret = data.sops_file.secrets.data["ts_oauth_client_secret"]
    hostname            = var.hostname
  }

  # Create-time: clean up any lingering device before the new server registers
  provisioner "local-exec" {
    command     = "${path.module}/scripts/tailscale-cleanup.sh"
    interpreter = ["bash"]
    environment = {
      TS_OAUTH_CLIENT_ID     = self.input.oauth_client_id
      TS_OAUTH_CLIENT_SECRET = self.input.oauth_client_secret
      TS_HOSTNAME            = self.input.hostname
    }
  }

  # Destroy-time: clean up when tearing down the whole stack
  provisioner "local-exec" {
    when        = destroy
    command     = "${path.module}/scripts/tailscale-cleanup.sh"
    interpreter = ["bash"]
    environment = {
      TS_OAUTH_CLIENT_ID     = self.input.oauth_client_id
      TS_OAUTH_CLIENT_SECRET = self.input.oauth_client_secret
      TS_HOSTNAME            = self.input.hostname
    }
  }
}
