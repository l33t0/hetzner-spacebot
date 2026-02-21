terraform {
  required_version = ">= 1.11"

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "1.59.0"
    }
    sops = {
      source  = "carlpett/sops"
      version = "1.3.0"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "4.2.0"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "5.16.0"
    }
    tailscale = {
      source  = "tailscale/tailscale"
      version = "0.27.0"
    }
  }
}

data "sops_file" "secrets" {
  source_file = "secrets.enc.yaml"
}

provider "hcloud" {
  token = data.sops_file.secrets.data["hetzner_token"]
}

provider "cloudflare" {
  api_token = data.sops_file.secrets.data["cloudflare_api_token"]
}

provider "tailscale" {
  oauth_client_id     = data.sops_file.secrets.data["ts_oauth_client_id"]
  oauth_client_secret = data.sops_file.secrets.data["ts_oauth_client_secret"]
}