# Login del panel: un grupo de usuarios de Cognito solo para organizadores, con MFA obligatorio (app de
# autenticación, TOTP; sin SMS). Nadie se registra solo: los usuarios los crea la organización con make panel-usuario,
# y Cognito les manda una contraseña temporal por correo. El panel usa el login administrado de Cognito (código con
# PKCE, sin secreto: es una página estática). Plan Essentials, sin costo hasta 10.000 usuarios activos por mes:
# https://aws.amazon.com/cognito/pricing/
# Sin módulo: terraform-aws-modules no tiene uno de Cognito y son tres recursos.

resource "aws_cognito_user_pool" "panel" {
  name                     = "mcnet-panel"
  username_attributes      = ["email"]
  auto_verified_attributes = ["email"]
  deletion_protection      = "INACTIVE" # se destruye con make panel-destruir

  mfa_configuration = "ON"
  software_token_mfa_configuration {
    enabled = true
  }

  password_policy {
    minimum_length                   = 12
    require_lowercase                = true
    require_uppercase                = true
    require_numbers                  = true
    require_symbols                  = false
    temporary_password_validity_days = 3
  }

  admin_create_user_config {
    allow_admin_create_user_only = true
    invite_message_template {
      email_subject = "Panel de la hackatón: tu usuario"
      email_message = "Tu usuario del panel de la hackatón es {username} y la contraseña temporal, {####}. Al entrar te pide una nueva y que configures una app de autenticación (MFA). Panel: https://${local.host}/organizacion.html"
      sms_message   = "Usuario {username}, contraseña temporal {####}"
    }
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }
}

resource "aws_cognito_user_pool_domain" "panel" {
  domain       = "mcnet-panel-${local.cuenta}"
  user_pool_id = aws_cognito_user_pool.panel.id
}

resource "aws_cognito_user_pool_client" "panel" {
  name         = "panel"
  user_pool_id = aws_cognito_user_pool.panel.id

  generate_secret                      = false
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["openid", "email"]
  supported_identity_providers         = ["COGNITO"]
  callback_urls                        = ["https://${local.host}/organizacion.html"]
  logout_urls                          = ["https://${local.host}/organizacion.html"]
  explicit_auth_flows                  = ["ALLOW_USER_SRP_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]
  prevent_user_existence_errors        = "ENABLED"

  # Una sesión dura lo que el evento: el token, 1 hora; la renovación, 12.
  id_token_validity      = 60
  access_token_validity  = 60
  refresh_token_validity = 12
  token_validity_units {
    id_token      = "minutes"
    access_token  = "minutes"
    refresh_token = "hours"
  }
}
