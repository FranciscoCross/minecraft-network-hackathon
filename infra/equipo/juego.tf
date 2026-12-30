# Juego del equipo: el módulo compartido con el entorno local (infra/local).

locals {
  # Claves de var.fallas de este directorio (dns.tf, entrada.tf, red.tf, mapa.tf, datos.tf): no pasan al módulo del juego.
  fallas_aws = ["dns_play_web", "dns_srv_puerto", "sg_nlb_origen", "nacl_udp_bloqueado", "a5_sin_ruta_nat", "grafana_host", "sg_db_puerto"]
}

module "juego" {
  source = "../modules/juego"

  # Sin capacidad: es del NodePool de cada servidor (plataforma.tf), no del módulo.
  servidores = { for k, v in var.servidores : k => { perfil = v.perfil, disco = v.disco, replicas = v.replicas } }
  # Cada servidor en los nodos de su NodePool (etiqueta mcnet/servidor).
  colocacion       = { nodo_propio = true }
  despertador      = var.despertador
  online_mode      = var.online_mode
  haproxy_protocol = true # el NLB manda PROXY protocol v2 (entrada.tf)
  # Fallas dentro del clúster: las de AWS se aplican en este directorio.
  fallas = { for k, v in var.fallas : k => v if !contains(local.fallas_aws, k) }
  # El NLB manda PROXY protocol v2 también en el target group UDP (la anotación del Service vale para los dos): Geyser
  # tiene que esperarlo. Probado en Docker: Geyser responde al ping de Bedrock solo si los dos lados coinciden.
  haproxy_protocol_bedrock = true
  storage_class            = "gp3"
  # El mapa y Plan con port 80 en su Service (lo que nombra el Ingress, mapa.tf) y targetPort en el puerto del pod.
  puerto_servicio_web = local.puerto_servicio_web

  # MariaDB y Redis en servicios administrados (datos.tf), no dentro del clúster.
  base_datos = local.datos_externos.base_datos
  redis      = local.datos_externos.redis
  secretos_externos = {
    base_datos = random_password.mariadb_app.result # mcnet_app (datos.tf), no el maestro
    redis      = random_password.valkey.result
  }

  # Imagen precargada desde el ECR de compartido (make imagen la sube). Si el repositorio no existe todavía,
  # la imagen original de itzg, que descarga Paper y los plugins en cada arranque.
  imagen_paper = try(local.compartido.repositorio_paper, null) == null ? null : {
    repository = local.compartido.repositorio_paper
    tag        = trimspace(file("${path.module}/../imagenes/paper/etiqueta"))
    precargada = true
  }

  # Imagen precargada del proxy (Velocity y plugins adentro: arranca sin internet). Sin repositorio, la de itzg.
  imagen_proxy = try(local.compartido.repositorio_proxy, null) == null ? null : {
    repository = local.compartido.repositorio_proxy
    tag        = trimspace(file("${path.module}/../imagenes/proxy/etiqueta"))
  }

  # Respaldos del survival a S3 (eks.tf, pod_identity_respaldos).
  respaldo_s3 = { bucket = local.compartido.bucket_artefactos, prefijo = "respaldos/${local.equipo}/survival", region = var.region }

  artefactos = {
    modo   = "s3"
    bucket = local.compartido.bucket_artefactos
    region = var.region
  }

  depends_on = [
    helm_release.almacenamiento,
    helm_release.nodos,
    module.pod_identity_artefactos,
    module.pod_identity_respaldos,
    helm_release.datos_usuario,
    module.monitoreo,
  ]
}
