# Recursos que comparten todos los equipos: artefactos (mapa del lobby y addon de skyblock), imágenes y presupuesto.
# La zona DNS la crea bootstrap (no se destruye entre pruebas); acá se la busca por nombre.

variable "perfil_aws" {
  type    = string
  default = "default"
}

variable "region" {
  type    = string
  default = "sa-east-1"
}

variable "dominio" {
  description = "Subdominio delegado para la hackatón (p. ej. hackaton.<dominio>). null = sin DNS"
  type        = string
  default     = null
}

variable "presupuesto_usd" {
  description = "Tope mensual de la cuenta en USD para las alertas de AWS Budgets. null = sin presupuesto"
  type        = number
  default     = null
}

variable "avisos_presupuesto" {
  description = "Correos que reciben las alertas del presupuesto (organizadores). Vacío = sin presupuesto"
  type        = list(string)
  default     = []
}

variable "organizadores" {
  description = <<-EOT
    ARN de los roles o usuarios de IAM de quienes organizan: admin en todos los clústeres (access entry con
    AmazonEKSClusterAdminPolicy). Quien corre Terraform ya es admin; no hace falta repetirlo.
  EOT
  type        = list(string)
  default     = []
}

data "aws_caller_identity" "actual" {}

data "aws_iam_session_context" "actual" {
  arn = data.aws_caller_identity.actual.arn
}

# Roles del panel (infra/panel): el ejecutor (CodeBuild corre fallas.sh) y el validador (Lambda). Se crean acá para que
# existan antes que los clústeres, que les dan admin (salida organizadores); sus permisos los agrega infra/panel, así
# que sin el panel no pueden nada. Roles simples: no hay módulo de terraform-aws-modules que sume algo para dos.
data "aws_iam_policy_document" "confia_codebuild" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codebuild.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.actual.account_id]
    }
  }
}

data "aws_iam_policy_document" "confia_lambda" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "panel_ejecutor" {
  name               = "mcnet-panel-ejecutor"
  description        = "Panel de la hackatón: CodeBuild siembra y repara fallas (infra/fallas.sh)"
  assume_role_policy = data.aws_iam_policy_document.confia_codebuild.json
}

resource "aws_iam_role" "panel_validador" {
  name               = "mcnet-panel-validador"
  description        = "Panel de la hackatón: Lambda del validador (solo lee)"
  assume_role_policy = data.aws_iam_policy_document.confia_lambda.json
}

# Artefactos: mapa del lobby y addon de skyblock (en stack/externos, los baja make externos; origen y licencia en
# LICENCIAS.md). Solo organizadores; los pods de cada equipo los leen con Pod Identity.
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

module "mapa_lobby" {
  source  = "terraform-aws-modules/s3-bucket/aws//modules/object"
  version = "5.16.1"

  bucket      = module.artefactos.s3_bucket_id
  key         = "mapas/lobby.zip"
  file_source = "${path.module}/../../stack/externos/lobby.zip"
  etag        = filemd5("${path.module}/../../stack/externos/lobby.zip")
}

module "addon_bskyblock" {
  source  = "terraform-aws-modules/s3-bucket/aws//modules/object"
  version = "5.16.1"

  bucket      = module.artefactos.s3_bucket_id
  key         = "addons/BSkyBlock.jar"
  file_source = "${path.module}/../../stack/externos/BSkyBlock.jar"
  etag        = filemd5("${path.module}/../../stack/externos/BSkyBlock.jar")
}

# Imagen de Paper precargada (infra/imagenes/paper): los nodos la bajan de acá en lugar de que cada
# servidor descargue Paper y los plugins al arrancar. Se sube con make imagen.
module "imagen_paper" {
  source  = "terraform-aws-modules/ecr/aws"
  version = "3.2.0"

  repository_name                 = "mcnet/paper"
  repository_image_tag_mutability = "IMMUTABLE"
  repository_image_scan_on_push   = true
  repository_force_delete         = true
  # Los roles de los nodos ya pueden leer (política AmazonEC2ContainerRegistry*); no hace falta dar acceso acá.
  create_repository_policy = false
  attach_repository_policy = false

  repository_lifecycle_policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Quedarse con las últimas 5 imágenes"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 5 }
      action       = { type = "expire" }
    }]
  })
}

# Imagen precargada del proxy (infra/imagenes/proxy): Velocity y sus plugins, sin descargas al arrancar.
module "imagen_proxy" {
  source  = "terraform-aws-modules/ecr/aws"
  version = "3.2.0"

  repository_name                 = "mcnet/proxy"
  repository_image_tag_mutability = "IMMUTABLE"
  repository_image_scan_on_push   = true
  repository_force_delete         = true
  # Los roles de los nodos ya pueden leer (política AmazonEC2ContainerRegistry*); no hace falta dar acceso acá.
  create_repository_policy = false
  attach_repository_policy = false

  repository_lifecycle_policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Quedarse con las últimas 5 imágenes"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 5 }
      action       = { type = "expire" }
    }]
  })
}

# Alertas de gasto de la cuenta (cuenta sandbox de la hackatón): al 50 %, 80 % y 100 % de lo gastado y
# cuando el pronóstico del mes pasa el tope. Solo se crea con tope y destinatarios.
resource "aws_budgets_budget" "hackaton" {
  count = var.presupuesto_usd != null && length(var.avisos_presupuesto) > 0 ? 1 : 0

  name         = "hackaton-minecraft"
  budget_type  = "COST"
  limit_amount = tostring(var.presupuesto_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = [
      { tipo = "ACTUAL", umbral = 50 },
      { tipo = "ACTUAL", umbral = 80 },
      { tipo = "ACTUAL", umbral = 100 },
      { tipo = "FORECASTED", umbral = 100 },
    ]
    content {
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.umbral
      threshold_type             = "PERCENTAGE"
      notification_type          = notification.value.tipo
      subscriber_email_addresses = var.avisos_presupuesto
    }
  }
}

# Zona del subdominio, creada por bootstrap (make bootstrap). Si no existe, el plan falla con "no matching Route 53
# Hosted Zone found": correr make bootstrap, o compartido sin dominio.
data "aws_route53_zone" "hackaton" {
  count        = var.dominio != null ? 1 : 0
  name         = var.dominio
  private_zone = false
}

output "bucket_artefactos" {
  value = module.artefactos.s3_bucket_id
}

output "bucket_artefactos_arn" {
  value = module.artefactos.s3_bucket_arn
}

output "clave_mapa_lobby" {
  value = "mapas/lobby.zip"
}

output "clave_addon_bskyblock" {
  value = "addons/BSkyBlock.jar"
}

output "zona_id" {
  value = one(data.aws_route53_zone.hackaton[*].zone_id)
}

output "zona_ns" {
  value = one(data.aws_route53_zone.hackaton[*].name_servers)
}

output "dominio" {
  value = var.dominio
}

output "repositorio_proxy" {
  description = "Repositorio de ECR de la imagen precargada del proxy (make imagen la sube)"
  value       = module.imagen_proxy.repository_url
}

output "repositorio_paper" {
  description = "Repositorio de ECR de la imagen precargada (make imagen la sube)"
  value       = module.imagen_paper.repository_url
}

# Admins de cada clúster: los de terraform.tfvars, quien aplica compartido (la organización) y los roles del panel.
output "organizadores" {
  value = sort(distinct(concat(var.organizadores, [data.aws_iam_session_context.actual.issuer_arn, aws_iam_role.panel_ejecutor.arn, aws_iam_role.panel_validador.arn])))
}

output "rol_panel_ejecutor" {
  value = aws_iam_role.panel_ejecutor.name
}

output "rol_panel_validador" {
  value = aws_iam_role.panel_validador.name
}
