# Validador en una Lambda: los mismos chequeos de infra/validador/validador.py (modo "lambda": boto3 y kubectl con un
# token de EKS), una vez por minuto mientras el programador esté prendido. Se prende y se apaga desde el panel (por
# defecto, apagado: fuera del evento no corre ni cobra). Una sola ejecución a la vez: si un ciclo se demora, el
# siguiente se descarta en lugar de encolarse.

module "lambda_validador" {
  source  = "terraform-aws-modules/lambda/aws"
  version = "8.9.0"

  function_name = "mcnet-panel-validador"
  description   = "Validador de la hackatón (ciclos de ~15 s, varios por invocación)"
  handler       = "validador_lambda.handler"
  runtime       = "python3.13"
  architectures = ["arm64"]
  memory_size   = 1024
  timeout       = 150

  # El rol lo crea compartido (cada clúster le da admin); acá, sus permisos (abajo).
  create_role = false
  lambda_role = "arn:aws:iam::${local.cuenta}:role/${local.compartido.rol_panel_validador}"

  # validador_lambda.py, validador.py, el cliente simulado (cliente.py, con el ping de Bedrock de verificar.sh), la
  # secuencia del juego (secuencia.py) y kubectl para arm64 (construir.sh lo baja y verifica su sha256).
  source_path = [
    { path = "${path.module}/lambda", patterns = ["!.*", "validador_lambda\\.py"] },
    { path = "${path.module}/../validador", patterns = ["!.*", "validador\\.py", "cliente\\.py", "secuencia\\.py"] },
    { path = "${path.module}/../local/pruebas", patterns = ["!.*", "bedrockping\\.py"] },
    { path = "${local.construido}/validador" },
  ]
  artifacts_dir                = "${local.construido}/paquetes"
  trigger_on_package_timestamp = false

  reserved_concurrent_executions = 1
  create_async_event_config      = true
  maximum_event_age_in_seconds   = 60
  maximum_retry_attempts         = 0

  environment_variables = {
    TABLA_ESTADO  = module.tabla.dynamodb_table_id
    BUCKET_ESTADO = local.bucket_estado
    ZONA_ID       = coalesce(try(local.compartido.zona_id, null), "")
    DOMINIO       = coalesce(local.dominio, "")
    # Login de la sonda del cliente: el protocolo de la versión de Paper (0: sin sonda de login; ver el check de abajo).
    PROTOCOLO_JAVA     = tostring(lookup(var.protocolos_java, local.version_java, 0))
    PROYECTO_CODEBUILD = aws_codebuild_project.fallas.name # la secuencia siembra la falla que sigue
    # Ciclos de ~15 s, varios por invocación (validador_lambda.py), con una ronda de sondas cada uno: un arreglo cuenta en
    # segundos. El Scheduler no baja de un minuto.
    CLIENTE_RONDAS = "1"
    # Antes de cada ciclo mira si el programador sigue prendido (Reiniciar todo espera a que se detenga). El nombre va
    # escrito: con la referencia al programador, que apunta a esta Lambda, el grafo tendría un ciclo.
    PROGRAMA_VALIDADOR = local.programa_validador
    PERIODO_S          = "13"
    KUBECTL            = "/var/task/bin/kubectl"
    HOME               = "/tmp" # kubectl guarda su caché en ~/.kube
  }

  cloudwatch_logs_retention_in_days = 7
}

data "aws_iam_policy_document" "validador" {
  statement {
    sid       = "Registros"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["arn:aws:logs:${var.region}:${local.cuenta}:log-group:/aws/lambda/mcnet-panel-validador:*"]
  }
  statement {
    sid       = "EstadoYCanales" # UpdateItem: los mensajes del cliente simulado (list_append, sin pisar respuestas)
    actions   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:UpdateItem"]
    resources = [module.tabla.dynamodb_table_arn]
  }
  statement {
    sid       = "RegistrosDeFallasYEquipos"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${local.bucket_estado}/fallas/*", "arn:aws:s3:::${local.bucket_estado}/equipos.txt"]
  }
  statement {
    sid       = "RegistrosSinArchivo"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${local.bucket_estado}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["fallas/*", "equipos.txt"]
    }
  }
  statement {
    sid       = "Programador" # antes de cada ciclo: si lo apagaron, no empieza otro (validador_lambda.py)
    actions   = ["scheduler:GetSchedule"]
    resources = [aws_scheduler_schedule.validador.arn]
  }
  statement {
    sid       = "Clusteres"
    actions   = ["eks:DescribeCluster"]
    resources = ["arn:aws:eks:${var.region}:${local.cuenta}:cluster/mc-*"]
  }
  statement {
    sid       = "Secuencia" # siembra la falla que sigue de cada equipo (secuencia.py), como el panel al romper
    actions   = ["codebuild:StartBuild", "codebuild:BatchGetBuilds", "codebuild:ListBuildsForProject"]
    resources = [aws_codebuild_project.fallas.arn]
  }
  # Los Describe de EC2 y ELB no admiten permisos por recurso.
  statement {
    sid = "RedYBalanceadores"
    actions = [
      "ec2:DescribeVpcs", "ec2:DescribeSecurityGroups", "ec2:DescribeSecurityGroupRules", "ec2:DescribeNetworkAcls", "ec2:DescribeRouteTables",
      "elasticloadbalancing:DescribeLoadBalancers", "elasticloadbalancing:DescribeTargetGroups",
      "elasticloadbalancing:DescribeTargetGroupAttributes",
    ]
    resources = ["*"]
  }
  dynamic "statement" {
    for_each = try(local.compartido.zona_id, null) != null ? [1] : []
    content {
      sid       = "SRV"
      actions   = ["route53:ListResourceRecordSets"]
      resources = ["arn:aws:route53:::hostedzone/${local.compartido.zona_id}"]
    }
  }
}

resource "aws_iam_role_policy" "validador" {
  name   = "panel"
  role   = local.compartido.rol_panel_validador
  policy = data.aws_iam_policy_document.validador.json
}

check "protocolo_java" {
  assert {
    condition     = contains(keys(var.protocolos_java), local.version_java)
    error_message = "Sin protocolo para Minecraft ${local.version_java} en var.protocolos_java: el cliente simulado no va a probar el login (sg-db no le llega al equipo)."
  }
}

# Programador: invoca al validador cada minuto (el mínimo del Scheduler; cada invocación corre varios ciclos). Nace
# apagado y Terraform no toca su estado (lo maneja el panel).
locals {
  programa_validador = "mcnet-panel-validador"
}

resource "aws_scheduler_schedule" "validador" {
  name                = local.programa_validador
  description         = "Un ciclo del validador por minuto (se prende desde el panel durante el evento)"
  schedule_expression = "rate(1 minute)"
  state               = "DISABLED"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = module.lambda_validador.lambda_function_arn
    role_arn = aws_iam_role.programador.arn
    retry_policy {
      maximum_event_age_in_seconds = 60
      maximum_retry_attempts       = 0
    }
  }

  lifecycle {
    ignore_changes = [state]
  }
}

resource "aws_iam_role" "programador" {
  name = "mcnet-panel-programador"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = local.cuenta } }
    }]
  })
}

resource "aws_iam_role_policy" "programador" {
  name = "invocar-validador"
  role = aws_iam_role.programador.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "lambda:InvokeFunction", Resource = module.lambda_validador.lambda_function_arn }]
  })
}
