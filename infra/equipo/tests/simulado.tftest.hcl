mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111", arn = "arn:aws:sts::111111111111:assumed-role/admin/yo" }
  }
  mock_data "aws_iam_session_context" {
    defaults = { issuer_arn = "arn:aws:iam::111111111111:role/admin" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws", dns_suffix = "amazonaws.com", id = "aws" }
  }
  mock_data "aws_region" {
    defaults = { name = "sa-east-1", region = "sa-east-1", id = "sa-east-1" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}", minified_json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  # La contraseña que genera RDS (datos.tf): un JSON con username y password.
  mock_data "aws_secretsmanager_secret_version" {
    defaults = { secret_string = "{\"username\":\"mcnet\",\"password\":\"falsa\"}" }
  }
}
mock_provider "helm" {}
mock_provider "random" {}

variables {
  perfil_aws = "falso"
}

override_data {
  target = data.terraform_remote_state.compartido
  values = {
    outputs = {
      bucket_artefactos     = "artefactos"
      bucket_artefactos_arn = "arn:aws:s3:::artefactos"
      clave_mapa_lobby      = "lobby.zip"
      clave_addon_bskyblock = "bskyblock.jar"
      zona_id               = "Z0000000000000"
      dominio               = "hackaton.ejemplo.com"
      repositorio_paper     = "111111111111.dkr.ecr.sa-east-1.amazonaws.com/paper"
      repositorio_proxy     = "111111111111.dkr.ecr.sa-east-1.amazonaws.com/proxy"
      organizadores         = ["arn:aws:iam::111111111111:role/admin", "arn:aws:iam::111111111111:role/otra"]
    }
  }
}

run "sano_plan" {
  command = plan
}

run "accesos" {
  command = plan
  assert {
    condition = (
      length(local.accesos_eks) == 3 && contains(keys(local.accesos_eks), "participantes")
      && sort([for k, v in local.accesos_eks : v.principal_arn if k != "participantes"]) == tolist(["arn:aws:iam::111111111111:role/admin", "arn:aws:iam::111111111111:role/otra"])
      && alltrue([for k in keys(local.accesos_eks) : k == "participantes" || startswith(k, "admin-")])
    )
    error_message = "Se esperaban 3 access entries: las dos organizadoras (quien aplica, una sola vez) y participantes, con clave por ARN"
  }
}

run "todas_las_fallas" {
  command = plan
  variables {
    fallas = {
      dns_play_web         = true
      dns_srv_puerto       = 25566
      sg_nlb_origen        = "192.0.2.10/32"
      nacl_udp_bloqueado   = true
      a5_sin_ruta_nat      = true
      grafana_host         = "grafna"
      sg_db_puerto       = 3307
      http_mapa_puerto     = 8101
    }
  }
}

run "fallas_aplicadas" {
  command = plan
  variables {
    fallas = { sg_nlb_origen = "192.0.2.10/32", nacl_udp_bloqueado = true, a5_sin_ruta_nat = true, dns_srv_puerto = 25566, dns_play_web = true }
  }
  assert {
    condition     = length(local.origenes_nlb) == 1 && local.origenes_nlb[0] == "192.0.2.10/32"
    error_message = "sg-nlb no cambia el origen"
  }
  assert {
    condition     = length(local.fallas_aws) == 7 && !contains(local.fallas_aws, "http_mapa_puerto")
    error_message = "Solo las claves de AWS quedan fuera del módulo del juego"
  }
  assert {
    condition = (
      length(local.nacl_entrada) == 6
      && local.nacl_entrada[5] == { rule_number = 102, rule_action = "deny", protocol = "udp", from_port = 19132, to_port = 19132, cidr_block = "0.0.0.0/0" }
      && [for r in slice(local.nacl_entrada, 0, 5) : r.rule_number] == [100, 105, 110, 120, 130]
    )
    error_message = "nacl-udp: el DENY de UDP 19132 va al final de la lista, con número menor que 105, y las demás reglas quedan iguales"
  }
  assert {
    condition     = contains(keys(module.endpoints.endpoints), "s3")
    error_message = "A5-ruta no tiene que quitar el endpoint de S3"
  }
}

run "sin_dominio" {
  command = plan
  override_data {
    target = data.terraform_remote_state.compartido
    values = {
      outputs = {
        bucket_artefactos     = "artefactos"
        bucket_artefactos_arn = "arn:aws:s3:::artefactos"
        clave_mapa_lobby      = "lobby.zip"
        clave_addon_bskyblock = "bskyblock.jar"
        zona_id               = null
        dominio               = null
        repositorio_paper     = null
      }
    }
  }
  assert {
    condition     = local.dominio == null && local.organizadores == tolist(["arn:aws:iam::111111111111:role/admin"])
    error_message = "Sin dominio ni organizadores debería planificar igual"
  }
  assert {
    condition     = !strcontains(helm_release.entrada_web.values[0], "kube-prometheus-stack-grafana") && jsondecode(local.puertos_alb) == [{ HTTP = 80 }]
    error_message = "Sin subdominio, Grafana no se publica en el ALB y el mapa va por HTTP"
  }
}

# EKS Auto Mode: AWS opera nodos, almacenamiento y balanceo; no hay Karpenter ni LB Controller propios.
run "auto_mode" {
  command = plan
  assert {
    condition     = local.auto_mode.enabled && contains(local.auto_mode.node_pools, "system")
    error_message = "El clúster tiene que ser EKS Auto Mode"
  }
  assert {
    condition = (
      strcontains(helm_release.almacenamiento.values[0], "ebs.csi.eks.amazonaws.com") &&
      alltrue([for r in local.requisitos_nodo : !startswith(r.key, "karpenter.k8s.aws/")])
    )
    error_message = "StorageClass y NodePools tienen que usar las claves de Auto Mode, no las de Karpenter"
  }
}

run "nodepools_por_servidor" {
  command = plan
  assert {
    condition     = join(",", sort([for p in local.nodepools_juego : p.metadata.name])) == "juego-lobby,juego-minijuego,juego-pvp,juego-skyblock,juego-survival"
    error_message = "Un NodePool juego-<servidor> por servidor"
  }
  assert {
    condition = alltrue([for p in local.nodepools_juego : (
      contains(p.spec.template.spec.requirements, { key = "eks.amazonaws.com/instance-cpu", operator = "In", values = ["2"] }) &&
      contains(p.spec.template.spec.requirements, {
        key      = "karpenter.sh/capacity-type"
        operator = "In"
        values   = contains(["juego-survival", "juego-skyblock"], p.metadata.name) ? ["on-demand"] : ["spot", "on-demand"]
      })
    )])
    error_message = "Perfil chico en nodos de 2 vCPU; survival y skyblock on-demand, el resto spot con on-demand de respaldo"
  }
  assert {
    condition     = one([for p in local.nodepools_juego : p.spec.limits.cpu if p.metadata.name == "juego-lobby"]) == 8
    error_message = "El tope de CPU es el doble de lo que usa el servidor (lobby: 2 réplicas de 2 vCPU)"
  }
}

# Lo que baja el costo por hora: nodos spot, imágenes por el endpoint de S3 (no por el NAT) y solo el log de
# auditoría del plano de control.
run "costos" {
  command = plan
  assert {
    condition     = contains(keys(module.endpoints.endpoints), "s3")
    error_message = "Falta el endpoint de gateway de S3 (las capas de ECR pasarían por el NAT)"
  }
  assert {
    condition     = local.logs_plano_control == ["audit"]
    error_message = "El plano de control solo tiene que mandar el log de auditoría"
  }
  assert {
    condition = (
      local.capacidad_nodos == ["spot", "on-demand"] &&
      contains([for r in local.requisitos_nodo : r.key], "karpenter.sh/capacity-type")
    )
    error_message = "Los nodos tienen que ser spot, con on-demand de respaldo"
  }
}

# Lo que crean Auto Mode y el driver de EBS por fuera de Terraform lleva las etiquetas del proyecto: residuos.sh y
# restos.sh lo encuentran después de destruir.
run "etiquetas" {
  command = plan
  assert {
    condition     = local.etiquetas == { Proyecto = "hackaton-minecraft", Componente = "equipo", Equipo = "prueba" }
    error_message = "Etiquetas del equipo inesperadas"
  }
  assert {
    condition = alltrue([for e in ["Proyecto=hackaton-minecraft", "Componente=equipo", "Equipo=prueba"] :
    strcontains(helm_release.almacenamiento.values[0], e)])
    error_message = "La StorageClass no etiqueta los discos con Proyecto, Componente y Equipo"
  }
  # El NodeClass usa local.etiquetas; sus valores dependen del rol de los nodos, que no se conoce en el plan.
}

# Grafana por el ALB del mapa, con su nombre: solo con subdominio (sin él, por port-forward).
run "grafana" {
  command = plan
  assert {
    condition     = local.host_grafana == "grafana.prueba.hackaton.ejemplo.com" && local.anotaciones_alb["alb.ingress.kubernetes.io/ssl-redirect"] == "443"
    error_message = "Con subdominio, Grafana tiene nombre propio y el ALB redirige HTTP a HTTPS"
  }
  assert {
    condition     = output.grafana == "https://grafana.prueba.hackaton.ejemplo.com"
    error_message = "La salida grafana tiene que ser la URL pública"
  }
}

# El NLB y el ALB los crea Auto Mode desde manifiestos (Service e Ingress), no Terraform.
run "balanceadores_por_manifiesto" {
  command = plan
  assert {
    condition = alltrue([for t in [
      "eks.amazonaws.com/nlb", "proxy_protocol_v2.enabled=true", "loadBalancerSourceRanges", "mc-prueba-juego",
      "aws-load-balancer-healthcheck-port", "Equipo=prueba",
    ] : strcontains(helm_release.entrada_juego.values[0], t)])
    error_message = "Service del NLB: clase de Auto Mode, PROXY protocol, origen (A2), nombre fijo, health check y etiquetas"
  }
  assert {
    condition     = local.nombre_alb == "mc-prueba-web" && length(local.nombre_alb) <= 32
    error_message = "El ALB tiene nombre fijo de hasta 32 caracteres (lo leen el DNS y verificar)"
  }
  assert {
    # Bedrock: con SNAT, la respuesta UDP del pod sale con la IP del nodo y no vuelve por el NLB.
    condition     = local.red_nodos.snatPolicy == "Disabled" && local.red_nodos.networkPolicy == "DefaultAllow"
    error_message = "NodeClass sin SNAT (Bedrock por el NLB) y con NetworkPolicy aplicadas, sin denegar por defecto"
  }
}

run "datos_administrados" {
  command = plan
  assert {
    condition     = !local.datos_externos.base_datos.interna && !local.datos_externos.redis.interna && local.datos_externos.redis.tls
    error_message = "En EKS, MariaDB y Redis van en RDS y ElastiCache (no dentro del clúster), Valkey con TLS"
  }
  assert {
    condition     = length(regexall("BEGIN CERTIFICATE", local.datos_externos.base_datos.ca_pem)) >= 1
    error_message = "Falta el paquete de CA de RDS de la región (certificados/)"
  }
  assert {
    condition     = aws_elasticache_user.valkey.access_string == "on ~maintenance:* &* -@all +@pubsub +@connection +get +set +sadd +srem +smembers +hset +hdel +hgetall +xadd +xread +xrevrange" && aws_vpc_security_group_ingress_rule.mariadb.from_port == 3306 && aws_vpc_security_group_ingress_rule.valkey.from_port == 6379
    error_message = "Valkey: pub/sub (TAB) y solo las claves y comandos de Maintenance; SG de la base en 3306 y de Valkey en 6379"
  }
  assert {
    condition     = local.datos_externos.base_datos.ca_pkcs12 != null && length(local.datos_externos.base_datos.ca_pkcs12) > 0
    error_message = "Falta la CA de RDS en PKCS12 para Plan (certificados/generar-p12.sh)"
  }
}

# Plan sin login: por defecto no se publica; con orígenes en cidrs_admin, regla del ALB, DNS y certificado.
run "plan_sin_publicar" {
  command = plan
  assert {
    condition     = local.host_plan == null && length(local.ingress_plan) == 0 && !contains(keys(module.dns.records), "plan")
    error_message = "Sin cidrs_admin, Plan no va en el ALB ni en el DNS"
  }
  assert {
    condition     = startswith(output.plan, "kubectl -n juego port-forward svc/lobby-plan 8804")
    error_message = "Sin cidrs_admin, la salida plan es el port-forward"
  }
}

run "plan_publicado" {
  command = plan
  variables {
    cidrs_admin = ["203.0.113.10/32"]
  }
  assert {
    condition     = local.host_plan == "plan.prueba.hackaton.ejemplo.com" && output.plan == "https://plan.prueba.hackaton.ejemplo.com"
    error_message = "Con cidrs_admin, Plan tiene nombre propio"
  }
  assert {
    condition = (
      jsondecode(local.ingress_plan[0].metadata.annotations["alb.ingress.kubernetes.io/conditions.lobby-plan"])[0].sourceIpConfig.values == ["203.0.113.10/32"]
      && local.ingress_plan[0].spec.rules[0].host == "plan.prueba.hackaton.ejemplo.com"
      && local.ingress_plan[0].spec.rules[0].http.paths[0].backend.service == { name = "lobby-plan", port = { number = 80 } }
    )
    error_message = "Ingress plan: regla por origen (cidrs_admin), nombre y Service lobby-plan (port 80; el targetPort es el 8804 del pod)"
  }
  assert {
    condition     = contains(keys(module.dns.records), "plan")
    error_message = "Plan necesita su registro DNS"
  }
}

run "plan_nunca_publico" {
  command = plan
  variables {
    cidrs_admin = ["0.0.0.0/0"]
  }
  expect_failures = [var.cidrs_admin]
}

# El juego entra a MariaDB con mcnet_app (solo la base mcnet, TLS obligatorio), que crea un Job; el maestro queda
# para el Job. Los respaldos del survival van al bucket de artefactos, bajo el prefijo del equipo.
run "usuario_de_la_base_y_respaldos" {
  command = plan
  assert {
    condition = (
      local.datos_externos.base_datos.usuario == "mcnet_app"
      && length(regexall("REQUIRE SSL;", local.sql_usuario_app)) == 2
      && strcontains(local.sql_usuario_app, "GRANT ALL PRIVILEGES ON \\`mcnet\\`.* TO 'mcnet_app'@'%'")
    )
    error_message = "Usuario mcnet_app con TLS y permisos solo sobre la base mcnet"
  }
  assert {
    condition     = length(data.aws_iam_policy_document.respaldos.statement[0].resources) == 1 && contains(data.aws_iam_policy_document.respaldos.statement[0].resources, "arn:aws:s3:::artefactos/respaldos/prueba/*")
    error_message = "Los respaldos solo pueden escribir bajo respaldos/<equipo>/ del bucket de artefactos"
  }
}
