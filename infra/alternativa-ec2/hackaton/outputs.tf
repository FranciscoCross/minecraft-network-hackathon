output "equipos" {
  value = {
    for k, m in module.equipo : k => {
      instancia       = m.instancia_id
      direccion_juego = var.dominio == null ? "${m.nlb_dns}:25565" : "${k}.${var.dominio}"
      nlb             = m.nlb_dns
    }
  }
}

output "zona_ns" {
  description = "Servidores de nombres para delegar el subdominio"
  value       = var.dominio == null ? null : module.dns.name_servers
}

output "bucket_artefactos" {
  value = module.artefactos.s3_bucket_id
}
