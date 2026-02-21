# variables.tf - Variable declarations (schema only)
#
# Default values are in terraform.auto.tfvars
# Component definitions are also in terraform.auto.tfvars

# =============================================================================
# Server Configuration
# =============================================================================

variable "server_type" {
  description = "Hetzner server type"
  type        = string
}

variable "location" {
  description = "Hetzner datacenter location"
  type        = string
}

variable "hostname" {
  description = "Server hostname (also used for Tailscale)"
  type        = string
}

# =============================================================================
# Debugging
# =============================================================================

variable "enable_public_ssh" {
  description = "Allow inbound SSH (port 22) from all IPs. For debugging only."
  type        = bool
  default     = false
}

# =============================================================================
# Encrypted Volume
# =============================================================================

variable "data_volume_size_gb" {
  description = "Size of LUKS encrypted volume in GB"
  type        = number
}

variable "data_mount_path" {
  description = "Mount path for encrypted data volume"
  type        = string
}

# =============================================================================
# Users and Groups
# =============================================================================

variable "admin_user" {
  description = "Admin user for SSH access"
  type        = string
}

variable "data_group" {
  description = "Shared group for data access"
  type        = string
}

variable "data_gid" {
  description = "GID for shared data group"
  type        = number
}

# =============================================================================
# Spacebot
# =============================================================================

variable "spacebot_image" {
  description = "Spacebot Docker image (e.g. ghcr.io/spacedriveapp/spacebot:latest)"
  type        = string
}

variable "gateway_port" {
  description = "Spacebot HTTP port (served via Tailscale HTTPS)"
  type        = number
}

# =============================================================================
# Data Sync
# =============================================================================

variable "sync_excludes" {
  description = "Patterns to exclude from rclone sync/restore (same for both)"
  type        = list(string)
}

variable "sync_batch_delay_seconds" {
  description = "Seconds to batch file changes before syncing"
  type        = number
  default     = 30
}

# =============================================================================
# Components
# =============================================================================
#
# Order convention:
#   10-19: Core system (packages, admin user)
#   20-29: Storage (LUKS, data directories)
#   30-39: Networking (Tailscale)
#   40-49: Infrastructure tools (rclone)
#   50-59: Application setup (reserved)
#   60-69: Application services
#   70-79: Maintenance (reserved)

variable "components" {
  description = "Declarative infrastructure components"
  type = map(object({
    enabled     = optional(bool, true)
    order       = optional(number, 50)
    description = optional(string)

    # Packages to install
    packages = optional(list(string), [])

    # Groups to create
    groups = optional(map(object({
      gid = number
    })), {})

    # User to create (at most one per component)
    user = optional(object({
      name     = string
      uid      = number
      shell    = optional(string, "/sbin/nologin")
      home     = optional(string)
      groups   = optional(list(string), [])
      is_admin = optional(bool, false)
    }))

    # Files to write
    files = optional(map(object({
      path        = string
      permissions = optional(string, "0644")
      owner       = optional(string, "root")
      group       = optional(string, "root")
      content     = optional(string)
      template    = optional(string)
      is_secret   = optional(bool, false)
    })), {})

    # Per-component secrets (least-privilege isolation)
    # Generates /etc/spacebot/<component>.secrets with only these keys
    secrets = optional(object({
      owner = optional(string)           # User who owns the file (defaults to the component's user)
      group = optional(string)           # Group for the file (defaults to data_group)
      keys  = optional(list(string), []) # Secret key names from SOPS file
    }), {})

    # Systemd units
    systemd = optional(object({
      services = optional(map(object({
        description          = string
        type                 = optional(string, "simple")
        user                 = optional(string)
        group                = optional(string)
        working_dir          = optional(string)
        exec_start           = string
        exec_stop            = optional(string)
        restart              = optional(string, "on-failure")
        restart_sec          = optional(number, 5)
        timeout_stop_sec     = optional(number)
        after                = optional(list(string), [])
        requires             = optional(list(string), [])
        wanted_by            = optional(string, "multi-user.target")
        environment_files    = optional(list(string), [])
        supplementary_groups = optional(list(string), [])
        runtime_directory    = optional(string)
        logs_directory       = optional(string)
        hardening = optional(object({
          # Filesystem
          protect_system   = optional(string, "strict")
          protect_home     = optional(bool, true)
          private_tmp      = optional(bool, true)
          read_write_paths = optional(list(string), [])
          read_only_paths  = optional(list(string), [])
          # Privilege
          no_new_privileges = optional(bool, true)
          # Tier 2 (configurable, safe defaults)
          memory_deny_write_execute = optional(bool, true)
          restrict_namespaces       = optional(bool, true)
          restrict_address_families = optional(list(string), ["AF_INET", "AF_INET6", "AF_UNIX"])
          system_call_filter        = optional(string, "@system-service")
          capability_bounding_set   = optional(string, "")
        }), {})
      })), {})

      oneshots = optional(map(object({
        description       = string
        user              = optional(string)
        exec_start        = string
        exec_stop         = optional(string)
        after             = optional(list(string), [])
        requires          = optional(list(string), [])
        before            = optional(list(string), [])
        wanted_by         = optional(string, "multi-user.target")
        remain_after      = optional(bool, true)
        environment_files = optional(list(string), [])
      })), {})

      targets = optional(map(object({
        description = string
        requires    = optional(list(string), [])
        after       = optional(list(string), [])
        wanted_by   = optional(string, "multi-user.target")
      })), {})
    }), {})

    # Bootstrap script path (runs as root during first boot, before systemd)
    bootstrap = optional(string)
  }))
}
