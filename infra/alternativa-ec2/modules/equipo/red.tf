# Red del equipo: una VPC en una sola zona, subred pública (NLB y NAT) y subred
# privada (instancia y endpoints). El control fino lo hacen los security groups;
# la NACL privada dedicada existe para poder sembrar A5.

locals {
  nombre    = "mc-${var.nombre}"
  etiquetas = merge(var.etiquetas, { Equipo = var.nombre })

  # Sin estado: las respuestas a lo que la instancia pide a internet (vía NAT)
  # entran con origen en internet y puerto efímero.
  nacl_entrada = concat(
    [
      { rule_number = 100, rule_action = "allow", protocol = "tcp", from_port = 25565, to_port = 25565, cidr_block = "0.0.0.0/0" },
      { rule_number = 110, rule_action = "allow", protocol = "-1", from_port = 0, to_port = 0, cidr_block = var.cidr_vpc },
    ],
    # A5: sin esta regla, nada de lo que la instancia pide a internet recibe respuesta.
    var.fallas.a5_nacl_sin_efimeros ? [] : [
      { rule_number = 120, rule_action = "allow", protocol = "tcp", from_port = 1024, to_port = 65535, cidr_block = "0.0.0.0/0" },
    ],
  )
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.7.3"

  name            = local.nombre
  cidr            = var.cidr_vpc
  azs             = [var.zona_disponibilidad]
  public_subnets  = [cidrsubnet(var.cidr_vpc, 2, 0)]
  private_subnets = [cidrsubnet(var.cidr_vpc, 2, 1)]

  enable_nat_gateway = true
  single_nat_gateway = true
  # A5 (variante sin online-mode): la subred privada se queda sin salida a internet.
  create_private_nat_gateway_route = !var.fallas.a5_sin_ruta_nat

  private_dedicated_network_acl = true
  private_inbound_acl_rules     = local.nacl_entrada

  # Flow Logs: los REJECT de la NACL son la pista principal de A5.
  enable_flow_log                                 = true
  create_flow_log_cloudwatch_log_group            = true
  create_flow_log_cloudwatch_iam_role             = true
  flow_log_max_aggregation_interval               = 60
  flow_log_cloudwatch_log_group_retention_in_days = 7

  tags = local.etiquetas
}

# Session Manager y Secrets Manager siguen andando aunque se siembre A5, porque el
# tráfico queda dentro de la VPC. S3 por gateway, sin costo.
module "endpoints" {
  source  = "terraform-aws-modules/vpc/aws//modules/vpc-endpoints"
  version = "6.7.3"

  vpc_id                     = module.vpc.vpc_id
  create_security_group      = true
  security_group_name_prefix = "${local.nombre}-endpoints-"
  security_group_description = "HTTPS desde la VPC hacia los endpoints"
  security_group_rules = {
    ingress_https = {
      description = "HTTPS desde la VPC"
      cidr_blocks = [var.cidr_vpc]
    }
  }

  endpoints = merge(
    {
      s3 = {
        service         = "s3"
        service_type    = "Gateway"
        route_table_ids = module.vpc.private_route_table_ids
      }
    },
    {
      for s in ["ssm", "ssmmessages", "ec2messages", "secretsmanager"] : s => {
        service             = s
        private_dns_enabled = true
        subnet_ids          = module.vpc.private_subnets
      }
    },
  )

  tags = local.etiquetas
}
