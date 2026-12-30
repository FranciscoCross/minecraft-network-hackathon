# Red del equipo: dos zonas, subredes públicas (NLB y NAT), privadas (nodos y pods, con S3 por endpoint),
# intra (plano de control) y de datos (RDS y ElastiCache). La NACL privada dedicada existe para sembrar nacl-udp.

locals {
  equipo = terraform.workspace
  nombre = "mc-${local.equipo}"
  azs    = ["${var.region}a", "${var.region}b"]

  # Sin estado: las respuestas a lo que los nodos piden a internet (vía NAT)
  # entran con origen en internet y puerto efímero.
  nacl_entrada = concat(
    [
      { rule_number = 100, rule_action = "allow", protocol = "tcp", from_port = 25565, to_port = 25565, cidr_block = "0.0.0.0/0" },
      # Bedrock: el NLB conserva la IP del jugador en UDP, así que entra con origen en internet.
      { rule_number = 105, rule_action = "allow", protocol = "udp", from_port = 19132, to_port = 19132, cidr_block = "0.0.0.0/0" },
      { rule_number = 110, rule_action = "allow", protocol = "-1", from_port = 0, to_port = 0, cidr_block = var.cidr_vpc },
      { rule_number = 120, rule_action = "allow", protocol = "tcp", from_port = 1024, to_port = 65535, cidr_block = "0.0.0.0/0" },
      { rule_number = 130, rule_action = "allow", protocol = "udp", from_port = 1024, to_port = 65535, cidr_block = "0.0.0.0/0" },
    ],
    # Falla nacl-udp: un DENY de UDP 19132 con número menor que las reglas que lo permiten (105 y 130). La NACL evalúa
    # en orden y gana la primera que coincide: Bedrock no entra y Java (TCP) sigue. Va al final de la lista (el
    # orden de la lista no es el de la NACL): el módulo crea las reglas por posición, y así sembrarla no reemplaza las demás.
    var.fallas.nacl_udp_bloqueado ? [
      { rule_number = 102, rule_action = "deny", protocol = "udp", from_port = 19132, to_port = 19132, cidr_block = "0.0.0.0/0" },
    ] : [],
  )
}

# El nombre del equipo (workspace) termina en nombres de AWS con límite: "mc-<equipo>-bedrock" (target
# group) no puede pasar de 32 caracteres, y DNS y Kubernetes piden minúsculas, números y guiones.
resource "terraform_data" "nombre_equipo" {
  lifecycle {
    precondition {
      condition     = can(regex("^[a-z][a-z0-9-]{0,19}$", local.equipo)) && local.equipo != "default"
      error_message = "El workspace (nombre del equipo) tiene que ser de 1 a 20 caracteres: minúsculas, números y guiones, empezando con letra, y no \"default\"."
    }
  }
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.7.3"

  name            = local.nombre
  cidr            = var.cidr_vpc
  azs             = local.azs
  private_subnets = [for k, _ in local.azs : cidrsubnet(var.cidr_vpc, 4, k)]
  public_subnets  = [for k, _ in local.azs : cidrsubnet(var.cidr_vpc, 8, k + 48)]
  intra_subnets   = [for k, _ in local.azs : cidrsubnet(var.cidr_vpc, 8, k + 52)]
  # Las intra (sin ninguna salida a internet) son de las interfaces del plano de control de EKS (eks.tf): el nombre lo
  # dice en la consola (mc-<equipo>-plano-control-eks, en lugar de mc-<equipo>-intra).
  intra_subnet_suffix = "plano-control-eks"
  # Datos (RDS y ElastiCache, datos.tf): tabla de rutas propia sin internet ni NAT. ruta-nat no las toca.
  database_subnets                   = [for k, _ in local.azs : cidrsubnet(var.cidr_vpc, 8, k + 56)]
  create_database_subnet_group       = true
  create_database_subnet_route_table = true

  enable_nat_gateway               = true
  single_nat_gateway               = true
  create_private_nat_gateway_route = !var.fallas.a5_sin_ruta_nat

  private_dedicated_network_acl = true
  private_inbound_acl_rules     = local.nacl_entrada

  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }
  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = 1
    "karpenter.sh/discovery"          = local.nombre
  }

  # Flow Logs: los REJECT de la NACL son la pista principal de nacl-udp.
  enable_flow_log                                 = true
  create_flow_log_cloudwatch_log_group            = true
  create_flow_log_cloudwatch_iam_role             = true
  flow_log_max_aggregation_interval               = 60
  flow_log_cloudwatch_log_group_retention_in_days = 7
  # Con prefijo mc-<equipo> como el resto de lo de IAM: residuos.sh revisa solo esos nombres (la cuenta tiene cientos).
  vpc_flow_log_iam_role_name   = "${local.nombre}-flow-logs"
  vpc_flow_log_iam_policy_name = "${local.nombre}-flow-logs"
}

# S3 por un endpoint de gateway, sin costo: ECR guarda las capas de las imágenes en S3, así que lo que bajan los
# nodos (la imagen de Paper, ~1 GB por nodo de juego) no pasa por el NAT, que cobra por GB. Con A5-ruta, S3
# sigue respondiendo: la ruta del endpoint (lista de prefijos) no depende de la del NAT. La NACL sí lo afecta.
# https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html#ecr-setting-up-s3-gateway
# https://docs.aws.amazon.com/vpc/latest/privatelink/gateway-endpoints.html
module "endpoints" {
  source  = "terraform-aws-modules/vpc/aws//modules/vpc-endpoints"
  version = "6.7.3"

  vpc_id = module.vpc.vpc_id
  endpoints = {
    s3 = {
      service         = "s3"
      service_type    = "Gateway"
      route_table_ids = module.vpc.private_route_table_ids
      tags            = { Name = "${local.nombre}-s3" }
    }
  }
}
