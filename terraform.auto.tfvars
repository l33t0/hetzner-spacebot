# terraform.auto.tfvars - Default configuration values
#
# Override these in environment-specific .tfvars files or via CLI:
#   tofu plan -var="hostname=my-server"
#

# =============================================================================
# Server Configuration
# =============================================================================

server_type = "cax21"
location    = "nbg1" # Nuremberg, Germany
hostname    = "spacebot-server"

# =============================================================================
# Encrypted Volume
# =============================================================================

data_volume_size_gb = 60 # Leave ~20GB for OS on cax21
data_mount_path     = "/srv/data"

# =============================================================================
# Users and Groups
# =============================================================================

admin_user = "ubuntu"
data_group = "srv-data"
data_gid   = 2000

# =============================================================================
# Spacebot
# =============================================================================

spacebot_image = "ghcr.io/spacedriveapp/spacebot:latest"
gateway_port   = 19898

# =============================================================================
# Data Sync
# =============================================================================

sync_excludes = [
  # Build artifacts & caches
  ".cache/**",

  # Git repos (re-cloneable)
  ".git/**",

  # Logs & runtime state
  "logs/**",
  "*.log",
  "*.sock",
  "*.pid",
  "*.tmp",
  "*.lock",

  # App-generated backups (redundant with rclone sync)
  "*.bak",

  # LanceDB WAL (rebuilt on startup)
  "lance/**/.tmp_lance/**",
]

sync_batch_delay_seconds = 30

# =============================================================================
# Components
# =============================================================================

components = {
  # ===========================================================================
  # BASE - Core system (order: 10)
  # ===========================================================================
  base = {
    order       = 10
    description = "Base system packages and admin user"

    packages = [
      "curl", "wget", "git", "jq", "unzip",
      "cryptsetup", "acl", "python3", "ca-certificates",
      "inotify-tools", "unattended-upgrades",
      "docker.io"
    ]

    groups = {
      srv-data = { gid = 2000 }
      docker   = { gid = 999 }
    }

    user = {
      name     = "ubuntu"
      uid      = 1000
      shell    = "/bin/bash"
      is_admin = true
      groups   = ["srv-data"]
    }

    files = {
      apt-lock-timeout = {
        path    = "/etc/apt/apt.conf.d/99-lock-timeout"
        content = "DPkg::Lock::Timeout \"120\";\n"
      }
    }
  }

  # ===========================================================================
  # LUKS - Encrypted volume (order: 20)
  # ===========================================================================
  luks = {
    order       = 20
    description = "LUKS encrypted data volume"

    # LUKS key is handled as a file, not via secrets mechanism
    # (needs to exist before systemd runs)
    files = {
      luks-key = {
        path        = "/root/.luks.key"
        permissions = "0600"
        is_secret   = true
        template    = "luks-key"
      }
      init-script = {
        path        = "/usr/local/bin/luks-init.sh"
        permissions = "0755"
        template    = "luks-init"
      }
      mount-script = {
        path        = "/usr/local/bin/luks-mount.sh"
        permissions = "0755"
        template    = "luks-mount"
      }
      umount-script = {
        path        = "/usr/local/bin/luks-umount.sh"
        permissions = "0755"
        template    = "luks-umount"
      }
      data-dirs-script = {
        path        = "/usr/local/bin/luks-create-dirs.sh"
        permissions = "0755"
        template    = "luks-create-dirs"
      }
    }

    systemd = {
      oneshots = {
        data-volume = {
          description = "Mount LUKS encrypted data volume"
          exec_start  = "/usr/local/bin/luks-mount.sh"
          exec_stop   = "/usr/local/bin/luks-umount.sh"
          after       = ["cryptsetup.target"]
          before      = ["local-fs.target"]
          wanted_by   = "local-fs.target"
        }
        data-dirs = {
          description = "Create service directories on encrypted volume"
          exec_start  = "/usr/local/bin/luks-create-dirs.sh"
          after       = ["data-volume.service"]
          requires    = ["data-volume.service"]
          before      = ["rclone-data-restore.service", "spacebot-onboard.service"]
          wanted_by   = "spacebot-base.target"
        }
      }
    }

    # Root-only, must complete before systemd starts
    bootstrap = "/usr/local/bin/luks-init.sh"
  }

  # ===========================================================================
  # TAILSCALE - Network connectivity (order: 30)
  # ===========================================================================
  tailscale = {
    order       = 30
    description = "Tailscale VPN and SSH access"

    # Per-component secrets: only TS_AUTHKEY
    secrets = {
      owner = "root"
      keys  = ["ts_authkey"]
    }

    files = {
      install-script = {
        path        = "/usr/local/bin/tailscale-install.sh"
        permissions = "0755"
        template    = "tailscale-install"
      }
      setup-script = {
        path        = "/usr/local/bin/tailscale-setup.sh"
        permissions = "0755"
        template    = "tailscale-setup"
      }
    }

    systemd = {
      oneshots = {
        tailscale-install = {
          description = "Install Tailscale"
          exec_start  = "/usr/local/bin/tailscale-install.sh"
          after       = ["network-online.target"]
          requires    = ["network-online.target"]
          before      = ["tailscale-setup.service"]
          wanted_by   = "spacebot-base.target"
        }
        tailscale-setup = {
          description       = "Configure Tailscale"
          exec_start        = "/usr/local/bin/tailscale-setup.sh"
          after             = ["network-online.target", "tailscaled.service", "tailscale-install.service"]
          requires          = ["tailscale-install.service"]
          wanted_by         = "spacebot-base.target"
          environment_files = ["/etc/spacebot/tailscale.secrets"]
        }
      }
    }
  }

  # ===========================================================================
  # RCLONE - Backup infrastructure (order: 40)
  # ===========================================================================
  rclone = {
    order       = 40
    description = "Rclone backup and restore to R2"

    user = {
      name = "svc-backup"
      uid  = 1002
      home = "backup"
    }

    # R2 credentials are in /etc/rclone.conf (separate file with its own permissions)
    # No need for a separate secrets file - rclone has its own config paradigm

    files = {
      install-script = {
        path        = "/usr/local/bin/rclone-install.sh"
        permissions = "0755"
        template    = "rclone-install"
      }
      rclone-conf = {
        path        = "/etc/rclone.conf"
        permissions = "0600"
        owner       = "svc-backup"
        is_secret   = true
        template    = "rclone-conf"
      }
      watch-sync-script = {
        path        = "/usr/local/bin/rclone-watch-sync.sh"
        permissions = "0755"
        template    = "rclone-watch-sync"
      }
      restore-script = {
        path        = "/usr/local/bin/rclone-restore.sh"
        permissions = "0755"
        template    = "rclone-restore"
      }
    }

    systemd = {
      oneshots = {
        rclone-install = {
          description = "Install rclone"
          exec_start  = "/usr/local/bin/rclone-install.sh"
          after       = ["network-online.target"]
          requires    = ["network-online.target"]
          before      = ["rclone-data-restore.service", "rclone-data-watch-sync.service"]
          wanted_by   = "spacebot-base.target"
        }
        rclone-data-restore = {
          description = "Restore data from R2 backup"
          exec_start  = "/usr/local/bin/rclone-restore.sh"
          after       = ["data-volume.service", "data-dirs.service", "network-online.target", "rclone-install.service"]
          requires    = ["data-volume.service", "data-dirs.service", "rclone-install.service", "network-online.target"]
          wanted_by   = "spacebot-base.target"
        }
      }
      services = {
        rclone-data-watch-sync = {
          description       = "Watch and sync data to R2 on file changes"
          type              = "simple"
          user              = "svc-backup"
          group             = "srv-data"
          exec_start        = "/usr/local/bin/rclone-watch-sync.sh"
          after             = ["spacebot-base.target", "network-online.target", "rclone-install.service"]
          requires          = ["data-volume.service", "rclone-install.service", "spacebot-base.target"]
          wanted_by         = "spacebot.target"
          restart           = "always"
          timeout_stop_sec  = 180
          runtime_directory = "rclone-sync"
          logs_directory    = "rclone-sync"
          hardening = {
            read_only_paths = ["/srv/data"]
          }
        }
      }
    }
  }

  # ===========================================================================
  # SPACEBOT - Application (order: 60)
  # ===========================================================================
  spacebot = {
    order       = 60
    description = "Spacebot AI Agent"

    user = {
      name   = "svc-spacebot"
      uid    = 1001
      home   = "spacebot"
      groups = ["docker"]
    }

    secrets = {
      owner = "svc-spacebot"
      keys  = ["anthropic_api_key", "discord_bot_token", "discord_guild_id", "telegram_bot_token", "slack_app_token", "slack_bot_token"]
    }

    files = {
      pull-script = {
        path        = "/usr/local/bin/spacebot-pull.sh"
        permissions = "0755"
        template    = "spacebot-pull"
      }
      run-script = {
        path        = "/usr/local/bin/spacebot-run.sh"
        permissions = "0755"
        template    = "spacebot-run"
      }
      onboard-script = {
        path        = "/usr/local/bin/spacebot-onboard.sh"
        permissions = "0755"
        template    = "spacebot-onboard"
      }
    }

    systemd = {
      oneshots = {
        spacebot-pull = {
          description = "Pull Spacebot Docker image"
          exec_start  = "/usr/local/bin/spacebot-pull.sh"
          after       = ["network-online.target", "docker.service"]
          requires    = ["network-online.target", "docker.service"]
          before      = ["spacebot-onboard.service", "spacebot.service"]
          wanted_by   = "spacebot-base.target"
        }
        spacebot-onboard = {
          description       = "Spacebot initial onboarding"
          exec_start        = "/usr/local/bin/spacebot-onboard.sh"
          after             = ["rclone-data-restore.service", "data-volume.service", "data-dirs.service", "spacebot-pull.service"]
          requires          = ["data-volume.service", "data-dirs.service", "spacebot-pull.service", "rclone-data-restore.service"]
          wanted_by         = "spacebot-base.target"
          environment_files = ["/etc/spacebot/spacebot.secrets"]
        }
      }
      services = {
        spacebot = {
          description          = "Spacebot AI Agent"
          user                 = "svc-spacebot"
          group                = "srv-data"
          supplementary_groups = ["docker"]
          working_dir          = "/srv/data/spacebot"
          exec_start           = "/usr/local/bin/spacebot-run.sh"
          exec_stop            = "/usr/bin/docker stop -t 30 spacebot"
          environment_files    = ["/etc/spacebot/spacebot.secrets"]
          after                = ["spacebot-base.target", "docker.service"]
          requires             = ["spacebot-base.target", "docker.service"]
          wanted_by            = "spacebot.target"
          restart              = "always"
          hardening = {
            read_write_paths          = ["/srv/data/spacebot", "/run/docker.sock"]
            restrict_address_families = ["AF_INET", "AF_INET6", "AF_UNIX"]
          }
        }
      }
      targets = {
        spacebot-base = {
          description = "Spacebot Infrastructure Ready"
          requires = [
            "data-volume.service",
            "data-dirs.service",
            "tailscale-install.service",
            "tailscale-setup.service",
            "rclone-install.service",
            "rclone-data-restore.service",
            "spacebot-pull.service",
            "spacebot-onboard.service"
          ]
          after = [
            "data-volume.service",
            "data-dirs.service",
            "tailscale-install.service",
            "tailscale-setup.service",
            "rclone-install.service",
            "rclone-data-restore.service",
            "spacebot-pull.service",
            "spacebot-onboard.service"
          ]
        }
        spacebot = {
          description = "Spacebot Application Stack"
          requires    = ["spacebot-base.target"]
          after       = ["spacebot-base.target"]
        }
      }
    }
  }
}
