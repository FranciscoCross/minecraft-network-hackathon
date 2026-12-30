output "cluster" {
  value = module.eks.cluster_name
}

output "kubeconfig" {
  description = "Comando para configurar kubectl"
  value       = trimspace("aws eks update-kubeconfig --name ${module.eks.cluster_name} --region ${var.region} ${join(" ", local.perfil_cli)}")
}

output "direccion_juego" {
  description = "Lo que se escribe en el cliente de Minecraft"
  value       = local.dominio == null ? "${data.aws_lb.juego.dns_name}:25565" : "${local.equipo}.${local.dominio}"
}

output "grafana" {
  description = "Grafana: visor sin contraseña; admin con el usuario admin y la contraseña del secreto grafana-admin (namespace monitoreo)"
  value       = local.host_grafana != null ? "https://${local.host_grafana}" : "kubectl -n monitoreo port-forward svc/kube-prometheus-stack-grafana 3000:80 (http://localhost:3000)"
}

output "plan" {
  description = "Plan (estadísticas de jugadores y servidores): por el ALB solo desde var.cidrs_admin; si no, por port-forward"
  value       = local.host_plan != null ? "https://${local.host_plan}" : "kubectl -n juego port-forward svc/${coalesce(module.juego.servicio_plan, "lobby-plan")} 8804 (http://localhost:8804)"
}

output "direccion_bedrock" {
  description = "Para jugadores de Bedrock (celular, consola): servidor y puerto UDP"
  value       = "${local.dominio == null ? data.aws_lb.juego.dns_name : "play.${local.equipo}.${local.dominio}"} puerto ${local.puerto_bedrock}"
}

output "mapa" {
  description = "Mapa web del survival"
  value       = local.host_mapa != null ? "https://${local.host_mapa}" : "http://${data.aws_lb.web.dns_name}"
}

output "usuario_participantes" {
  description = "Usuario de consola del equipo; la contraseña la genera make credenciales"
  value       = aws_iam_user.participantes.name
}

output "consola" {
  value = "https://${local.cuenta}.signin.aws.amazon.com/console"
}

output "mariadb" {
  description = "Base de LuckPerms (RDS for MariaDB, solo TLS): dirección y puerto"
  value       = "${module.mariadb.db_instance_address}:${module.mariadb.db_instance_port}"
}

output "valkey" {
  description = "Mensajes de TAB y estado de Maintenance entre las réplicas del proxy (ElastiCache Serverless for Valkey, solo TLS): dirección y puerto"
  value       = "${module.valkey.serverless_cache_endpoint[0].address}:${module.valkey.serverless_cache_endpoint[0].port}"
}
