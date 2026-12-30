data "aws_caller_identity" "actual" {}

locals {
  clave_stack = "stack/stack.tar.gz"
}

# Artefactos: paquete del stack y entorno de cada equipo. Solo organizadores.
module "artefactos" {
  source  = "terraform-aws-modules/s3-bucket/aws"
  version = "5.16.1"

  bucket        = "craftech-hackaton-artefactos-${data.aws_caller_identity.actual.account_id}"
  force_destroy = true

  server_side_encryption_configuration = {
    rule = {
      apply_server_side_encryption_by_default = {
        sse_algorithm = "AES256"
      }
    }
  }
}

data "archive_file" "stack" {
  type        = "tar.gz"
  source_dir  = "${path.module}/../../../stack"
  output_path = "${path.module}/.terraform/stack.tar.gz"
  excludes    = [".env", "run", "run/**", "README.md"]
}

module "stack" {
  source  = "terraform-aws-modules/s3-bucket/aws//modules/object"
  version = "5.16.1"

  bucket      = module.artefactos.s3_bucket_id
  key         = local.clave_stack
  file_source = data.archive_file.stack.output_path
  etag        = data.archive_file.stack.output_md5
}

module "equipo" {
  source   = "../modules/equipo"
  for_each = var.equipos

  nombre              = each.key
  cidr_vpc            = each.value.cidr_vpc
  zona_disponibilidad = var.zona_disponibilidad
  tipo_instancia      = var.tipo_instancia
  online_mode         = var.online_mode
  fallas              = each.value.fallas

  artefactos = {
    bucket     = module.artefactos.s3_bucket_id
    bucket_arn = module.artefactos.s3_bucket_arn
    clave      = local.clave_stack
  }

  depends_on = [module.stack]
}
