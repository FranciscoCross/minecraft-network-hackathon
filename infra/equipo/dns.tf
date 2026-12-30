# play.<equipo>.<dominio> apunta al NLB y el SRV permite entrar escribiendo <equipo>.<dominio>; mapa, grafana y plan
# (si se publica), al ALB. Los balanceadores los crea Auto Mode (entrada.tf y mapa.tf): se leen por nombre.
# La falla dns-srv cambia el puerto del SRV; dns-play manda play. al ALB de la web.

locals {
  dominio = try(local.compartido.dominio, null)
}

module "dns" {
  source  = "terraform-aws-modules/route53/aws"
  version = "6.5.1"

  create      = local.dominio != null
  create_zone = false
  name        = local.dominio

  records = { for k, r in {
    play = {
      name = "play.${local.equipo}"
      type = "A"
      alias = {
        name    = var.fallas.dns_play_web ? data.aws_lb.web.dns_name : data.aws_lb.juego.dns_name
        zone_id = var.fallas.dns_play_web ? data.aws_lb.web.zone_id : data.aws_lb.juego.zone_id
      }
    }
    mapa = {
      name = "mapa.${local.equipo}"
      type = "A"
      alias = {
        name    = data.aws_lb.web.dns_name
        zone_id = data.aws_lb.web.zone_id
      }
    }
    grafana = {
      name = "grafana.${local.equipo}"
      type = "A"
      alias = {
        name    = data.aws_lb.web.dns_name
        zone_id = data.aws_lb.web.zone_id
      }
    }
    plan = {
      name = "plan.${local.equipo}"
      type = "A"
      alias = {
        name    = data.aws_lb.web.dns_name
        zone_id = data.aws_lb.web.zone_id
      }
    }
    srv = {
      name    = "_minecraft._tcp.${local.equipo}"
      type    = "SRV"
      ttl     = 60
      records = ["0 5 ${coalesce(var.fallas.dns_srv_puerto, local.puerto_juego)} play.${local.equipo}.${coalesce(local.dominio, "sin-dominio.invalid")}"] # el mapa se descarta sin dominio, pero se evalúa igual
    }
  } : k => r if local.dominio != null && (k != "plan" || local.host_plan != null) }
}
