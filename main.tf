# main.tf - Spacebot Hetzner Deployment

# =============================================================================
# SSH Key (for emergency access)
# =============================================================================

resource "tls_private_key" "ssh" {
  algorithm = "ED25519"
}

resource "hcloud_ssh_key" "spacebot" {
  name       = "spacebot-deploy"
  public_key = tls_private_key.ssh.public_key_openssh
}

# =============================================================================
# Firewall (outbound only - Tailscale punches through)
# =============================================================================

resource "hcloud_firewall" "spacebot" {
  name = "spacebot-firewall"

  # Allow all outbound (required for Tailscale, apt, docker, rclone)
  rule {
    direction       = "out"
    protocol        = "tcp"
    port            = "any"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }
  rule {
    direction       = "out"
    protocol        = "udp"
    port            = "any"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }
  rule {
    direction       = "out"
    protocol        = "icmp"
    destination_ips = ["0.0.0.0/0", "::/0"]
  }

  # Allow inbound ICMP for PMTUD and diagnostics
  rule {
    direction  = "in"
    protocol   = "icmp"
    source_ips = ["0.0.0.0/0", "::/0"]
  }

  # Temporary SSH access for debugging
  dynamic "rule" {
    for_each = var.enable_public_ssh ? [1] : []
    content {
      direction  = "in"
      protocol   = "tcp"
      port       = "22"
      source_ips = ["0.0.0.0/0", "::/0"]
    }
  }
}

# =============================================================================
# Cloud-init User Data (generated from components)
# =============================================================================

locals {
  user_data = templatefile("${path.module}/templates/cloud-config.yaml.tftpl", {
    # Component metadata
    component_count = length(local.enabled_components)
    component_names = local.ordered_component_names

    # Aggregated packages
    packages = local.all_packages

    # Aggregated files
    files = local.all_files

    # Aggregated groups
    groups = local.all_groups

    # Aggregated users
    admin_users    = local.admin_users
    service_users  = local.service_users
    data_group     = var.data_group
    ssh_public_key = tls_private_key.ssh.public_key_openssh

    # Rendered systemd units
    rendered_services = local.rendered_services
    rendered_oneshots = local.rendered_oneshots
    rendered_targets  = local.rendered_targets

    # Bootstrap script (rendered template)
    bootstrap_script = local.bootstrap_script
  })
}

# =============================================================================
# Server
# =============================================================================

resource "hcloud_server" "spacebot" {
  name         = var.hostname
  server_type  = var.server_type
  location     = var.location
  image        = "ubuntu-24.04"
  ssh_keys     = [hcloud_ssh_key.spacebot.id]
  firewall_ids = [hcloud_firewall.spacebot.id]
  user_data    = local.user_data

  # Ensure old Tailscale device is deleted before new server registers
  depends_on = [terraform_data.tailscale_cleanup]

  labels = {
    purpose = "spacebot"
  }

  provisioner "local-exec" {
    when    = destroy
    command = "ssh-keygen -R ${self.ipv4_address} 2>/dev/null || true; ssh-keygen -R ${self.name} 2>/dev/null || true"
  }
}
