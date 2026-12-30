packer {
  required_plugins {
    azure = {
      version = ">= 2.1.0"
      source  = "github.com/hashicorp/azure"
    }
  }
}

variable "location" {
  type    = string
  default = "eastus2"
}

variable "resource_group" {
  type    = string
  default = "ichor-rg"
}

variable "gallery_name" {
  type    = string
  default = "ichor"
}

variable "image_version" {
  type    = string
  default = "1.0.0"
}

source "azure-arm" "ichor_ubuntu" {
  use_azure_cli_auth = true
  location           = var.location
  vm_size            = "Standard_D4alds_v6"
  os_type            = "Linux"
  image_publisher    = "Canonical"
  image_offer        = "ubuntu-24_04-lts"
  image_sku          = "server"

  shared_image_gallery_destination {
    resource_group      = var.resource_group
    gallery_name        = var.gallery_name
    image_name          = "ubuntu24-runner"
    image_version       = var.image_version
    replication_regions = [var.location]
  }
}

build {
  sources = ["source.azure-arm.ichor_ubuntu"]

  provisioner "shell" {
    inline = [
      "sudo useradd -m -s /bin/bash ichor || true",
      "sudo apt-get update && sudo apt-get install -y docker.io git curl jq zstd build-essential pkg-config libssl-dev",
      "sudo usermod -aG docker ichor || true",
      "sudo mkdir -p /opt/actions-runner && cd /opt/actions-runner",
      "curl -fsSL https://github.com/actions/runner/releases/download/v2.323.0/actions-runner-linux-x64-2.323.0.tar.gz | sudo tar xz",
      "sudo ./bin/installdependencies.sh",
      "sudo chown -R ichor:ichor /opt/actions-runner"
    ]
  }
}
