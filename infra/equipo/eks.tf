# Clúster del equipo en EKS Auto Mode: AWS opera los nodos (Karpenter integrado), la red de los pods
# (VPC CNI), CoreDNS, kube-proxy, el driver de EBS, Pod Identity y el registro de pods en los balanceadores.
# No hay add-ons, Karpenter ni AWS Load Balancer Controller que instalar o actualizar.
# https://docs.aws.amazon.com/eks/latest/userguide/automode.html
# Los nodos salen de dos NodePools propios (plataforma.tf): "sistema" y "juego", un nodo por servidor.

locals {
  auto_mode = {
    enabled    = true
    node_pools = ["system"]
  }
  logs_plano_control = ["audit"]
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.26.0"

  name               = local.nombre
  kubernetes_version = var.kubernetes_version
  # Al terminar el soporte estándar, actualizar en vez de pasar a soporte extendido (cuesta más por hora).
  upgrade_policy = { support_type = "STANDARD" }

  # Logs del plano de control en CloudWatch (US$ 0,50 por GB ingerido): solo auditoría, que registra quién
  # cambió qué en Kubernetes (CloudTrail no lo ve). api y authenticator no los mira nadie.
  enabled_log_types                      = local.logs_plano_control
  cloudwatch_log_group_retention_in_days = 7

  endpoint_public_access                   = true
  endpoint_public_access_cidrs             = var.cidrs_api
  enable_cluster_creator_admin_permissions = false             # quien aplica va en access_entries (acceso.tf)
  access_entries                           = local.accesos_eks # acceso.tf
  # Administradores de la clave KMS de los secretos: los organizadores menos el validador, que solo lee. Sin esto
  # el módulo pone a quien aplica, y la política de la clave cambiaba cada vez que aplicaba otro (el panel o una
  # persona).
  kms_key_administrators = [for arn in local.organizadores : arn if !endswith(arn, ":role/${try(local.compartido.rol_panel_validador, "-")}")]

  # El pool integrado "system" (solo pods que toleran CriticalAddonsOnly; no crea nodos si no hay) hace que
  # EKS cree el rol de los nodos y su access entry, que usa también el NodeClass propio. Sin
  # "general-purpose": todo va a los NodePools de plataforma.tf. Con enable_auto_mode_custom_tags (por defecto
  # en el módulo) el rol del clúster puede poner la etiqueta Equipo en nodos y discos.
  compute_config = local.auto_mode

  vpc_id                   = module.vpc.vpc_id
  subnet_ids               = module.vpc.private_subnets
  control_plane_subnet_ids = module.vpc.intra_subnets

  # Sin SG propio para los nodos: usan solo el SG del clúster que crea EKS (plataforma.tf). Auto Mode abre ahí el
  # tráfico desde el NLB y el ALB que crea (entrada.tf, mapa.tf); con un segundo SG etiquetado
  # kubernetes.io/cluster/<clúster> (el del módulo lo está siempre) no lo abría (prueba del 13/10/2026).
  create_node_security_group = false
}

# Lectura del mapa del lobby y del addon de skyblock desde el bucket de artefactos.
module "pod_identity_artefactos" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "2.9.0"

  name = "${local.nombre}-artefactos"

  attach_custom_policy    = true
  source_policy_documents = [data.aws_iam_policy_document.artefactos.json]

  associations = {
    for s in ["lobby", "skyblock"] : s => {
      cluster_name    = module.eks.cluster_name
      namespace       = "juego"
      service_account = s
    }
  }
}

data "aws_iam_policy_document" "artefactos" {
  statement {
    actions = ["s3:GetObject"]
    resources = [
      "${local.compartido.bucket_artefactos_arn}/${local.compartido.clave_mapa_lobby}",
      "${local.compartido.bucket_artefactos_arn}/${local.compartido.clave_addon_bskyblock}",
    ]
  }
}

# Respaldos del survival fuera del clúster: mc-backup (rclone) sube al bucket de artefactos, bajo respaldos/<equipo>/.
# El bucket es de la organización: los equipos no leen S3. Antes iban a un volumen del mismo clúster, que se borra con él.
module "pod_identity_respaldos" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "2.9.0"

  name = "${local.nombre}-respaldos"

  attach_custom_policy    = true
  source_policy_documents = [data.aws_iam_policy_document.respaldos.json]

  associations = {
    survival = {
      cluster_name    = module.eks.cluster_name
      namespace       = "juego"
      service_account = "survival"
    }
  }
}

data "aws_iam_policy_document" "respaldos" {
  statement {
    actions   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
    resources = ["${local.compartido.bucket_artefactos_arn}/respaldos/${local.equipo}/*"]
  }
  statement {
    actions   = ["s3:ListBucket"]
    resources = [local.compartido.bucket_artefactos_arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["respaldos/${local.equipo}/*"]
    }
  }
}

data "terraform_remote_state" "compartido" {
  backend = "s3"
  config = {
    bucket  = local.bucket_estado
    key     = "compartido/terraform.tfstate"
    region  = var.region_estado
    profile = local.perfil
  }
}

locals {
  compartido = data.terraform_remote_state.compartido.outputs
}
