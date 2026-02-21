# backup.tf - R2 bucket and access token for encrypted backups

resource "cloudflare_r2_bucket" "backup" {
  account_id = local.cloudflare_account_id
  name       = local.secrets["r2_bucket"]
  location   = "weur" # Western Europe (closest to nbg1)
}

# ---------------------------------------------------------------------------
# R2 API token (S3-compatible credentials for rclone)
# ---------------------------------------------------------------------------
# NOTE: The Cloudflare API token used by the provider must have the
# "User API Tokens - Edit" permission to create subordinate tokens.

data "cloudflare_account_api_token_permission_groups_list" "r2_read" {
  account_id = local.cloudflare_account_id
  name       = "Workers R2 Storage Bucket Item Read"
}

data "cloudflare_account_api_token_permission_groups_list" "r2_write" {
  account_id = local.cloudflare_account_id
  name       = "Workers R2 Storage Bucket Item Write"
}

locals {
  r2_bucket_resource = "com.cloudflare.edge.r2.bucket.${local.cloudflare_account_id}_default_${cloudflare_r2_bucket.backup.name}"
}

resource "cloudflare_account_token" "r2_rclone" {
  account_id = local.cloudflare_account_id
  name       = "spacebot-rclone-backup"

  policies = [{
    effect = "allow"
    permission_groups = [
      { id = data.cloudflare_account_api_token_permission_groups_list.r2_read.result[0].id },
      { id = data.cloudflare_account_api_token_permission_groups_list.r2_write.result[0].id },
    ]
    resources = jsonencode({
      (local.r2_bucket_resource) = "*"
    })
  }]
}

locals {
  # S3-compatible credentials derived from the account token
  r2_access_key_id     = cloudflare_account_token.r2_rclone.id
  r2_secret_access_key = sha256(cloudflare_account_token.r2_rclone.value)
}
