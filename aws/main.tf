# Servicios de app-2-agenda, con su propio estado. La base (red, VM, cluster,
# Caddy y roles comunes) se administra en otro repo: aqui solo se lee.
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "tfstate-818651033760-us-east-2"
    key          = "agenda/aws/terraform.tfstate" # no compartir con otro repo
    region       = "us-east-2"
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Proyecto      = "infra"
      GestionadoPor = "terraform"
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-2"
}

module "ecs" {
  source = "./services/ecs"
  region = var.region
}
