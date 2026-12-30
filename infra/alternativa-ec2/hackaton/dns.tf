# Zona del subdominio de la hackatón. Quien administre el dominio padre tiene que
# delegarla con los NS del output zona_ns. Por equipo: play.<equipo>.<dominio>
# apunta al NLB y el SRV permite entrar escribiendo solo <equipo>.<dominio>.
# A1 cambia el puerto del SRV.

module "dns" {
  source  = "terraform-aws-modules/route53/aws"
  version = "6.5.1"

  create = var.dominio != null
  name   = var.dominio

  records = merge(
    {
      for k, m in module.equipo : "play-${k}" => {
        name = "play.${k}"
        type = "A"
        alias = {
          name    = m.nlb_dns
          zone_id = m.nlb_zone_id
        }
      }
    },
    {
      for k, e in var.equipos : "srv-${k}" => {
        name    = "_minecraft._tcp.${k}"
        type    = "SRV"
        ttl     = 60
        records = ["0 5 ${coalesce(e.fallas.a1_srv_puerto, 25565)} play.${k}.${var.dominio}"]
      }
    },
  )
}
