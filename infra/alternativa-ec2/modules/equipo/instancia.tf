# Instancia del equipo: Ubuntu 24.04 en la subred privada, sin IP pública ni SSH.
# Se entra por Session Manager. cloud-init instala Docker y un script de despliegue
# que baja el stack y el entorno del equipo desde S3 y los secretos desde Secrets Manager.
# Nada de lo que queda en la instancia menciona la hackatón ni las fallas.

locals {
  clave_entorno = "equipos/${var.nombre}/mcnet.env"

  # Entorno del stack (stack/.env.example documenta cada variable).
  entorno = {
    MC_ONLINE_MODE          = tostring(var.online_mode)
    PROXY_HAPROXY_PROTOCOL  = tostring(!var.fallas.a4_sin_haproxy)
    PROXY_LOBBY_HOST        = coalesce(var.fallas.b1_lobby_host, "lobby")
    MINIJUEGO_RED           = var.fallas.b3_minijuego_aislado ? "aux" : "juego"
    SURVIVAL_MEMORIA_LIMITE = coalesce(var.fallas.b4_survival_mem_limite, "3072m")
    PROM_MINIJUEGO_PUERTO   = tostring(coalesce(var.fallas.c2_puerto_metricas_mj, 9940))
  }
}

module "ec2" {
  source  = "terraform-aws-modules/ec2-instance/aws"
  version = "6.4.1"

  name               = local.nombre
  instance_type      = var.tipo_instancia
  ami_ssm_parameter  = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
  ignore_ami_changes = true
  subnet_id          = module.vpc.private_subnets[0]

  # El puerto del juego queda siempre abierto desde el NLB, así A3 se puede arreglar
  # volviendo a registrar el destino en 25565.
  security_group_name   = "${local.nombre}-instancia"
  security_group_vpc_id = module.vpc.vpc_id
  security_group_ingress_rules = {
    for p in distinct([local.puerto_juego, local.puerto_tg]) : "nlb-${p}" => {
      description                  = "Desde el NLB"
      ip_protocol                  = "tcp"
      from_port                    = p
      to_port                      = p
      referenced_security_group_id = module.nlb.security_group_id
    }
  }
  security_group_egress_rules = {
    todo = {
      description = "Salida a internet por NAT"
      ip_protocol = "-1"
      cidr_ipv4   = "0.0.0.0/0"
    }
  }

  create_iam_instance_profile = true
  iam_role_name               = "${local.nombre}-instancia"
  iam_role_policies = {
    ssm   = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
    stack = module.politica_instancia.arn
  }

  user_data = templatefile("${path.module}/plantillas/cloud-init.yaml.tftpl", {
    bucket        = var.artefactos.bucket
    clave_paquete = var.artefactos.clave
    clave_entorno = local.clave_entorno
    secreto_arn   = module.secreto.secret_arn
    region        = data.aws_region.actual.region
    despliegue    = file("${path.module}/plantillas/mcnet-deploy.sh")
  })
  # Cambios del stack o de las fallas se aplican con el documento SSM, no recreando la instancia.
  user_data_replace_on_change = false

  root_block_device = {
    type      = "gp3"
    size      = 40
    encrypted = true
  }

  tags = local.etiquetas

  # La instancia necesita salida a internet y el entorno listo en el primer arranque.
  depends_on = [module.vpc, module.endpoints, module.entorno, module.secreto]
}

module "politica_instancia" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-policy"
  version = "6.8.2"

  name        = "${local.nombre}-instancia"
  description = "Lectura del stack, del entorno y del secreto del equipo"
  policy      = data.aws_iam_policy_document.instancia.json
  tags        = local.etiquetas
}

data "aws_iam_policy_document" "instancia" {
  statement {
    sid     = "Paquete"
    actions = ["s3:GetObject"]
    resources = [
      "${var.artefactos.bucket_arn}/${var.artefactos.clave}",
      "${var.artefactos.bucket_arn}/${local.clave_entorno}",
    ]
  }
  statement {
    sid       = "Secretos"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [module.secreto.secret_arn]
  }
}

resource "random_password" "secreto" {
  for_each = toset(["forwarding", "forwarding_alt", "rcon", "rcon_alt", "grafana"])
  length   = 32
  special  = false
}

module "secreto" {
  source  = "terraform-aws-modules/secrets-manager/aws"
  version = "2.1.1"

  name                    = "mcnet/${var.nombre}"
  description             = "Secretos del stack del equipo"
  recovery_window_in_days = 0
  secret_string = jsonencode({
    FORWARDING_SECRET = random_password.secreto["forwarding"].result
    # B2: Paper recibe otro secreto que Velocity.
    PAPER_FORWARDING_SECRET = random_password.secreto[var.fallas.b2_secreto_distinto ? "forwarding_alt" : "forwarding"].result
    RCON_PASSWORD           = random_password.secreto["rcon"].result
    # C1: mc-backup recibe otra contraseña de RCON que el survival.
    BACKUP_RCON_PASSWORD   = random_password.secreto[var.fallas.c1_rcon_backup_distinto ? "rcon_alt" : "rcon"].result
    GRAFANA_ADMIN_PASSWORD = random_password.secreto["grafana"].result
  })

  tags = local.etiquetas
}

module "entorno" {
  source  = "terraform-aws-modules/s3-bucket/aws//modules/object"
  version = "5.16.1"

  bucket       = var.artefactos.bucket
  key          = local.clave_entorno
  content      = join("\n", [for k, v in local.entorno : "${k}=${v}"])
  content_type = "text/plain"
  tags         = local.etiquetas
}

data "aws_region" "actual" {}
