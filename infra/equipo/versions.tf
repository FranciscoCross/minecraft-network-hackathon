terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Un workspace por equipo: terraform workspace new <equipo>
  # Bucket y clave al hacer init: make compartido / make equipo-init (iniciar() de comun.sh).
  backend "s3" {
    workspace_key_prefix = "equipos"
  }
}

provider "aws" {
  profile = local.perfil
  region  = var.region
  # Solo la cuenta de la hackatón (../cuenta-aws): con un perfil de otra cuenta, Terraform corta antes de tocar nada.
  allowed_account_ids = [trimspace(file("${path.module}/../cuenta-aws"))]

  # Lo que crean Auto Mode (nodos, sus discos e interfaces) y el driver de EBS (mundos) lleva las mismas
  # etiquetas del proyecto (local.etiquetas, en plataforma.tf): infra/residuos.sh y equipo/restos.sh las buscan.
  default_tags {
    tags = merge(local.etiquetas, {
      Gestion     = "terraform"
      Repositorio = "taller-hackaton"
    })
  }
}

provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = concat(["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region], local.perfil_cli)
    }
  }
}
