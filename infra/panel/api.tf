# API del panel: una Lambda (lambda/api.py) detrás de API Gateway HTTP. Todo pide el token de Cognito (autorizador
# JWT), salvo GET /api/tablero, que es lo que muestra el proyector (puntos por equipo, sin nombres de fallas), y el
# canal del cliente de cada equipo (/api/canal/{equipo}), que pide la firma de su enlace (canal.tf).

locals {
  rutas_privadas = [
    "GET /api/estado", "POST /api/equipos", "GET /api/equipos/{equipo}/credenciales", "GET /api/equipos/{equipo}/grafana",
    "GET /api/equipos/{equipo}/info", "POST /api/acciones",
    "GET /api/trabajos/{id}", "POST /api/validador", "POST /api/estado/reiniciar", "POST /api/secuencia", "POST /api/equipos/{equipo}/penalidad",
    "GET /api/equipos/{equipo}/canal", "POST /api/equipos/{equipo}/canal",
  ]
  rutas_publicas = ["GET /api/tablero", "GET /api/canal/{equipo}", "POST /api/canal/{equipo}"]
  integracion    = { uri = module.lambda_api.lambda_function_arn, payload_format_version = "2.0" }
  rutas = merge(
    { for r in local.rutas_publicas : r => { integration = local.integracion } },
    { for r in local.rutas_privadas : r => { authorization_type = "JWT", authorizer_key = "cognito", integration = local.integracion } }
  )
}

module "lambda_api" {
  source  = "terraform-aws-modules/lambda/aws"
  version = "8.9.0"

  function_name = "mcnet-panel-api"
  description   = "API del panel de la hackatón"
  handler       = "api.handler"
  runtime       = "python3.13"
  architectures = ["arm64"]
  memory_size   = 256
  timeout       = 25 # el detalle de un equipo hace pings y pedidos HTTP en paralelo (hasta 5 s cada uno)

  # api.py, el validador (catálogo y puntos), el cliente simulado (títulos y mensajes), los pings de Java y Bedrock
  # (los de verificar.sh) y el catálogo de fallas.sh (construir.sh).
  source_path = [
    { path = "${path.module}/lambda", patterns = ["!.*", "api\\.py"] },
    { path = "${path.module}/../validador", patterns = ["!.*", "validador\\.py", "cliente\\.py", "secuencia\\.py"] },
    { path = "${path.module}/../local/pruebas", patterns = ["!.*", "mcping\\.py", "bedrockping\\.py"] },
    { path = "${local.construido}/api" },
  ]
  artifacts_dir                = "${local.construido}/paquetes"
  trigger_on_package_timestamp = false

  environment_variables = {
    TABLA_ESTADO       = module.tabla.dynamodb_table_id
    BUCKET_ESTADO      = local.bucket_estado
    PROYECTO_CODEBUILD = aws_codebuild_project.fallas.name
    GRUPO_LOGS         = aws_cloudwatch_log_group.ejecutor.name
    PROGRAMA_VALIDADOR = aws_scheduler_schedule.validador.name
    DOMINIO            = coalesce(local.dominio, "")
    ZONA_ID            = coalesce(try(local.compartido.zona_id, null), "")
    CLAVE_CANAL        = module.clave_canal.key_arn
  }

  cloudwatch_logs_retention_in_days = 7

  attach_policy_json = true
  policy_json        = data.aws_iam_policy_document.api.json

  create_current_version_allowed_triggers = false
  allowed_triggers = {
    apigateway = {
      service    = "apigateway"
      source_arn = "${module.api.api_execution_arn}/*/*"
    }
  }
}

data "aws_iam_policy_document" "api" {
  statement {
    sid       = "EstadoDelValidadorYCanales" # canales: las respuestas de los equipos y lo que escribe la organización
    actions   = ["dynamodb:GetItem", "dynamodb:BatchGetItem", "dynamodb:UpdateItem", "dynamodb:DeleteItem"]
    resources = [module.tabla.dynamodb_table_arn]
  }
  statement {
    sid       = "FirmaDeLosEnlacesDelCanal"
    actions   = ["kms:GenerateMac"]
    resources = [module.clave_canal.key_arn]
  }
  statement {
    sid       = "RegistroDeFallas"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${local.bucket_estado}/fallas/*"]
  }
  statement {
    sid       = "ListaDeEquipos" # la escribe el alta; la baja la hace el trabajo de destruir
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["arn:aws:s3:::${local.bucket_estado}/equipos.txt"]
  }
  statement {
    sid       = "RegistrosSinArchivo" # para que lo que falta dé NoSuchKey y no AccessDenied
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${local.bucket_estado}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["fallas/*", "equipos.txt"]
    }
  }
  statement {
    sid       = "EstadoDeLosClusteres"
    actions   = ["eks:DescribeCluster"]
    resources = ["arn:aws:eks:${var.region}:${local.cuenta}:cluster/mc-*"]
  }
  statement {
    sid     = "ContrasenasDeConsolaYGrafana" # el panel las muestra a organizadores (con MFA)
    actions = ["secretsmanager:GetSecretValue"]
    resources = [
      "arn:aws:secretsmanager:${var.region}:${local.cuenta}:secret:mcnet/*/consola-*",
      "arn:aws:secretsmanager:${var.region}:${local.cuenta}:secret:mcnet/*/grafana-*",
    ]
  }
  statement {
    sid       = "DetalleDeLosEquipos" # balanceadores, base y Valkey: los Describe no admiten permisos por recurso
    actions   = ["elasticloadbalancing:DescribeLoadBalancers", "elasticache:DescribeServerlessCaches", "rds:DescribeDBInstances"]
    resources = ["*"]
  }
  dynamic "statement" {
    for_each = try(local.compartido.zona_id, null) != null ? [1] : []
    content {
      sid       = "RegistrosDNS"
      actions   = ["route53:ListResourceRecordSets"]
      resources = ["arn:aws:route53:::hostedzone/${local.compartido.zona_id}"]
    }
  }
  statement {
    sid       = "Trabajos"
    actions   = ["codebuild:StartBuild", "codebuild:BatchGetBuilds", "codebuild:ListBuildsForProject"]
    resources = [aws_codebuild_project.fallas.arn]
  }
  statement {
    sid       = "RegistrosDeTrabajos"
    actions   = ["logs:GetLogEvents"]
    resources = ["${aws_cloudwatch_log_group.ejecutor.arn}:*"]
  }
  statement {
    sid       = "PrenderElValidador"
    actions   = ["scheduler:GetSchedule", "scheduler:UpdateSchedule"]
    resources = [aws_scheduler_schedule.validador.arn]
  }
  statement {
    sid       = "PasarRolDelProgramador"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.programador.arn]
  }
}

module "api" {
  source  = "terraform-aws-modules/apigateway-v2/aws"
  version = "6.1.1"

  name          = "mcnet-panel"
  description   = "API del panel de la hackatón (detrás de CloudFront)"
  protocol_type = "HTTP"

  create_domain_name    = false # se entra por CloudFront
  create_domain_records = false
  create_certificate    = false

  authorizers = {
    cognito = {
      authorizer_type  = "JWT"
      identity_sources = ["$request.header.Authorization"]
      name             = "cognito"
      jwt_configuration = {
        audience = [aws_cognito_user_pool_client.panel.id]
        issuer   = "https://${aws_cognito_user_pool.panel.endpoint}"
      }
    }
  }

  routes = local.rutas

  # Freno ante un bucle del panel o un abuso del tablero público.
  stage_default_route_settings = {
    throttling_rate_limit  = 20
    throttling_burst_limit = 40
  }
}
