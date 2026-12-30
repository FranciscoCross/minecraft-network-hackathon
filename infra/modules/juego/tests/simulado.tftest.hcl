# Pruebas del módulo sin clúster (make probar): plan con los proveedores simulados. Ver tests/README.md.
mock_provider "helm" {}
mock_provider "random" {}

variables {
  servidores   = { lobby = { replicas = 2 }, minijuego = {}, survival = {}, skyblock = {}, pvp = {} }
  artefactos   = { modo = "local" }
  imagen_paper = { repository = "mcnet/paper", tag = "prueba", precargada = true }
}

# HuskHomes solo en survival, desde la imagen, con su configuración y los mensajes corregidos. Sin spawn.yml:
# lo escribe /setspawn en el disco y un archivo montado lo pisaría al recrear el pod.
run "huskhomes_en_survival" {
  command = plan
  assert {
    condition = (
      contains(local.plugins["survival"], "/opt/mcnet/plugins/HuskHomes-Paper-4.11.jar")
      && [for k, ps in local.plugins : k if anytrue([for p in ps : strcontains(p, "HuskHomes")])] == ["survival"]
    )
    error_message = "HuskHomes va solo en survival (en lobby, PvP o parkour, /tpa y /spawn romperían el juego)"
  }
  assert {
    condition = (
      contains([for f in values(local.archivos["survival"]) : f.ruta], "/plugins/HuskHomes/config.yml")
      && !anytrue([for f in values(local.archivos["survival"]) : strcontains(f.ruta, "spawn.yml")])
    )
    error_message = "survival monta el config.yml de HuskHomes y no un spawn.yml"
  }
  assert {
    # Archivo completo: con uno parcial, los mensajes que faltan no se muestran.
    condition     = length(yamldecode(local.archivos["survival"]["plugins_HuskHomes_messages-es-es.yml"].contenido).locales) >= 200
    error_message = "messages-es-es.yml de HuskHomes tiene que ser el archivo completo"
  }
  assert {
    condition     = strcontains(local.propio["lobby"].env.RCON_CMDS_STARTUP, "lp group moderador permission set huskhomes.command.tp true")
    error_message = "Los moderadores necesitan huskhomes.command.tp: en survival, /tp es el de HuskHomes"
  }
}

# Mensaje de bienvenida: los comandos de cada servidor, en la cadena de bloques de comandos (z 0 a 31).
run "bienvenida" {
  command = plan
  assert {
    condition = (
      strcontains(local.rcon_bienvenida["survival"], "/sethome") && strcontains(local.rcon_bienvenida["survival"], "/tpa")
      && strcontains(local.rcon_bienvenida["skyblock"], "/is go") && !strcontains(local.rcon_bienvenida["skyblock"], "/is spawn")
    )
    error_message = "La bienvenida lista los comandos de casas (survival) y de la isla (skyblock, sin /is spawn)"
  }
  assert {
    condition     = alltrue([for k, l in local.lineas_bienvenida : length(l) + 1 <= 31])
    error_message = "Demasiadas líneas de bienvenida: la cadena de bloques de comandos llega hasta z 31"
  }
  assert {
    # El bloque que dispara la cadena, al final: si no, con el jugador ya adentro, la cadena a medias repite la bienvenida.
    condition     = alltrue([for k, r in local.rcon_bienvenida : startswith(element(split("\n", r), length(split("\n", r)) - 1), "setblock 0 -60 0 repeating_command_block")])
    error_message = "El bloque repetidor de la bienvenida tiene que ser el último comando"
  }
}

# Plan: configuración por variables de entorno (Plan no lee el config.yml de yamlencode y caía en SQLite), base
# compartida en todos, web solo en el lobby, un nombre por réplica y la contraseña desde el secreto.
run "plan_por_entorno" {
  command = plan
  assert {
    condition     = alltrue([for k, e in local.plan_env : e.PLAN_DATABASE_TYPE == "MySQL" && e.PLAN_WEBSERVER_DISABLE_WEBSERVER == (k == "lobby" ? "false" : "true")])
    error_message = "Plan usa la base compartida en todos los servidores y sirve la web solo en el lobby"
  }
  assert {
    condition     = alltrue([for e in values(local.plan_env) : e.PLAN_DATABASE_MYSQL_MAX_CONNECTIONS == "2"])
    error_message = "Plan necesita 2 conexiones en cada servidor: con 1 se apaga al crear o actualizar sus tablas"
  }
  assert {
    condition     = !anytrue(flatten([for k, a in local.archivos : [for f in values(a) : strcontains(f.ruta, "Plan/")]]))
    error_message = "No se monta configuración de Plan: va por variables de entorno"
  }
  assert {
    condition = (
      yamldecode(helm_release.servidor["lobby"].values[0]).extraEnv.PLAN_SERVER_SERVERNAME.valueFrom.fieldRef.fieldPath == "metadata.name"
      && yamldecode(helm_release.servidor["survival"].values[0]).extraEnv.PLAN_SERVER_SERVERNAME == "survival"
      && yamldecode(helm_release.servidor["survival"].values[0]).extraEnv.PLAN_DATABASE_MYSQL_PASSWORD.valueFrom.secretKeyRef.key == "db-password"
    )
    error_message = "Plan: nombre por réplica en el lobby (lobby-0, lobby-1), el del servidor en los demás y la contraseña desde el secreto"
  }
}

# TAB: el servidor de cada jugador al lado de su nombre en la lista, en todos los grupos, sin el número de réplica.
run "tab_servidor_en_la_lista" {
  command = plan
  assert {
    condition     = alltrue([for g in values(yamldecode(local.tab_groups_yml)) : strcontains(g.tabsuffix, "%server%")])
    error_message = "Cada grupo de TAB tiene que mostrar %server% en tabsuffix"
  }
  assert {
    condition     = yamldecode(local.tab_yml)["placeholder-output-replacements"]["%server%"] == { "lobby-0" = "lobby", "lobby-1" = "lobby" }
    error_message = "Con dos réplicas del lobby, TAB tiene que mostrar lobby-0 y lobby-1 como lobby"
  }
}

# Rendimiento: parches por servidor (Velocity y ajustes de Paper, Spigot y Bukkit), jugadores por servidor, proxy y
# BlueMap. Ver infra/README.md (Rendimiento).
run "rendimiento" {
  # apply (con los proveedores simulados): los valores del proxy llevan una contraseña aleatoria, desconocida en un plan.
  command = apply
  assert {
    condition = alltrue([for k, a in local.archivos : (
      a["mcnet-parches.json"].ruta == "/patches/mcnet.json"
      && jsondecode(a["mcnet-parches.json"].contenido).patches[0].file == "/data/config/paper-global.yml"
      && yamldecode(helm_release.servidor[k].values[0]).extraEnv.PATCH_DEFINITIONS == "/patches/mcnet.json"
    )])
    error_message = "Cada servidor monta su conjunto de parches, que empieza por el de Velocity"
  }
  assert {
    condition     = alltrue([for a in values(local.ajustes) : a["config/paper-world-defaults.yml"]["chunks.prevent-moving-into-unloaded-chunks"] == true])
    error_message = "Todos los servidores tienen prevent-moving-into-unloaded-chunks"
  }
  assert {
    condition = (
      contains([for p in jsondecode(local.parches["survival"]).patches : p.file], "/data/spigot.yml")
      && local.ajustes["survival"]["spigot.yml"]["world-settings.default.mob-spawn-range"] == 4
      && yamldecode(helm_release.servidor["survival"].values[0]).extraEnv.SIMULATION_DISTANCE == "5"
    )
    error_message = "Survival: simulación 5 y mob-spawn-range 4 (en spigot.yml, por parche)"
  }
  assert {
    condition = (
      yamldecode(helm_release.servidor["lobby"].values[0]).extraEnv.MAX_PLAYERS == "60"
      && alltrue([for k in ["survival", "skyblock", "pvp", "minijuego"] : yamldecode(helm_release.servidor[k].values[0]).extraEnv.MAX_PLAYERS == "100"])
    )
    error_message = "max-players: 60 por réplica del lobby y 100 en el resto (por defecto, 20)"
  }
  assert {
    condition = (
      strcontains(local.velocity_toml, "login-ratelimit = 0")
      && yamldecode(helm_release.proxy.values[0]).minecraftProxy.memory == "1G"
      && strcontains(yamldecode(helm_release.proxy.values[0]).extraEnv.JVM_XX_OPTS, "-XX:MaxInlineLevel=15")
    )
    error_message = "Velocity sin límite de entradas por IP, con 1 GB de heap y los flags que recomienda"
  }
  assert {
    condition = (
      contains([for f in values(local.archivos["survival"]) : f.ruta], "/plugins/BlueMap/plugin.conf")
      && contains([for f in values(local.archivos["survival"]) : f.ruta], "/plugins/BlueMap/maps/world.conf")
    )
    error_message = "BlueMap: render en pausa con jugadores y solo el mapa del mundo"
  }
}

# Fallas dentro del clúster (docs/03-fallas-hackaton.md): sin fallas no queda nada sembrado; http-mapa cambia solo
# el Service del mapa.
run "sin_fallas" {
  command = apply
  assert {
    condition = (
      !strcontains(local.velocity_toml, "loby")
      && yamldecode(helm_release.servidor["survival"].values[0]).extraEnv.MAX_MEMORY == "65%"
      && [for r in yamldecode(helm_release.servidor["survival"].values[0]).extraDeploy : r.spec.ports[0].targetPort if r.kind == "Service"] == [8100]
    )
    error_message = "Sin fallas: el lobby bien escrito, el heap del perfil y el mapa en su puerto"
  }
}

run "puerto_servicio_web" {
  command = apply
  variables {
    puerto_servicio_web = 80
  }
  assert {
    condition = (
      [for r in yamldecode(helm_release.servidor["survival"].values[0]).extraDeploy : [r.spec.ports[0].port, r.spec.ports[0].targetPort] if r.kind == "Service"] == [[80, 8100]]
      && [for r in yamldecode(helm_release.servidor["lobby"].values[0]).extraDeploy : [r.spec.ports[0].port, r.spec.ports[0].targetPort] if r.kind == "Service"] == [[80, 8804]]
    )
    error_message = "Los Services web exponen el 80 y mandan al puerto del pod"
  }
}

run "fallas" {
  command = apply
  variables {
    fallas = {
      http_mapa_puerto = 8101
    }
  }
  assert {
    condition = (
      [for r in yamldecode(helm_release.servidor["survival"].values[0]).extraDeploy : r.spec.ports[0].targetPort if r.kind == "Service"] == [8101]
      && [for r in yamldecode(helm_release.servidor["lobby"].values[0]).extraDeploy : r.spec.ports[0].targetPort if r.kind == "Service"] == [8804]
    )
    error_message = "http-mapa: solo el Service del mapa manda a otro puerto (el de Plan en el lobby, igual)"
  }
}

# Respaldos a S3 (rclone con Pod Identity, sin credenciales ni PVC de respaldos) e imagen precargada del proxy (CUSTOM
# con el jar de la imagen, sin URL de plugins ni consulta a la API de PaperMC).
run "respaldo_s3_e_imagen_proxy" {
  command = apply
  variables {
    respaldo_s3  = { bucket = "artefactos", prefijo = "respaldos/prueba/survival", region = "sa-east-1" }
    imagen_proxy = { repository = "mcnet/proxy", tag = "prueba" }
  }
  assert {
    condition = (
      yamldecode(helm_release.servidor["survival"].values[0]).mcbackup.backupMethod == "rclone"
      && yamldecode(helm_release.servidor["survival"].values[0]).mcbackup.rcloneDestDir == "artefactos/respaldos/prueba/survival"
      && strcontains(yamldecode(helm_release.servidor["survival"].values[0]).mcbackup.rcloneConfig, "env_auth = true")
      && strcontains(yamldecode(helm_release.servidor["survival"].values[0]).mcbackup.rcloneConfig, "no_check_bucket = true")
      && !yamldecode(helm_release.servidor["survival"].values[0]).mcbackup.persistence.backupDir.enabled
    )
    error_message = "Con respaldo_s3, mc-backup sube a S3 con rclone (env_auth, sin crear el bucket) y sin volumen de respaldos"
  }
  assert {
    condition = (
      yamldecode(helm_release.proxy.values[0]).minecraftProxy.type == "CUSTOM"
      && yamldecode(helm_release.proxy.values[0]).minecraftProxy.jarFile == "/opt/mcnet/velocity.jar"
      && length(yamldecode(helm_release.proxy.values[0]).minecraftProxy.plugins) == 0
      && !contains(keys(yamldecode(helm_release.proxy.values[0]).extraEnv), "VELOCITY_BUILD_ID")
      && yamldecode(helm_release.proxy.values[0]).image.repository == "mcnet/proxy"
    )
    error_message = "Con imagen_proxy, el proxy usa el jar y los plugins de la imagen"
  }
}

# Bedrock detrás del NLB: Geyser espera PROXY protocol y la sonda lo manda (mc-monitor no sabe en UDP: no hace el ping
# de Bedrock). Sin haproxy_protocol_bedrock (local), los dos sin PROXY protocol.
run "bedrock_con_proxy_protocol" {
  command = apply
  variables {
    haproxy_protocol_bedrock = true
  }
  assert {
    condition     = yamldecode(local.geyser_yml).advanced.bedrock.use-haproxy-protocol == true
    error_message = "Geyser tiene que esperar PROXY protocol"
  }
  assert {
    condition = (
      one([for c in one([for r in yamldecode(helm_release.juego_monitoreo[0].values[0]).resources : r if r.kind == "Deployment" && r.metadata.name == "mc-monitor"]).spec.template.spec.containers :
      one([for e in c.env : e.value if e.name == "PROXY_PROTOCOL"]) if c.name == "sonda-bedrock"]) == "true"
      && !strcontains(helm_release.juego_monitoreo[0].values[0], "EXPORT_BEDROCK_SERVERS")
    )
    error_message = "La sonda de Bedrock manda PROXY protocol y mc-monitor no hace el ping de Bedrock"
  }
}
