output "ipv4_address" {
  value       = hcloud_server.spacebot.ipv4_address
  description = "Public IPv4 (for reference only - use Tailscale)"
}

output "ssh_private_key" {
  value       = tls_private_key.ssh.private_key_openssh
  sensitive   = true
  description = "SSH private key (save to ~/.ssh/spacebot)"
}

output "tailscale_url" {
  value       = "https://${var.hostname}.${local.secrets["tailnet_dns"]}/"
  sensitive   = true
  description = "Spacebot web UI URL via Tailscale"
}

# Debug output for inspecting generated cloud-config
output "cloud_config" {
  value       = local.user_data
  sensitive   = true
  description = "Generated cloud-config YAML (use: tofu output -raw cloud_config)"
}

output "components_enabled" {
  value       = local.ordered_component_names
  description = "Enabled components in boot order"
}

# =============================================================================
# R2 Backup (for operational scripts)
# =============================================================================

output "r2_access_key_id" {
  value       = local.r2_access_key_id
  sensitive   = true
  description = "R2 S3-compatible access key ID"
}

output "r2_secret_access_key" {
  value       = local.r2_secret_access_key
  sensitive   = true
  description = "R2 S3-compatible secret access key"
}

output "r2_bucket_name" {
  value       = local.secrets["r2_bucket"]
  sensitive   = true
  description = "R2 bucket name"
}

output "r2_endpoint" {
  value       = "https://${local.cloudflare_account_id}.r2.cloudflarestorage.com"
  sensitive   = true
  description = "R2 S3-compatible endpoint URL"
}
