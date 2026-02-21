<p align="center">
  <a href="https://www.hetzner.com/cloud/">
    <img src=".github/assets/hetzner.svg" alt="Hetzner" height="48" />
  </a>
  <span>&nbsp;&times;&nbsp;</span>
  <a href="https://github.com/spacedriveapp/spacebot">
    <img src=".github/assets/spacebot.png" alt="Spacebot" height="48" />
  </a>
</p>

<h1 align="center">hetzner-spacebot</h1>

<p align="center">
  <strong>Declarative <a href="https://github.com/spacedriveapp/spacebot">Spacebot</a> deployment on Hetzner Cloud.</strong><br/>
  One <code>tofu apply</code>. LUKS encryption. R2 backups. Tailscale networking.<br/>
  Cattle, not pets.
</p>

<p align="center">
  <a href="https://github.com/l33t0/hetzner-spacebot/blob/master/LICENSE">
    <img src="https://img.shields.io/github/license/l33t0/hetzner-spacebot?style=flat" alt="License" />
  </a>
  <a href="https://github.com/l33t0/hetzner-spacebot/stargazers">
    <img src="https://img.shields.io/github/stars/l33t0/hetzner-spacebot?style=flat" alt="Stars" />
  </a>
</p>

<p align="center">
  <sub>Based on <a href="https://github.com/shousper/hetzner-openclaw">hetzner-openclaw</a> by <a href="https://github.com/shousper">@shousper</a></sub>
</p>

---

OpenTofu deployment for running [Spacebot](https://github.com/spacedriveapp/spacebot) on a single Hetzner Cloud ARM server. A declarative component map drives the entire system: OpenTofu aggregates components into a cloud-init payload containing systemd units, shell scripts, and secrets — all delivered at server creation time. Persistent data is LUKS-encrypted at rest and continuously synced to Cloudflare R2 via rclone. A destroyed server rebuilds from scratch; data restores automatically from R2 on first boot.

## Why Hetzner

A **CAX21** (Ampere ARM, 4 vCPUs, 8 GB RAM, 80 GB NVMe) costs **EUR 6.49/month**. Combined with Cloudflare R2 (~$1.50/month), total operating cost is **under $10/month**.

No managed services — no KMS, no managed databases, no container orchestration. Just a Linux VM with LUKS encryption, systemd orchestration, and rclone sync to R2. The server is cattle: if something breaks, fix the declaration and reprovision. All persistent state lives in R2.

## Quick Start

```sh
tofu init
tofu apply
```

The server boots, installs packages, initializes LUKS, pulls the Spacebot Docker image, starts the systemd DAG, and brings up the agent. Takes a few minutes.

```sh
# Spacebot web UI
tofu output tailscale_url

# Shell access
tailscale ssh spacebot-server

# Destroy and recreate (data preserved in R2)
tofu destroy && tofu apply
```

## Prerequisites

### Tools

Pinned via [mise](https://mise.jdx.dev/) in `.mise.toml`:

| Tool | Version |
|------|---------|
| OpenTofu | 1.11.4 |
| SOPS | 3.10.2 |
| age | 1.3.1 |
| rclone | 1.73.0 |

### Credentials

Encrypted with SOPS + age in `secrets.enc.yaml`. See [`secrets.template.yaml`](secrets.template.yaml) for every required key.

| Credential | Purpose |
|---|---|
| Hetzner API token | Server, firewall, SSH key provisioning |
| Cloudflare API token + account ID | R2 bucket and scoped access token (needs R2 Edit + User API Tokens Edit) |
| Tailscale OAuth client ID + secret | Auth key generation and device cleanup (`devices:core` R+W, `auth_keys`) |
| Tailnet DNS suffix | Tailscale serve URL (e.g. `tail1234.ts.net`) |
| LUKS passphrase | Disk encryption |
| rclone crypt password + salt | Client-side encryption for R2 backups |
| Anthropic API key | Spacebot LLM access |
| Discord bot token + guild ID | Discord integration (optional) |
| Telegram bot token | Telegram integration (optional) |
| Slack app + bot tokens | Slack integration (optional) |

```sh
cp secrets.template.yaml secrets.yaml
# Fill in all values
sops encrypt secrets.yaml > secrets.enc.yaml
```

## Operations

```sh
mise run ssh:enable     # Open inbound SSH for debugging
mise run ssh:disable    # Close it
mise run ssh:connect    # SSH via public IP (requires ssh:enable)
mise run reset          # Full wipe: destroy + delete R2 data + recreate
```

## How It Works

Five components compose into a systemd DAG with parallel execution:

| Component | Order | What it does |
|-----------|-------|-------------|
| **base** | 10 | Core packages, admin user, Docker |
| **luks** | 20 | LUKS encrypted volume at `/srv/data` |
| **tailscale** | 30 | VPN mesh, SSH access, HTTPS serve |
| **rclone** | 40 | Encrypted backup/restore to Cloudflare R2 |
| **spacebot** | 60 | Docker image pull, run, onboarding |

```
cryptsetup.target          network-online.target
       |                    /        |        \
       v                   v         v         v
 data-volume          tailscale-  rclone-   spacebot-pull
   .service           install     install     .service
       |              .service    .service
       v                 |           |
  data-dirs              v           |
   .service          tailscale-     |
       |               setup        |
       |              .service      |
       |                            |
       +-----> rclone-data-restore <+
       |         .service
       |            |
       +-----> spacebot-onboard <-- spacebot-pull
                  .service            .service

             All oneshots converge into:
              spacebot-base.target
               /                \
              v                  v
       spacebot.service    rclone-data-watch-sync.service
              \                  /
               v                v
              spacebot.target
```

See [ARCHITECTURE.md](ARCHITECTURE.md) for the deep dive — component aggregation engine, cloud-init pipeline, security model, secrets isolation, and backup/restore mechanics.

## Repository Layout

```
.
├── main.tf                          Server, firewall, SSH key, cloud-init
├── locals.tf                        Component aggregation engine
├── variables.tf                     Variable schema + component type
├── backup.tf                        R2 bucket + scoped API token
├── providers.tf                     Provider config (hcloud, sops, tls, cloudflare, tailscale)
├── tailscale.tf                     Auth key + device cleanup
├── outputs.tf                       Outputs (IPv4, SSH key, Tailscale URL, R2 creds)
├── terraform.auto.tfvars            Component declarations + config values
├── secrets.template.yaml            Required secret keys
├── scripts/
│   ├── bootstrap-server.sh.tftpl    Master bootstrap script
│   ├── luks-*.sh.tftpl              LUKS init / mount / umount / create-dirs
│   ├── tailscale-*.sh{,.tftpl}      Install, setup, cleanup
│   ├── rclone-*.sh{,.tftpl}         Install, restore, watch-sync
│   ├── spacebot-pull.sh.tftpl       Pull Docker image
│   ├── spacebot-run.sh.tftpl        Docker run wrapper
│   └── spacebot-onboard.sh.tftpl    First-run setup + ACLs
└── templates/
    ├── cloud-config.yaml.tftpl      Cloud-init template
    └── generated/                   Systemd unit templates
```

## License

[MIT](LICENSE) — based on [hetzner-openclaw](https://github.com/shousper/hetzner-openclaw) by [@shousper](https://github.com/shousper).
