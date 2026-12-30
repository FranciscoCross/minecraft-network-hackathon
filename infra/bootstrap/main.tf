# Bucket del estado de Terraform de la hackatón y zona DNS del subdominio.
# Se aplica una sola vez, con estado local; el resto del código usa este bucket
# como backend con bloqueo nativo de S3 (use_lockfile, Terraform >= 1.10).

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

variable "perfil_aws" {
  description = "Perfil de AWS CLI con acceso a la cuenta sandbox (make y comun.sh lo pasan desde PERFIL o AWS_PROFILE)"
  type        = string
  default     = "default"
}

# El bucket del estado queda en us-east-1 (ver backend.hcl); los equipos corren en sa-east-1. Otro nombre que el
# "region" de compartido y equipo, para que TF_VAR_region (REGION del Makefile) no lo mueva.
variable "region_estado" {
  type    = string
  default = "us-east-1"
}

# El subdominio sale de ../compartido/hackaton.auto.tfvars (make bootstrap lo pasa con -var-file): un solo lugar.
variable "dominio" {
  description = "Subdominio delegado para la hackatón (p. ej. hackaton.<dominio>). null = sin zona DNS"
  type        = string
  default     = null
}

provider "aws" {
  profile = var.perfil_aws
  region  = var.region_estado
  # Solo la cuenta de la hackatón (../cuenta-aws): con un perfil de otra cuenta, Terraform corta antes de tocar nada.
  allowed_account_ids = [trimspace(file("${path.module}/../cuenta-aws"))]

  # Proyecto y Componente: con eso infra/residuos.sh encuentra lo que quede después de destruir.
  default_tags {
    tags = {
      Proyecto    = "hackaton-minecraft"
      Componente  = "bootstrap"
      Gestion     = "terraform"
      Repositorio = "taller-hackaton"
    }
  }
}

data "aws_caller_identity" "actual" {}

module "estado" {
  source  = "terraform-aws-modules/s3-bucket/aws"
  version = "5.16.1"

  bucket = "craftech-hackaton-tfstate-${data.aws_caller_identity.actual.account_id}"

  versioning = {
    enabled = true
  }

  server_side_encryption_configuration = {
    rule = {
      apply_server_side_encryption_by_default = {
        sse_algorithm = "AES256"
      }
    }
  }
}

output "bucket_estado" {
  value = module.estado.s3_bucket_id
}

# Zona del subdominio. Vive acá y no en compartido para que no se recree entre pruebas: cada zona nueva recibe otros
# NS y había que volver a cargarlos en Cloudflare y esperar la delegación antes de desplegar. compartido la busca por
# nombre. Cuesta US$ 0,50 por mes (https://aws.amazon.com/route53/pricing/). Quien administre el dominio padre la
# delega con los NS de la salida zona_ns (make delegacion).
module "zona" {
  source  = "terraform-aws-modules/route53/aws"
  version = "6.5.1"

  create = var.dominio != null
  name   = var.dominio
}

output "zona_id" {
  value = var.dominio == null ? null : module.zona.id
}

output "zona_ns" {
  value = var.dominio == null ? null : module.zona.name_servers
}
