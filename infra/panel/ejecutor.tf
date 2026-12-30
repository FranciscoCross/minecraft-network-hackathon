# Ejecutor: un proyecto de CodeBuild que corre infra/panel/tarea.sh (romper y reparar con fallas.sh, el mismo de la
# terminal; desplegar, verificar, credenciales y destruir con make), con el código que subió make panel
# (build/fuente.zip). Un trabajo por equipo; la API no larga otro sobre un equipo que ya tiene uno en curso
# (Terraform tomaría el mismo candado). general1.small: US$ 0,003 por minuto en sa-east-1
# (https://aws.amazon.com/codebuild/pricing/); una falla tarda de 1 a 4 minutos y desplegar un equipo, unos 25.

resource "aws_s3_object" "fuente" {
  bucket = module.bucket.s3_bucket_id
  key    = "fuente/fuente.zip"
  source = "${local.construido}/fuente.zip"
  etag   = filemd5("${local.construido}/fuente.zip")
}

resource "aws_cloudwatch_log_group" "ejecutor" {
  name              = "/aws/codebuild/mcnet-fallas"
  retention_in_days = 14
}

resource "aws_codebuild_project" "fallas" {
  name          = "mcnet-fallas"
  description   = "Siembra y repara fallas de la hackatón (infra/fallas.sh)"
  service_role  = "arn:aws:iam::${local.cuenta}:role/${local.compartido.rol_panel_ejecutor}"
  build_timeout = 60 # la API lo baja por acción (api.py: MINUTOS)
  # Un trabajo por equipo a la vez: "en todos" larga uno por equipo (hasta 10 equipos de una; la cuenta admite 60).
  concurrent_build_limit = 10

  source {
    type      = "S3"
    location  = "${module.bucket.s3_bucket_id}/${aws_s3_object.fuente.key}"
    buildspec = file("${path.module}/buildspec.yml")
  }

  artifacts {
    type = "NO_ARTIFACTS"
  }

  # Caché de los proveedores de Terraform (se bajan una vez, no en cada trabajo).
  cache {
    type     = "S3"
    location = "${module.bucket.s3_bucket_id}/cache"
  }

  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = "aws/codebuild/standard:7.0"
    type         = "LINUX_CONTAINER"

    dynamic "environment_variable" {
      for_each = {
        # Los equipos y su orden (que fija la variante de cada falla) salen de la lista de S3 (comun.sh).
        REGION            = var.region
        SIN_PERFIL        = "1" # credenciales del rol de CodeBuild
        SI                = "1" # sin confirmación: la pidió el panel
        MOSTRAR_REGISTROS = "1"
        TERRAFORM_VERSION = var.herramientas.terraform
        TERRAFORM_SHA256  = var.herramientas.terraform_sha256
        KUBECTL_VERSION   = var.herramientas.kubectl
        KUBECTL_SHA256    = var.herramientas.kubectl_sha256
        # Los pone la API en cada trabajo (environmentVariablesOverride).
        ACCION      = ""
        EQUIPO      = ""
        FALLA       = ""
        VALOR       = ""
        SOLICITANTE = ""
      }
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.ejecutor.name
    }
  }

  depends_on = [aws_iam_role_policy.ejecutor]
}

# Permisos del ejecutor: lo que toca Terraform en un equipo (romper y reparar aplican con -target; "reparar todo" es
# un apply completo). IAM solo sobre lo del proyecto (mc-*), así el rol no puede cambiar sus propios permisos ni los
# de la organización. Es un rol amplio en la cuenta de la hackatón: solo lo usa CodeBuild, y CodeBuild solo lo
# arranca el panel (Cognito con MFA) o un organizador con acceso a la cuenta.
data "aws_iam_policy_document" "ejecutor" {
  statement {
    sid = "InfraDeLosEquipos"
    actions = [
      "ec2:*", "elasticloadbalancing:*", "eks:*", "route53:*", "acm:*", "rds:*", "elasticache:*", "secretsmanager:*",
      "kms:*", "logs:*", "cloudwatch:*", "events:*", "sqs:*", "autoscaling:Describe*", "ssm:GetParameter*",
      "ecr:Describe*", "ecr:Get*", "ecr:List*", "ecr:BatchGetImage", "tag:GetResources", "sts:GetCallerIdentity",
      "servicequotas:Get*", "servicequotas:List*", # cuotas.sh antes de desplegar
    ]
    resources = ["*"]
  }
  statement {
    sid       = "LeerIAM"
    actions   = ["iam:Get*", "iam:List*", "iam:SimulatePrincipalPolicy"]
    resources = ["*"]
  }
  statement {
    sid     = "IAMDelProyecto"
    actions = ["iam:*"]
    # Con y sin ruta (la política de los participantes está en /hackaton/).
    resources = concat(flatten([
      for tipo in ["role", "policy", "user"] : ["arn:aws:iam::${local.cuenta}:${tipo}/mc-*", "arn:aws:iam::${local.cuenta}:${tipo}/*/mc-*"]
    ]), ["arn:aws:iam::${local.cuenta}:oidc-provider/*"])
  }
  statement {
    sid       = "RolesDeServicio"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["*"]
  }
  statement {
    sid     = "EstadoYArtefactos"
    actions = ["s3:*"]
    resources = [
      "arn:aws:s3:::${local.bucket_estado}", "arn:aws:s3:::${local.bucket_estado}/*",
      "arn:aws:s3:::craftech-hackaton-artefactos-${local.cuenta}", "arn:aws:s3:::craftech-hackaton-artefactos-${local.cuenta}/*",
    ]
  }
  statement {
    sid       = "FuenteYCache"
    actions   = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:GetBucketLocation", "s3:GetBucketAcl", "s3:ListBucket"]
    resources = [module.bucket.s3_bucket_arn, "${module.bucket.s3_bucket_arn}/fuente/*", "${module.bucket.s3_bucket_arn}/cache*"]
  }
}

resource "aws_iam_role_policy" "ejecutor" {
  name   = "panel"
  role   = local.compartido.rol_panel_ejecutor
  policy = data.aws_iam_policy_document.ejecutor.json
}
