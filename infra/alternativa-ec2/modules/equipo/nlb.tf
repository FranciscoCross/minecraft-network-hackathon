# Entrada: NLB TCP 25565 con security group propio (si se crea sin SG, no se le
# puede agregar después) y target group de tipo instancia con proxy protocol v2.

locals {
  puerto_juego = 25565
  puerto_tg    = coalesce(var.fallas.a3_tg_puerto, local.puerto_juego)
  # A2: en lugar de los orígenes permitidos queda solo una IP /32.
  origenes_nlb = var.fallas.a2_sg_origen != null ? [var.fallas.a2_sg_origen] : var.origenes_jugadores
}

module "nlb" {
  source  = "terraform-aws-modules/alb/aws"
  version = "10.5.1"

  name               = local.nombre
  load_balancer_type = "network"
  vpc_id             = module.vpc.vpc_id
  subnets            = module.vpc.public_subnets

  enable_deletion_protection       = false
  enable_cross_zone_load_balancing = false

  security_group_name = "${local.nombre}-nlb"
  security_group_ingress_rules = {
    for i, cidr in local.origenes_nlb : "jugadores-${i}" => {
      description = "Jugadores"
      ip_protocol = "tcp"
      from_port   = local.puerto_juego
      to_port     = local.puerto_juego
      cidr_ipv4   = cidr
    }
  }
  security_group_egress_rules = {
    vpc = {
      description = "Hacia la instancia (trafico y health check)"
      ip_protocol = "tcp"
      from_port   = 1024
      to_port     = 65535
      cidr_ipv4   = var.cidr_vpc
    }
  }

  listeners = {
    juego = {
      port     = local.puerto_juego
      protocol = "TCP"
      forward = {
        target_group_key = "proxy"
      }
    }
  }

  target_groups = {
    proxy = {
      name                 = "${local.nombre}-proxy"
      protocol             = "TCP"
      port                 = local.puerto_tg
      target_type          = "instance"
      target_id            = module.ec2.id
      proxy_protocol_v2    = true
      deregistration_delay = 30

      health_check = {
        protocol            = "TCP"
        port                = "traffic-port"
        interval            = 10
        healthy_threshold   = 2
        unhealthy_threshold = 2
      }
    }
  }

  tags = local.etiquetas
}
