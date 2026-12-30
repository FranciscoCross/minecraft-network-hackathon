terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.6"
    }
  }

  # Configuración en backend.hcl: terraform init -backend-config=backend.hcl
  backend "s3" {}
}

provider "aws" {
  profile = var.perfil_aws
  region  = var.region

  default_tags {
    tags = {
      Proyecto    = "hackaton-minecraft"
      Gestion     = "terraform"
      Repositorio = "taller-hackaton"
    }
  }
}
