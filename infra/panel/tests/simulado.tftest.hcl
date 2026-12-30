mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111", arn = "arn:aws:sts::111111111111:assumed-role/organizacion/sesion" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_cloudfront_distribution" {
    defaults = { arn = "arn:aws:cloudfront::111111111111:distribution/E000", domain_name = "d000.cloudfront.net", hosted_zone_id = "Z2FDTNDATAQYW2" }
  }
  mock_resource "aws_apigatewayv2_api" {
    defaults = { api_endpoint = "https://abc123.execute-api.sa-east-1.amazonaws.com", execution_arn = "arn:aws:execute-api:sa-east-1:111111111111:abc123" }
  }
  mock_resource "aws_cognito_user_pool" {
    defaults = { endpoint = "cognito-idp.sa-east-1.amazonaws.com/sa-east-1_prueba" }
  }
}

# Las Lambdas se empaquetan con Python en el plan (módulo lambda): en la prueba se reemplazan.
override_module {
  target  = module.lambda_api
  outputs = { lambda_function_arn = "arn:aws:lambda:sa-east-1:111111111111:function:mcnet-panel-api", lambda_function_name = "mcnet-panel-api" }
}

override_module {
  target  = module.lambda_validador
  outputs = { lambda_function_arn = "arn:aws:lambda:sa-east-1:111111111111:function:mcnet-panel-validador", lambda_function_name = "mcnet-panel-validador" }
}

variables {
  perfil_aws = "falso"
}

override_data {
  target = data.terraform_remote_state.compartido
  values = {
    outputs = {
      dominio             = "minecraft.example.com"
      zona_id             = "Z0000000000000"
      rol_panel_ejecutor  = "mcnet-panel-ejecutor"
      rol_panel_validador = "mcnet-panel-validador"
    }
  }
}

run "con_dominio" {
  command = plan

  assert {
    condition     = local.host == "panel.minecraft.example.com"
    error_message = "Con dominio, el panel va en panel.<dominio>"
  }
  assert {
    condition     = length(aws_route53_record.panel) == 2
    error_message = "Registros A y AAAA del panel hacia CloudFront"
  }
  assert {
    condition     = aws_cognito_user_pool.panel.mfa_configuration == "ON" && aws_cognito_user_pool.panel.admin_create_user_config[0].allow_admin_create_user_only
    error_message = "Cognito: MFA obligatorio y sin registro abierto"
  }
  assert {
    condition     = aws_cognito_user_pool_client.panel.generate_secret == false && aws_cognito_user_pool_client.panel.allowed_oauth_flows == toset(["code"]) && aws_cognito_user_pool_client.panel.callback_urls == toset(["https://panel.minecraft.example.com/organizacion.html"])
    error_message = "Cliente público con código (PKCE) y vuelta a organizacion.html"
  }
  assert {
    condition     = aws_scheduler_schedule.validador.state == "DISABLED" && aws_scheduler_schedule.validador.schedule_expression == "rate(1 minute)"
    error_message = "El validador nace apagado y corre cada minuto"
  }
  assert {
    condition = (
      !contains([for v in aws_codebuild_project.fallas.environment[0].environment_variable : v.name], "EQUIPOS")
      && contains([for v in aws_codebuild_project.fallas.environment[0].environment_variable : "${v.name}=${v.value}"], "SIN_PERFIL=1")
      && aws_codebuild_project.fallas.build_timeout == 60
    )
    error_message = "CodeBuild: sin lista fija de equipos (la de S3), sin perfil y hasta 60 minutos (desplegar)"
  }
  assert {
    condition = (
      strcontains(aws_codebuild_project.fallas.source[0].buildspec, "infra/panel/tarea.sh")
      && alltrue(flatten([for f in values(yamldecode(aws_codebuild_project.fallas.source[0].buildspec).phases) : [for c in f.commands : can(tostring(c))]]))
    )
    error_message = "El trabajo corre tarea.sh y cada comando del buildspec es texto (un ': ' sin comillas lo vuelve un mapa)"
  }
}

# Lo privado pide el token de Cognito; públicos, solo el tablero y el canal del cliente (que pide la firma de su enlace
# en la Lambda).
run "rutas" {
  command = plan

  assert {
    condition = (
      alltrue([for k in local.rutas_publicas : !can(local.rutas[k].authorization_type)])
      && alltrue([for k, r in local.rutas : r.authorization_type == "JWT" && r.authorizer_key == "cognito" if !contains(local.rutas_publicas, k)])
      && toset(local.rutas_publicas) == toset(["GET /api/tablero", "GET /api/canal/{equipo}", "POST /api/canal/{equipo}"])
      && length(local.rutas) == 15
    )
    error_message = "El tablero y el canal no piden login y el resto sí"
  }
}

run "sin_dominio" {
  command = plan

  override_data {
    target = data.terraform_remote_state.compartido
    values = {
      outputs = {
        dominio             = null
        zona_id             = null
        rol_panel_ejecutor  = "mcnet-panel-ejecutor"
        rol_panel_validador = "mcnet-panel-validador"
      }
    }
  }
  assert {
    condition     = local.host_propio == null && length(aws_route53_record.panel) == 0
    error_message = "Sin dominio: sin registros DNS, en el nombre de CloudFront"
  }
}
