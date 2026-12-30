terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # Bucket y clave al hacer init: make compartido / make equipo-init (iniciar() de comun.sh).
  backend "s3" {}
}

provider "aws" {
  profile = var.perfil_aws
  region  = var.region
  # Solo la cuenta de la hackatón (../cuenta-aws): con un perfil de otra cuenta, Terraform corta antes de tocar nada.
  allowed_account_ids = [trimspace(file("${path.module}/../cuenta-aws"))]

  # Proyecto y Componente: con eso infra/residuos.sh encuentra lo que quede después de destruir.
  default_tags {
    tags = {
      Proyecto    = "hackaton-minecraft"
      Componente  = "compartido"
      Gestion     = "terraform"
      Repositorio = "taller-hackaton"
    }
  }
}
