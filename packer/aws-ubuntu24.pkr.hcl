packer {
  required_plugins {
    amazon = {
      version = ">= 1.3.0"
      source  = "github.com/hashicorp/amazon"
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "image_version" {
  type    = string
  default = "1.0.0"
}

source "amazon-ebs" "ichor_ubuntu" {
  region        = var.region
  instance_type = "c7i.xlarge"
  ami_name      = "ichor-ubuntu24-${var.image_version}"
  ssh_username  = "ubuntu"

  source_ami_filter {
    filters = {
      name                = "ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    most_recent = true
    owners      = ["099720109477"]
  }
}

build {
  sources = ["source.amazon-ebs.ichor_ubuntu"]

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
