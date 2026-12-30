output "tablero" {
  description = "Tablero público para el proyector"
  value       = "https://${local.host}/"
}

output "panel" {
  description = "Panel de la organización (login con MFA)"
  value       = "https://${local.host}/organizacion.html"
}

output "grupo_usuarios" {
  description = "Grupo de Cognito de los organizadores (make panel-usuario EMAIL=... agrega uno)"
  value       = aws_cognito_user_pool.panel.id
}
