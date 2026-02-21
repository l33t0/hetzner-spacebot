# locals.tf - Component aggregation and generation logic

locals {
  # ===========================================================================
  # Secrets from SOPS
  # ===========================================================================
  secrets               = data.sops_file.secrets.data
  cloudflare_account_id = local.secrets["cloudflare_account_id"]

  # ===========================================================================
  # LUKS Configuration (computed)
  # ===========================================================================
  luks_file   = "/var/lib/data-encrypted.img"
  luks_mapper = "srv-data"
  luks_size   = var.data_volume_size_gb * 1024 # GB to MB for dd

  # ===========================================================================
  # Component Filtering and Ordering
  # ===========================================================================

  # Filter to enabled components only
  enabled_components = {
    for name, comp in var.components : name => comp if comp.enabled
  }

  # Sort components by order for bootstrap sequencing
  component_order_keys = sort([
    for name, comp in local.enabled_components :
    format("%03d:%s", comp.order, name)
  ])

  # Ordered component names (for bootstrap generation)
  ordered_component_names = [
    for key in local.component_order_keys : split(":", key)[1]
  ]

  # ===========================================================================
  # Template Content Resolution
  # ===========================================================================

  template_content = {
    # LUKS key (written directly, not via secrets mechanism)
    "luks-key" = local.secrets["luks_passphrase"]

    # rclone configuration (R2 credentials + crypt overlay)
    "rclone-conf" = <<-EOT
[r2]
type = s3
provider = Cloudflare
access_key_id = ${local.r2_access_key_id}
secret_access_key = ${local.r2_secret_access_key}
endpoint = https://${local.cloudflare_account_id}.r2.cloudflarestorage.com
acl = private

[r2crypt]
type = crypt
remote = r2:${local.secrets["r2_bucket"]}/spacebot-data
password = ${local.secrets["rclone_crypt_password"]}
password2 = ${local.secrets["rclone_crypt_salt"]}
filename_encryption = off
EOT

    # Static scripts (idempotent, no template vars needed)
    "tailscale-install" = file("${path.module}/scripts/tailscale-install.sh")
    "rclone-install"    = file("${path.module}/scripts/rclone-install.sh")

    # LUKS scripts
    "luks-init" = templatefile("${path.module}/scripts/luks-init.sh.tftpl", {
      luks_file   = local.luks_file
      luks_mapper = local.luks_mapper
      luks_size   = local.luks_size
      data_mount  = var.data_mount_path
    })

    "luks-mount" = templatefile("${path.module}/scripts/luks-mount.sh.tftpl", {
      luks_file   = local.luks_file
      luks_mapper = local.luks_mapper
      data_mount  = var.data_mount_path
    })

    "luks-umount" = templatefile("${path.module}/scripts/luks-umount.sh.tftpl", {
      luks_mapper = local.luks_mapper
      data_mount  = var.data_mount_path
    })

    "spacebot-pull" = templatefile("${path.module}/scripts/spacebot-pull.sh.tftpl", {
      spacebot_image = var.spacebot_image
    })

    "spacebot-run" = templatefile("${path.module}/scripts/spacebot-run.sh.tftpl", {
      data_mount_path = var.data_mount_path
      gateway_port    = var.gateway_port
      spacebot_image  = var.spacebot_image
    })

    # Templated scripts
    "rclone-restore" = templatefile("${path.module}/scripts/rclone-restore.sh.tftpl", {
      data_mount_path = var.data_mount_path
      data_group      = var.data_group
      sync_excludes   = var.sync_excludes
      spacebot_user   = local.spacebot_user
      backup_user     = local.backup_user
    })

    "rclone-watch-sync" = templatefile("${path.module}/scripts/rclone-watch-sync.sh.tftpl", {
      data_mount_path          = var.data_mount_path
      sync_excludes            = var.sync_excludes
      sync_batch_delay_seconds = var.sync_batch_delay_seconds
    })

    "luks-create-dirs" = templatefile("${path.module}/scripts/luks-create-dirs.sh.tftpl", {
      data_mount    = var.data_mount_path
      service_users = local.service_users
      data_group    = var.data_group
    })

    "tailscale-setup" = templatefile("${path.module}/scripts/tailscale-setup.sh.tftpl", {
      hostname     = var.hostname
      gateway_port = var.gateway_port
    })

    "spacebot-onboard" = templatefile("${path.module}/scripts/spacebot-onboard.sh.tftpl", {
      data_mount_path = var.data_mount_path
      data_group      = var.data_group
      spacebot_user   = local.spacebot_user
      backup_user     = local.backup_user
    })

  }

  # ===========================================================================
  # Package Aggregation
  # ===========================================================================

  all_packages = distinct(flatten([
    for name, comp in local.enabled_components : comp.packages
  ]))

  # ===========================================================================
  # Group Aggregation
  # ===========================================================================

  all_groups = merge([
    for name, comp in local.enabled_components : comp.groups
  ]...)

  # ===========================================================================
  # User Aggregation
  # ===========================================================================

  all_users = {
    for comp_name, comp in local.enabled_components : comp.user.name => {
      uid   = comp.user.uid
      shell = comp.user.shell
      home = comp.user.home != null ? (
        startswith(comp.user.home, "/") ? comp.user.home : "${var.data_mount_path}/${comp.user.home}"
      ) : null
      groups   = comp.user.groups
      is_admin = comp.user.is_admin
    }
    if comp.user != null
  }

  admin_users = {
    for name, user in local.all_users : name => user if user.is_admin
  }

  service_users = {
    for name, user in local.all_users : name => user if !user.is_admin
  }

  # ===========================================================================
  # Per-Component Secrets Generation (Least Privilege)
  # ===========================================================================

  # Secrets generated by Tofu resources (not from SOPS).
  # Keys are lowercase (matching SOPS convention). Components reference these
  # via secrets.keys, and the output pipeline applies upper() for env var names.
  generated_secrets = {
    "ts_authkey" = tailscale_tailnet_key.server.key
  }

  # Determine which components have secrets to generate
  components_with_secrets = {
    for comp_name, comp in local.enabled_components : comp_name => comp
    if length(try(comp.secrets.keys, [])) > 0
  }

  # Determine owner for each component's secrets file
  component_secret_owners = {
    for comp_name, comp in local.components_with_secrets : comp_name => coalesce(
      try(comp.secrets.owner, null),
      try(comp.user.name, null),
      "root"
    )
  }

  _all_secrets = merge(local.secrets, local.generated_secrets)

  # Generate secrets file content for each component.
  # Keys are upper-cased for env var names. jsonencode produces properly-escaped
  # double-quoted strings valid for both shell source and systemd EnvironmentFile.
  component_secrets_content = {
    for comp_name, comp in local.components_with_secrets : comp_name => join("\n", concat(
      ["# Secrets for ${comp_name} component"],
      ["# Mode 0600, owner ${local.component_secret_owners[comp_name]}"],
      [
        for key in try(comp.secrets.keys, []) :
        "${upper(key)}=${jsonencode(local._all_secrets[key])}"
      ],
    ))
  }

  # Generate file entries for component secrets
  component_secret_files = {
    for comp_name, content in local.component_secrets_content : "generated/${comp_name}-secrets" => {
      path        = "/etc/spacebot/${comp_name}.secrets"
      permissions = "0600"
      owner       = local.component_secret_owners[comp_name]
      group       = coalesce(try(local.components_with_secrets[comp_name].secrets.group, null), var.data_group)
      is_secret   = true
      content     = content
    }
  }

  # ===========================================================================
  # File Aggregation (component files + generated secrets)
  # ===========================================================================

  # Component-defined files
  component_files = merge([
    for comp_name, comp in local.enabled_components : {
      for file_name, file in comp.files : "${comp_name}/${file_name}" => {
        path        = file.path
        permissions = file.permissions
        owner       = file.owner
        group       = file.group
        is_secret   = file.is_secret
        content = file.content != null ? file.content : (
          file.template != null ? local.template_content[file.template] : ""
        )
      }
    }
  ]...)

  # Merge component files with generated secrets files
  all_files = merge(local.component_files, local.component_secret_files)

  # ===========================================================================
  # Systemd Unit Aggregation
  # ===========================================================================

  all_services = merge([
    for comp_name, comp in local.enabled_components : {
      for name, svc in try(comp.systemd.services, {}) : name => svc
    }
  ]...)

  all_oneshots = merge([
    for comp_name, comp in local.enabled_components : {
      for name, unit in try(comp.systemd.oneshots, {}) : name => unit
    }
  ]...)

  all_targets = merge([
    for comp_name, comp in local.enabled_components : {
      for name, unit in try(comp.systemd.targets, {}) : name => unit
    }
  ]...)

  # ===========================================================================
  # Rendered Systemd Units
  # ===========================================================================

  rendered_services = {
    for name, svc in local.all_services : name => templatefile(
      "${path.module}/templates/generated/service.unit.tftpl",
      {
        description          = svc.description
        type                 = svc.type
        user                 = svc.user
        group                = coalesce(svc.group, var.data_group)
        working_dir          = svc.working_dir
        exec_start           = svc.exec_start
        exec_stop            = svc.exec_stop
        restart              = svc.restart
        restart_sec          = svc.restart_sec
        timeout_stop_sec     = svc.timeout_stop_sec
        after                = svc.after
        requires             = svc.requires
        wanted_by            = svc.wanted_by
        environment_files    = svc.environment_files
        supplementary_groups = svc.supplementary_groups
        runtime_directory    = svc.runtime_directory
        logs_directory       = svc.logs_directory
        hardening            = svc.hardening
      }
    )
  }

  rendered_oneshots = {
    for name, unit in local.all_oneshots : name => templatefile(
      "${path.module}/templates/generated/oneshot.unit.tftpl",
      {
        description       = unit.description
        user              = unit.user
        exec_start        = unit.exec_start
        exec_stop         = unit.exec_stop
        after             = unit.after
        requires          = unit.requires
        before            = unit.before
        wanted_by         = unit.wanted_by
        remain_after      = unit.remain_after
        environment_files = unit.environment_files
      }
    )
  }

  rendered_targets = {
    for name, unit in local.all_targets : name => templatefile(
      "${path.module}/templates/generated/target.unit.tftpl",
      {
        description = unit.description
        requires    = unit.requires
        after       = unit.after
        wanted_by   = unit.wanted_by
      }
    )
  }

  # ===========================================================================
  # Bootstrap Script Generation
  # ===========================================================================

  bootstrap_sections = [
    for name in local.ordered_component_names : {
      name        = name
      description = local.enabled_components[name].description
      script      = local.enabled_components[name].bootstrap
    }
    if local.enabled_components[name].bootstrap != null
  ]

  all_unit_names = concat(
    [for name, _ in local.rendered_services : "${name}.service"],
    [for name, _ in local.rendered_oneshots : "${name}.service"],
    [for name, _ in local.rendered_targets : "${name}.target"]
  )

  # ===========================================================================
  # Bootstrap Script (rendered template)
  # ===========================================================================

  bootstrap_script = templatefile("${path.module}/scripts/bootstrap-server.sh.tftpl", {
    files              = local.all_files
    bootstrap_sections = local.bootstrap_sections
    unit_names         = local.all_unit_names
    secret_file_paths  = [for k, f in local.all_files : f.path if f.is_secret]
    secrets_ownership  = { for k, f in local.all_files : f.path => "${f.owner}:${f.group}" if f.is_secret && f.owner != "root" }
  })

}

# ===========================================================================
# Convenience Locals
# ===========================================================================
locals {
  spacebot_user = var.components["spacebot"].user.name
  backup_user   = var.components["rclone"].user.name
}
