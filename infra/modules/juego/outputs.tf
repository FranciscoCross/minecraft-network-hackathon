output "namespace" {
  value = local.ns
}

output "servicio_proxy" {
  description = "Service del proxy (para el TargetGroupBinding en EKS)"
  value       = local.servicio_proxy
}

output "servicio_plan" {
  description = "Service de la web de Plan (<servidor>-plan, puerto 8804) o null si ningún servidor declara el puerto plan"
  value       = try([for k, web in local.plan_web : "${k}-plan" if web][0], null)
}
