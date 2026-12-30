# Panel de la organización: un sitio sin servidores para sembrar y reparar fallas en todos los equipos y ver, con el
# validador, si siguen rotas o ya las arreglaron. Además, el tablero público para el proyector.
#
#   CloudFront (sitio.tf)  → S3: tablero (index.html) y panel (organizacion.html)
#                          → /api/*: API Gateway HTTP (api.tf) → Lambda api.py
#   Cognito con MFA (acceso.tf): solo organizadores; el tablero no pide login
#   CodeBuild (ejecutor.tf): corre infra/panel/tarea.sh (fallas.sh y make, como en la terminal), uno por equipo
#   Equipos: la lista de S3 (s3://<bucket del estado>/equipos.txt), la misma que usa la terminal (comun.sh)
#   Validador (validador.tf): Lambda cada minuto (EventBridge Scheduler, apagado por defecto) con ciclos cada 13 s, estado en DynamoDB
#
# Los roles del ejecutor y del validador los crea compartido (cada clúster les da admin); acá se les dan permisos.
# Ver README.md.

data "aws_caller_identity" "actual" {}

data "terraform_remote_state" "compartido" {
  backend = "s3"
  config = {
    bucket  = "craftech-hackaton-tfstate-${data.aws_caller_identity.actual.account_id}"
    key     = "compartido/terraform.tfstate"
    region  = var.region_estado
    profile = var.perfil_aws
  }
}

locals {
  cuenta        = data.aws_caller_identity.actual.account_id
  compartido    = data.terraform_remote_state.compartido.outputs
  bucket_estado = "craftech-hackaton-tfstate-${local.cuenta}"
  dominio       = try(local.compartido.dominio, null)
  # Sin dominio, el sitio queda en el nombre de CloudFront.
  host_propio = local.dominio != null ? "${var.subdominio}.${local.dominio}" : null
  host        = coalesce(local.host_propio, module.cdn.cloudfront_distribution_domain_name)
  # Versión de Minecraft Java de los servidores (la de la imagen de Paper: <versión>-<build>-<revisión>): para el
  # archivo de acceso de cada equipo y el login de la sonda del cliente simulado.
  version_java = split("-", trimspace(file("${path.module}/../imagenes/paper/etiqueta")))[0]

  # Salidas de construir.sh (make panel): no se versionan.
  construido = "${path.module}/build"
}

# Sitio, fuente de fallas.sh para CodeBuild y su caché de Terraform.
module "bucket" {
  source  = "terraform-aws-modules/s3-bucket/aws"
  version = "5.16.1"

  bucket        = "craftech-hackaton-panel-${local.cuenta}"
  force_destroy = true

  server_side_encryption_configuration = {
    rule = {
      apply_server_side_encryption_by_default = {
        sse_algorithm = "AES256"
      }
    }
  }
}

# Solo CloudFront lee el sitio (OAC); CodeBuild y las Lambdas usan sus roles. Aparte del módulo: depende de la
# distribución, que a su vez usa el bucket como origen.
resource "aws_s3_bucket_policy" "sitio" {
  bucket = module.bucket.s3_bucket_id
  policy = data.aws_iam_policy_document.bucket.json
}

data "aws_iam_policy_document" "bucket" {
  statement {
    sid       = "CloudFrontLeeElSitio"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::craftech-hackaton-panel-${local.cuenta}/sitio/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [module.cdn.cloudfront_distribution_arn]
    }
  }
}

# Estado del validador (ítem pk = "estado", lo escribe la Lambda del validador y lo lee la API).
module "tabla" {
  source  = "terraform-aws-modules/dynamodb-table/aws"
  version = "5.5.2"

  name         = "mcnet-panel"
  hash_key     = "pk"
  billing_mode = "PAY_PER_REQUEST"
  attributes   = [{ name = "pk", type = "S" }]
}
