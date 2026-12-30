# Juego: proxy Velocity (en los nodos de sistema) y un servidor Paper por entrada de
# var.servidores, cada uno en su propio nodo. Se usa igual en EKS (infra/equipo) y en local (infra/local). Lo común se arma acá; lo propio
# de cada servidor está en valores/<servidor>.yaml (ver valores/README.md).

locals {
  ns = "juego"
  # Nombre que le da el chart minecraft-proxy al Service: <release>-minecraft-proxy.
  servicio_proxy = "proxy-minecraft-proxy"

  imagen_aws     = "amazon/aws-cli:2.37.1"
  imagen_busybox = "busybox:1.37.0"
  exporter       = "https://github.com/sladkoff/minecraft-prometheus-exporter/releases/download/v3.1.2/minecraft-prometheus-exporter-3.1.2.jar"
  # LuckPerms lee su configuración de variables LUCKPERMS_* (sin archivos con la contraseña):
  # https://github.com/LuckPerms/LuckPerms/blob/master/common/src/main/java/me/lucko/luckperms/common/config/generic/adapter/EnvironmentVariableConfigAdapter.java
  db_host = var.base_datos.interna ? "mariadb.${local.ns}.svc.cluster.local" : var.base_datos.host
  # Con la CA de la base: TLS verificando certificado y nombre. MariaDB Connector/J (el driver de LuckPerms) lee
  # todos los certificados del archivo (serverSslCert, versión 3.5.2):
  # https://github.com/mariadb-corporation/mariadb-connector-j/blob/3.5.2/src/main/java/org/mariadb/jdbc/plugin/tls/main/DefaultTlsSocketPlugin.java
  db_tls     = var.base_datos.ca_pem != null
  ruta_ca_db = "/certs/mcnet-db-ca.pem"
  luckperms_env = merge({
    LUCKPERMS_STORAGE_METHOD = "mariadb"
    LUCKPERMS_DATA_ADDRESS   = "${local.db_host}:${var.base_datos.puerto}"
    LUCKPERMS_DATA_DATABASE  = var.base_datos.nombre
    LUCKPERMS_DATA_USERNAME  = var.base_datos.usuario
    LUCKPERMS_DATA_PASSWORD  = { valueFrom = { secretKeyRef = { name = "mcnet-secretos", key = "db-password" } } }
    # Los cambios de permisos llegan a los demás servidores por la base (no hace falta un jugador conectado).
    LUCKPERMS_MESSAGING_SERVICE = "sql"
    # Pool chico: LuckPerms abre 10 conexiones por pod si no se dice otra cosa (ConfigKeys.java), 80 entre los 6
    # servidores y los 2 proxies. RDS en db.t4g.micro (1 GiB) acepta 30 (max_connections =
    # DBInstanceClassMemory/25165760 en mariadb12.3; el 13/10/2026 dio "Too many connections"). Con 2, 16 en total;
    # con las de Plan (plan_env), 28: por eso la base va en db.t4g.small (~65-70; ver equipo/datos.tf).
    # https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/CHAP_Limits.html#RDS_Limits.MaxConnections
    LUCKPERMS_DATA_POOL_SETTINGS_MAXIMUM_POOL_SIZE = "2"
    LUCKPERMS_DATA_POOL_SETTINGS_MINIMUM_IDLE      = "1"
    # Cada conexión vive 5 minutos (30 por defecto). Con la falla sg-db, las conexiones abiertas siguen (el SG las
    # sigue) y la falla se ve recién cuando el pool abre una nueva: así aparece en 5 minutos y no en 30.
    LUCKPERMS_DATA_POOL_SETTINGS_MAXIMUM_LIFETIME = "300000"
    }, !local.db_tls ? {} : {
    # Reemplaza las propiedades del config.yml (clave=valor separados por comas): van también las que trae.
    LUCKPERMS_DATA_POOL_SETTINGS_PROPERTIES = "useUnicode=true,characterEncoding=utf8,sslMode=verify-full,serverSslCert=${local.ruta_ca_db}"
  })
  # La CA montada en el proxy y en cada servidor (PEM para LuckPerms; PKCS12 para Plan).
  ruta_ca_db_p12 = "/certs/mcnet-db-ca.p12"
  volumen_ca_db = !local.db_tls ? [] : [{
    volumeMounts = [
      { name = "db-ca", mountPath = local.ruta_ca_db, subPath = "ca.pem", readOnly = true },
      { name = "db-ca", mountPath = local.ruta_ca_db_p12, subPath = "ca.p12", readOnly = true },
    ]
    volumes = [{ name = "db-ca", configMap = { name = "mcnet-db-ca" } }]
  }]

  # Plan (Player Analytics, LGPL-3.0): jugadores, sesiones, TPS y rendimiento de cada servidor en una página web.
  # Va en todos los Paper con la base compartida; la web la sirve el servidor que declara el puerto "plan" en
  # valores/<servidor>.yaml (el lobby: nunca duerme). No va en el proxy: Plan identifica a cada proxy con un
  # archivo local (ServerInfoFile.yml) y los del proxy no tienen disco, así que cada reinicio registraría un proxy
  # nuevo; y las dos réplicas con el mismo archivo pisarían sus datos. Sin Plan en el proxy no hay página de
  # "red" (jugadores en línea sumados); cada servidor tiene la suya y la de jugadores es común.
  # https://github.com/plan-player-analytics/Plan/wiki/Bungee-Set-Up
  plan_jar = "https://cdn.modrinth.com/data/wJQfHhxh/versions/h1A8YZWx/Plan-5.8-build-3638.jar"
  plan_web = { for k, p in local.propio : k => contains(keys(try(p.puertos, {})), "plan") }
  # Plan usa MySQL Connector/J (lo baja de Maven Central la primera vez y queda en el disco del servidor), que
  # lee la CA de un almacén JKS o PKCS12, no de PEM. Con TLS verifica certificado y nombre, como LuckPerms.
  # https://dev.mysql.com/doc/connector-j/en/connector-j-connp-props-security.html
  plan_opciones_db = join("&", concat(
    ["?rewriteBatchedStatements=true", "serverTimezone=UTC"],
    local.db_tls ? ["sslMode=VERIFY_IDENTITY", "trustCertificateKeyStoreUrl=file:${local.ruta_ca_db_p12}", "trustCertificateKeyStoreType=PKCS12"] : [],
  ))
  # Configuración de Plan por variables de entorno: para cada clave, Plan lee primero PLAN_<RUTA> (en mayúsculas,
  # "." => "_"). Su config.yml queda con los valores por defecto y la contraseña de la base no pasa por el disco.
  # Un config.yml generado no sirve: Plan tiene su propio lector, que no entiende las claves entre comillas de
  # yamlencode, las ignora y arranca con SQLite (visto el 14/10/2026 en k3d). El nombre del servidor y la
  # contraseña van en extraEnv (salen del pod y del secreto).
  # https://github.com/plan-player-analytics/Plan/blob/5.8.3638/Plan/common/src/main/java/com/djrapitops/plan/settings/config/ConfigNode.java#L202-L208
  plan_env = { for k, web in local.plan_web : k => {
    PLAN_PLUGIN_LOGGING_LOCALE                         = "ES"
    PLAN_PLUGIN_UPDATE_NOTIFICATIONS_CHECK_FOR_UPDATES = "false"
    PLAN_DATABASE_TYPE                                 = "MySQL"
    PLAN_DATABASE_MYSQL_HOST                           = local.db_host
    PLAN_DATABASE_MYSQL_PORT                           = tostring(var.base_datos.puerto)
    PLAN_DATABASE_MYSQL_USER                           = var.base_datos.usuario
    PLAN_DATABASE_MYSQL_DATABASE                       = var.base_datos.nombre
    PLAN_DATABASE_MYSQL_LAUNCH_OPTIONS                 = local.plan_opciones_db
    # Pool chico, como LuckPerms (ver luckperms_env): Plan abre 8 si no se dice otra cosa y las mantiene
    # abiertas (no fija un mínimo de libres). Con 1, al crear o actualizar las tablas un parche pide una
    # segunda conexión, espera 30 s y Plan se apaga en ese servidor (visto el 14/10/2026 en k3d). Con 2, 12 en
    # total.
    PLAN_DATABASE_MYSQL_MAX_CONNECTIONS = "2"
    PLAN_WEBSERVER_PORT                 = "8804"
    PLAN_WEBSERVER_DISABLE_WEBSERVER    = tostring(!web)
    # Sin login: en EKS se llega solo por el ALB, que filtra por IP (cidrs_admin de infra/equipo), o por
    # port-forward. Plan pide HTTPS para el login y el TLS termina en el ALB.
    PLAN_WEBSERVER_SECURITY_DISABLE_AUTHENTICATION = "true"
    # Ubicación por IP: exige aceptar el EULA de MaxMind y bajar su base. No hace falta.
    PLAN_DATA_GATHERING_GEOLOCATIONS         = "false"
    PLAN_DATA_GATHERING_ACCEPT_GEOLITE2_EULA = "false"
  } }

  # TAB: con un Redis externo, su dirección (y usuario, y TLS) en lugar de la del Service interno. La contraseña
  # la sigue poniendo la imagen al copiar /config (${CFG_REDIS_PASSWORD}).
  redis_url_interna = "redis://:$${CFG_REDIS_PASSWORD}@redis:6379/0"
  redis_url = var.redis.interna ? local.redis_url_interna : format("%s://%s:$${CFG_REDIS_PASSWORD}@%s:%d/0",
  var.redis.tls ? "rediss" : "redis", var.redis.usuario, var.redis.host, var.redis.puerto)

  # Geyser: solo lo que cambia; el resto lo completa con sus valores por defecto.
  geyser_yml = yamlencode({
    bedrock = { port = local.puerto_bedrock }
    java = {
      # Sin online-mode, Velocity no autentica: Geyser tampoco. Con online-mode haría falta Floodgate.
      auth-type = var.online_mode ? "online" : "offline"
    }
    motd     = { passthrough-motd = true, passthrough-player-counts = true }
    gameplay = { server-name = "Red Minecraft" }
    advanced = { bedrock = { use-haproxy-protocol = var.haproxy_protocol_bedrock } }
  })
  puerto_bedrock = 19132

  # %server% de cada réplica (lobby-0, lobby-1) se muestra como el servidor (lobby) en la lista y el encabezado.
  tab_reemplazos = length(local.replicas_sueltas) == 0 ? "{}" : jsonencode({ "%server%" = { for r in local.replicas_sueltas : r.nombre => r.servidor } })
  tab_yml = replace(replace(file("${path.module}/../../../stack/plantillas/tab/config.yml"), local.redis_url_interna, local.redis_url),
  "placeholder-output-replacements: {}", "placeholder-output-replacements: ${local.tab_reemplazos}")
  tab_groups_yml = file("${path.module}/../../../stack/plantillas/tab/groups.yml")

  # Límite de CPU de cada perfil en núcleos ("1500m" => 1.5).
  cpu_nucleos = {
    for n, p in var.perfiles : n => endswith(p.cpu, "m") ? tonumber(trimsuffix(p.cpu, "m")) / 1000 : tonumber(p.cpu)
  }
  # Plugins de todos los servidores: métricas, LuckPerms (rangos y permisos desde la base compartida) y Plan.
  plugins_comunes = [
    local.exporter,
    "https://cdn.modrinth.com/data/Vebnzrzj/versions/b0mk8uS6/LuckPerms-Bukkit-5.5.71.jar",
    local.plan_jar,
  ]
  plugins_proxy = [
    # /lobby y /hub desde cualquier servidor (velocity-hub, MIT)
    "https://cdn.modrinth.com/data/X4gKexGh/versions/b8uGXJMq/velocity-hub-1.10-SNAPSHOT.jar",
    "https://cdn.modrinth.com/data/Vebnzrzj/versions/tamnmXad/LuckPerms-Velocity-5.5.71.jar",
    # Geyser: jugadores de Bedrock (celular, consola) por UDP 19132, traducidos a Java en el proxy.
    "https://cdn.modrinth.com/data/wKkoqHrH/versions/t0U0bJAP/Geyser-Velocity.jar",
    # Velocity no tiene API de marcadores: sin esto TAB no ordena por rango, ni pone prefijos sobre la
    # cabeza, ni muestra el ping en la lista (VelocityScoreboardAPI, Apache-2.0, del autor de TAB).
    "https://cdn.modrinth.com/data/geXu0xsn/versions/8bShOuaK/VelocityScoreboardAPIv%202.1.1.jar",
    # Lista de jugadores (Tab) de toda la red, con rangos (TAB, Apache-2.0). Las réplicas se coordinan
    # por Redis. Configuración en stack/plantillas/tab.
    "https://cdn.modrinth.com/data/gG7VFbG0/versions/UDraViyI/TAB%20v6.2.0.jar",
    # Mantenimiento (Maintenance, GPL-3.0): cerrar toda la red o un servidor con mensaje propio en la lista de
    # servidores, temporizador y lista blanca (/maintenance). Las réplicas comparten el estado por Redis.
    "https://cdn.modrinth.com/data/VCAqN1ln/versions/qRSrfs7M/Maintenance-Velocity-5.1.0.jar",
  ]
  # Con la imagen precargada los plugins ya están adentro (mismo nombre de archivo que la URL).
  plugins = {
    for k, p in local.propio : k => [
      for url in concat(local.plugins_comunes, try(p.plugins, [])) :
      var.imagen_paper.precargada ? "/opt/mcnet/plugins/${basename(url)}" : url
    ]
  }

  propio = { for k, _ in var.servidores : k => yamldecode(file("${path.module}/valores/${k}.yaml")) }

  # NPCs de FancyNpcs declarados en valores/<servidor>.yaml (clave npcs), en el formato de su npcs.yml.
  # Se montan como archivo y no se crean por RCON: FancyNpcs recarga npcs.yml 5 s después de activarse
  # y descarta lo que se haya creado antes. El id es fijo (uuidv5 del servidor y el nombre).
  npcs_yml = {
    for k, p in local.propio : k => yamlencode({
      npcs = {
        for n, v in p.npcs : uuidv5("url", "https://mcnet/${k}/npc/${n}") => {
          name                 = n
          creator              = "00000000-0000-0000-0000-000000000000"
          displayName          = v.texto
          type                 = "PLAYER"
          location             = { world = "world", x = v.en[0], y = v.en[1], z = v.en[2], yaw = v.en[3], pitch = 0 }
          showInTab            = false
          spawnEntity          = true
          collidable           = true
          glowing              = try(v.brillo, null) != null
          glowingColor         = try(v.brillo, "white")
          turnToPlayer         = true
          turnToPlayerDistance = 8
          interactionCooldown  = 0
          scale                = 1
          visibility_distance  = -1
          visibility           = "ALL"
          skin                 = { mirrorSkin = false }
          # Cada acción es "tipo valor" (send_to_server lobby, console_command give {player} bow, ...).
          actions = { ANY_CLICK = {
            for i, a in v.acciones : tostring(i + 1) => { action = split(" ", a)[0], value = trimprefix(a, "${split(" ", a)[0]} ") }
          } }
        }
      }
    }) if try(p.npcs, null) != null
  }

  # Mensaje al entrar a cada servidor: título, las líneas de la clave bienvenida de valores/<servidor>.yaml
  # y los comandos de toda la red. Una línea es texto o { comando, texto }; el comando se puede clickear
  # y queda escrito en el chat. Sin comillas en los textos (van dentro de SNBT).
  comandos_red = [
    { comando = "/lobby", texto = "volver al lobby (también /hub)" },
    { comando = "/server <nombre>", texto = "ir directo a: ${join(", ", sort(keys(var.servidores)))}" },
    { comando = "/msg <jugador> <mensaje>", texto = "mensaje privado a alguien de este servidor" },
  ]
  lineas_bienvenida = {
    for k, p in local.propio : k => concat(
      ["[{text:\"RED MINECRAFT\",color:\"gold\",bold:true},{text:\"  ${try(p.motd, k)}\",color:\"white\",bold:true}]"],
      [for l in concat(try(p.bienvenida, []), ["Comandos de la red:"], local.comandos_red) :
        try(l.comando, null) == null ? "{text:\"${l}\",color:\"gray\"}" : join("", [
          "[{text:\"  \"},{text:\"${l.comando}\",color:\"yellow\",",
          # Al hacer clic queda escrito sin los <argumentos>, listo para completar.
          "click_event:{action:\"suggest_command\",command:\"${split(" <", l.comando)[0]}${strcontains(l.comando, " <") ? " " : ""}\"},",
          "hover_event:{action:\"show_text\",value:\"Clic para escribirlo\"}},{text:\"  ${l.texto}\",color:\"gray\"}]",
        ])
      ],
    )
  }
  # Lo muestra una cadena de bloques de comandos bajo el mundo (x 0, y -60, desde z 0). El primero marca
  # con 1 a quien entra por primera vez; a quien vuelve lo marca la estadística leave_game (salir del
  # servidor, también al pasar a otro por el proxy). Cada bloque siguiente manda una línea a los marcados
  # y el último los pone en 0. Una línea por bloque: RCON no acepta comandos de más de 1446 bytes.
  # El bloque que la dispara (z 0) va al final: con el despertador, el jugador entra apenas el servidor responde,
  # mientras RCON todavía arma la cadena, y una cadena a medias (sin el bloque que pone en 0) repetía la
  # bienvenida en cada tick (17 veces, medido en k3d el 14/10/2026).
  rcon_bienvenida = {
    for k, lineas in local.lineas_bienvenida : k => join("\n", concat(
      [
        "scoreboard objectives add mcnet_salio minecraft.custom:minecraft.leave_game",
        # Sin esto, cada ejecución de un bloque de comandos queda en el log (y en Loki).
        "gamerule command_block_output false",
        "forceload add 0 0 0 31",
        "fill 0 -60 0 0 -60 31 air replace repeating_command_block",
        "fill 0 -60 0 0 -60 31 air replace chain_command_block",
      ],
      [for i, l in lineas : "setblock 0 -60 ${i + 1} chain_command_block[facing=south]{auto:1b,Command:'tellraw @a[scores={mcnet_salio=1..}] ${l}'}"],
      ["setblock 0 -60 ${length(lineas) + 1} chain_command_block[facing=south]{auto:1b,Command:'scoreboard players set @a[scores={mcnet_salio=1..}] mcnet_salio 0'}"],
      ["setblock 0 -60 0 repeating_command_block[facing=south]{auto:1b,Command:'execute as @a unless score @s mcnet_salio matches 0.. run scoreboard players set @s mcnet_salio 1'}"],
    ))
  }

  # Rendimiento: claves de los YAML de Paper, Spigot y Bukkit que cambian en todos los servidores. Cada servidor
  # suma o pisa las suyas en valores/<servidor>.yaml (ajustes); server.properties va por variables (env). Ver
  # valores/README.md e infra/README.md (Rendimiento).
  ajustes_comunes = {
    "config/paper-world-defaults.yml" = {
      # Sin entrar a chunks que no terminaron de cargar: si no, el servidor los carga dentro del tick y los TPS caen.
      # https://paper-chan.moe/paper-optimization/
      "chunks.prevent-moving-into-unloaded-chunks" = true
    }
  }
  archivos_ajustables = ["config/paper-world-defaults.yml", "spigot.yml", "bukkit.yml"]
  ajustes = { for k, p in local.propio : k => {
    for f in local.archivos_ajustables : f => merge(try(local.ajustes_comunes[f], {}), try(p.ajustes[f], {}))
  } }
  # Parches que la imagen aplica en cada arranque (PATCH_DEFINITIONS): Velocity en paper-global.yml y los ajustes,
  # clave por clave ($set). En un disco nuevo los archivos ya existen: la imagen precargada trae los de Paper, Bukkit
  # y Spigot (infra/imagenes/paper); si no existieran, la imagen saltea el parche.
  parches = { for k, a in local.ajustes : k => jsonencode({
    patches = concat(
      [{
        file = "/data/config/paper-global.yml"
        ops = [
          { "$set" = { path = "$.proxies.velocity.enabled", value = true } },
          { "$set" = { path = "$.proxies.velocity.online-mode", value = var.online_mode } },
        ]
      }],
      [for f, claves in a : {
        file = "/data/${f}"
        ops  = [for clave, valor in claves : { "$set" = { path = "$.${clave}", value = valor } }]
      } if length(claves) > 0],
    )
  }) }

  # Archivos que se montan en cada servidor: clave del ConfigMap => ruta en el contenedor y contenido
  # (archivos del repo, el npcs.yml generado y los parches).
  archivos = {
    for k, p in local.propio : k => merge(
      {
        for ruta, origen in try(p.archivos, {}) : replace(trimprefix(ruta, "/"), "/", "_") => {
          ruta      = ruta
          contenido = file("${path.module}/${origen}")
        }
      },
      contains(keys(local.npcs_yml), k) ? { "plugins_FancyNpcs_npcs.yml" = { ruta = "/plugins/FancyNpcs/npcs.yml", contenido = local.npcs_yml[k] } } : {},
      { "mcnet-parches.json" = { ruta = "/patches/mcnet.json", contenido = local.parches[k] } },
      # Exportador de métricas: el PodMonitor lee el puerto "metricas" (9940).
      { "plugins_PrometheusExporter_config.yml" = {
        ruta      = "/plugins/PrometheusExporter/config.yml"
        contenido = "host: 0.0.0.0\nport: 9940\n"
      } },
    )
  }

  # Copia los artefactos (mapa, addon) al disco del servidor antes de arrancar.
  # jsonencode/jsondecode: las dos ramas tienen formas distintas (readOnly sería texto si no).
  init_artefactos = {
    for k, p in local.propio : k => jsondecode(var.artefactos.modo == "s3" ? jsonencode({
      name  = "artefactos"
      image = local.imagen_aws
      command = ["sh", "-ec", join("\n", [
        for destino, clave in try(p.artefactos, {}) :
        "mkdir -p \"$(dirname ${destino})\" && aws s3 cp --only-show-errors --region ${var.artefactos.region} s3://${var.artefactos.bucket}/${clave} ${destino}"
      ])]
      volumeMounts = [{ name = "datadir", mountPath = "/data" }]
      }) : jsonencode({
      name  = "artefactos"
      image = local.imagen_busybox
      command = ["sh", "-ec", join("\n", [
        for destino, clave in try(p.artefactos, {}) :
        "mkdir -p \"$(dirname ${destino})\" && cp /externos/${basename(clave)} ${destino}"
      ])]
      volumeMounts = [{ name = "datadir", mountPath = "/data" }, { name = "externos", mountPath = "/externos", readOnly = true }]
    }))
  }

  # Sidecar mc-backup del chart (survival): usa la contraseña de RCON del servidor.
  respaldo = merge({
    enabled          = true
    image            = { repository = "itzg/mc-backup", tag = "2026.9.2" }
    initialDelay     = "5m"
    backupInterval   = "1h"
    pruneBackupsDays = 7
    backupMethod     = "tar"
    # Además de lo que excluye el chart: los archivos con la contraseña de RCON y el secreto de Velocity, y la
    # configuración de Plan (hasta el 14/10/2026 llevaba la contraseña de la base; ahora va por variable de
    # entorno). La imagen y Plan los regeneran al arrancar, así que restaurar no los necesita. Tampoco el mundo
    # anterior que deja restaurar.sh (world.antes-<fecha>).
    excludes    = "*.jar,cache,logs,.rcon-cli.env,.rcon-cli.yaml,server.properties,paper-global.yml,plugins/Plan/config.yml,*.antes-*"
    persistence = { backupDir = { enabled = true, Size = "10Gi" } }
    # El chart pide 500m y 512Mi: sumado al servidor (1,5 vCPU), el survival no entraba en un nodo de 2 vCPU y
    # Auto Mode le daba uno de 4. Un tar por hora necesita mucho menos; sin límite de CPU, usa la que sobre.
    resources = { requests = { cpu = "100m", memory = "128Mi" }, limits = { memory = "512Mi" } }
    }, jsondecode(var.respaldo_s3 == null ? "{}" : jsonencode({
      # A S3 (rclone con Pod Identity: env_auth sin credenciales en el archivo). El tar se arma en un volumen temporal.
      # no_check_bucket: el permiso es solo sobre el prefijo, así que rclone no puede ver el bucket e intentaría
      # crearlo; fuera de us-east-1 eso falla (IllegalLocationConstraintException, ensayo del 15/10/2026) y no sube.
      backupMethod  = "rclone"
      rcloneRemote  = "s3"
      rcloneDestDir = "${var.respaldo_s3.bucket}/${var.respaldo_s3.prefijo}"
      rcloneConfig  = "[s3]\ntype = s3\nprovider = AWS\nenv_auth = true\nregion = ${var.respaldo_s3.region}\nno_check_bucket = true\n"
      persistence   = { backupDir = { enabled = false } }
  })))

  # Despertador (var.despertador): el jar va en un ConfigMap y la imagen copia /plugins al proxy. Solo puede
  # escalar los mundos que duermen (todos menos el lobby).
  despertador_jar    = "${path.module}/../../plugins/despertador/despertador.jar"
  mundos_que_duermen = sort([for k in keys(var.servidores) : k if !startswith(k, "lobby")])
  despertador_env = !var.despertador.activo ? {} : {
    DESPERTADOR_INACTIVIDAD_MINUTOS   = tostring(var.despertador.inactividad_minutos)
    DESPERTADOR_ESPERA_MAXIMA_MINUTOS = tostring(var.despertador.espera_maxima_minutos)
    # El survival tampoco: su mapa web (falla http-mapa) tiene que responder siempre.
    DESPERTADOR_NO_DUERMEN = "lobby,survival"
    DESPERTADOR_NOMBRES    = "minijuego=Parkour,pvp=PvP"
  }

  # Las réplicas del proxy, una por nodo (ver helm_release.proxy).
  proxy_por_nodo = {
    labelSelector = { matchLabels = { app = local.servicio_proxy } }
    topologyKey   = "kubernetes.io/hostname"
  }

  # El chart minecraft-proxy fija el contenedor (y sus sondas) en 25577; el Service publica 25565.
  hub_json = jsonencode({
    hubServerName             = "lobby"
    transferMessage           = "Volviendo al lobby..."
    alreadyConnectedMessage   = "Ya estás en el lobby."
    serverNotAvailableMessage = "El lobby no está disponible."
  })

  # Maintenance: su config.yml completo (lee las claves sin valores por defecto). Con Redis, el estado (red o
  # servidores en mantenimiento, lista blanca) vive ahí: lo comparten las dos réplicas y sobrevive a sus
  # reinicios. Ojo: el config.yml que trae la 5.1.0 dice "enables" en la sección redis, pero el código lee
  # "enabled" (SettingsProxy). La contraseña la pone la imagen al copiar /config (${CFG_REDIS_PASSWORD}).
  # https://github.com/kennytv/Maintenance/blob/main/core-proxy/src/main/java/eu/kennytv/maintenance/core/proxy/SettingsProxy.java
  maintenance_yml = yamlencode({
    language                    = "es"
    maintenance-enabled         = false
    active-mode                 = "default"
    active-reason               = ""
    proxied-maintenance-servers = {}
    # A dónde van los jugadores de un servidor que entra en mantenimiento (las réplicas del lobby, si hay).
    fallback       = local.try_inicial
    waiting-server = ""
    ping-message = {
      enabled                        = true
      messages                       = { default = ["<red>Red en mantenimiento<br><gray>Volvemos en unos minutos"] }
      enable-timer-specific-messages = true
      timer-messages                 = { default = ["<red>Red en mantenimiento<br><gray>Volvemos en <yellow>%TIMER%"] }
    }
    player-count-message = {
      enabled                       = true
      messages                      = { default = "<dark_red>Mantenimiento" }
      enable-timer-specific-message = false
      timer-messages                = { default = "<dark_red>Vuelve en <yellow>%TIMER%" }
    }
    player-list-hover-message = {
      enabled                       = true
      messages                      = { default = "<red>En mantenimiento" }
      enable-timer-specific-message = false
      timer-messages                = { default = "<red>Vuelve en <yellow>%TIMER%" }
    }
    commands-on-maintenance-enable         = []
    commands-on-maintenance-disable        = []
    commands-on-single-maintenance-enable  = { all = [] }
    commands-on-single-maintenance-disable = { all = [] }
    custom-maintenance-icon                = false
    send-join-notification                 = false
    kick-online-players                    = true
    fallback-to-offline-uuid               = false
    continue-endtimer-after-restart        = { enabled = false, end = 0 }
    timer-broadcast-for-seconds            = [1200, 900, 600, 300, 120, 60, 30, 20, 10, 5, 4, 3, 2, 1]
    webhook = {
      enabled        = false
      enabled-events = ["maintenance_status", "starttimer_started", "endtimer_started"]
      url            = ""
      username       = "Maintenance"
      avatar-url     = ""
    }
    redis          = { enabled = true, uri = local.redis_url }
    update-checks  = false
    config-version = 11
  })

  # Heap de cada servidor: % del límite del contenedor (el del perfil).
  heap = { for k, v in var.servidores : k => "${coalesce(var.perfiles[v.perfil].heap_porcentaje, var.heap_porcentaje)}%" }
  # Dirección de cada servidor para Velocity: su Service.
  host_velocity = { for n in concat(keys(var.servidores), [for r in local.replicas_sueltas : r.nombre]) : n => n }
  # Réplicas de los servidores con más de una: lobby-0, lobby-1, ...
  replicas_sueltas = flatten([
    for k, v in var.servidores : [for i in range(v.replicas) : { servidor = k, nombre = "${k}-${i}" }] if v.replicas > 1
  ])
  # Primer servidor al entrar: cada réplica del lobby por separado, para que Velocity pase a la
  # siguiente si una no responde.
  try_inicial = var.servidores["lobby"].replicas > 1 ? [for i in range(var.servidores["lobby"].replicas) : "lobby-${i}"] : ["lobby"]

  velocity_toml = <<-EOT
    config-version = "2.9"
    bind = "0.0.0.0:25577"
    motd = "<#09add3>Red Minecraft"
    show-max-players = 100
    online-mode = ${var.online_mode}
    player-info-forwarding-mode = "modern"
    forwarding-secret-file = "forwarding.secret"

    [ping-passthrough]
    version = false
    players = false
    description = false
    favicon = false
    modinfo = false

    [servers]
    %{for k in sort(keys(var.servidores))~}
    ${k} = "${local.host_velocity[k]}:25565"
    %{endfor~}
    %{for r in local.replicas_sueltas~}
    ${r.nombre} = "${local.host_velocity[r.nombre]}:25565"
    %{endfor~}
    try = ${jsonencode(local.try_inicial)}

    [forced-hosts]

    [advanced]
    haproxy-protocol = ${var.haproxy_protocol}
    # Sin límite de entradas por IP (por defecto, una cada 3 s): en la oficina todos salen por la misma IP pública
    # y al empezar entran juntos. Con 25 bots desde una IP, 8 quedaron afuera ("You are logging in too fast", k3d,
    # 14/10/2026). https://docs.papermc.io/velocity/configuration
    login-ratelimit = 0
    # Dentro del clúster una conexión sana tarda milisegundos: 2 s alcanza y acelera el paso a la otra réplica.
    connection-timeout = 2000
    # Necesario para que los NPCs del lobby manden jugadores a otro servidor.
    bungee-plugin-message-channel = true
    # Si un servidor se cae, el jugador vuelve al lobby en lugar de quedar desconectado.
    failover-on-unexpected-server-disconnect = true
  EOT
}

locals {
  ns_q = "namespace=\"${local.ns}\""

  # Alertas iniciales (umbrales a calibrar). Las críticas y altas irían a la guardia del MSP.
  alertas = [
    {
      # mc-backup termina si no puede entrar por RCON (5 reintentos cada 10 s) y Kubernetes lo reinicia: sin copias.
      alert       = "RespaldoFallando"
      expr        = "increase(kube_pod_container_status_restarts_total{${local.ns_q}, container=~\".*-mc-backup\"}[30m]) > 0"
      for         = "1m"
      labels      = { severity = "high" }
      annotations = { summary = "{{ $labels.pod }}: el respaldo se reinicia y no genera copias", description = "Revisar el log del contenedor de respaldo (mc-backup)." }
    },
    {
      alert = "ServidorNoResponde"
      # Sin los mundos dormidos a propósito (despertador: StatefulSet en 0).
      expr        = "minecraft_status_healthy == 0 unless on (server_host) label_replace(kube_statefulset_replicas{${local.ns_q}} == 0, \"server_host\", \"$1\", \"statefulset\", \"(.*)\")"
      for         = "2m"
      labels      = { severity = "critical" }
      annotations = { summary = "{{ $labels.server_host }} no responde al ping del protocolo", description = "Revisar el pod, sus logs y si la red de Kubernetes llega al servidor." }
    },
    {
      alert       = "ServidorSinReplicasListas"
      expr        = "kube_statefulset_status_replicas_ready{${local.ns_q}} < kube_statefulset_replicas{${local.ns_q}}"
      for         = "5m"
      labels      = { severity = "high" }
      annotations = { summary = "{{ $labels.statefulset }}: hay réplicas sin arrancar", description = "Puede faltar un nodo libre (un servidor por nodo) o el pod falla al arrancar." }
    },
    {
      alert       = "ProxyDegradado"
      expr        = "kube_deployment_status_replicas_available{${local.ns_q},deployment=\"${local.servicio_proxy}\"} < kube_deployment_spec_replicas{${local.ns_q},deployment=\"${local.servicio_proxy}\"}"
      for         = "2m"
      labels      = { severity = "high" }
      annotations = { summary = "El proxy tiene menos réplicas disponibles que las pedidas", description = "Los jugadores entran por las réplicas que quedan; si llega a 0, nadie puede entrar." }
    },
    {
      alert       = "TPSBajo"
      expr        = "mc_tps < 18"
      for         = "5m"
      labels      = { severity = "medium" }
      annotations = { summary = "{{ $labels.servidor }} corre a {{ $value | printf \"%.1f\" }} TPS", description = "Revisar entidades, chunks cargados y CPU sobre el límite." }
    },
    # Señales de "hay que escalar" (perfil siguiente). La memoria del contenedor no sirve: con Aikar el
    # heap se reserva entero al arrancar y el contenedor siempre se ve alto. Lo que importa es el heap usado.
    {
      alert       = "TickCercaDelLimite"
      expr        = "100 * mc_tick_duration_average / 5e7 > 60"
      for         = "3m"
      labels      = { severity = "medium", accion = "escalar" }
      annotations = { summary = "{{ $labels.servidor }} usa el {{ $value | printf \"%.0f\" }} % del presupuesto del tick", description = "Antes de que baje el TPS: pasar al perfil siguiente (runbook de escalado vertical) o reducir la carga." }
    },
    {
      alert       = "HeapCercaDelLimite"
      expr        = "(sum by (servidor) (mc_jvm_memory{type=\"allocated\"}) - sum by (servidor) (mc_jvm_memory{type=\"free\"})) / sum by (servidor) (mc_jvm_memory{type=\"max\"}) > 0.85"
      for         = "3m"
      labels      = { severity = "medium", accion = "escalar" }
      annotations = { summary = "{{ $labels.servidor }} usa el {{ $value | humanizePercentage }} del heap", description = "Con más jugadores o chunks cargados se va a quedar sin memoria: pasar al perfil siguiente." }
    },
    {
      alert       = "MemoriaAlLimite"
      expr        = "sum by (pod, container) (container_memory_working_set_bytes{${local.ns_q},container!=\"\"}) / sum by (pod, container) (kube_pod_container_resource_limits{${local.ns_q},resource=\"memory\"}) > 0.95"
      for         = "5m"
      labels      = { severity = "medium" }
      annotations = { summary = "{{ $labels.pod }} usa más del 95 % de su límite de memoria", description = "Cerca del límite, el kernel lo mata (OOMKilled)." }
    },
    {
      alert       = "ContenedorReiniciado"
      expr        = "increase(kube_pod_container_status_restarts_total{${local.ns_q}}[10m]) > 0"
      labels      = { severity = "high" }
      annotations = { summary = "{{ $labels.pod }}/{{ $labels.container }} se reinició", description = "Ver el motivo con kubectl describe pod (OOMKilled, error al arrancar, sonda fallida)." }
    },
    {
      alert       = "TerminadoPorMemoria"
      expr        = "kube_pod_container_status_last_terminated_reason{${local.ns_q},reason=\"OOMKilled\"} > 0 and on (pod, container) increase(kube_pod_container_status_restarts_total{${local.ns_q}}[10m]) > 0"
      labels      = { severity = "high" }
      annotations = { summary = "{{ $labels.pod }} fue terminado por falta de memoria", description = "El límite del contenedor es menor que lo que usa la JVM (heap + ~50 %)." }
    },
    {
      alert       = "MetricasCaidas"
      expr        = "up{job=~\"paper|mc-monitor\"} == 0"
      for         = "2m"
      labels      = { severity = "medium" }
      annotations = { summary = "Prometheus no llega a las métricas de {{ $labels.servidor }}{{ $labels.pod }}", description = "Revisar el puerto de métricas y el PodMonitor." }
    },
    # Auto Mode marca con este taint el nodo que va a sacar. Con pods del juego adentro y durante el evento (no
    # consolida nodos con pods ni los renueva por AMI), es una interrupción de spot. Sigue activa 15 min para que
    # se vea aunque el nodo ya no exista. Pods del último minuto: el desalojo puede tardar segundos y la muestra
    # del taint llegar cuando ya se fueron (pasó con el proxy en la prueba del 13/10); un nodo vacío que se
    # consolida lleva 2 minutos sin pods. Auto Mode usa el mismo taint que Karpenter (confirmado el 13/10/2026).
    # https://karpenter.sh/docs/concepts/disruption/
    {
      alert       = "NodoReemplazadoPorAWS"
      expr        = "max_over_time((kube_node_spec_taint{key=\"karpenter.sh/disrupted\"} and on (node) max_over_time(kube_pod_info{${local.ns_q}}[1m]))[15m:30s])"
      labels      = { severity = "info" }
      annotations = { summary = "AWS está reemplazando el nodo {{ $labels.node }}", description = "Lo más probable, una interrupción de spot: lo que corría ahí se reinicia en otro nodo en unos minutos y los jugadores de ese servidor pasan al lobby. No es parte del ejercicio." }
    },
  ]
}

resource "random_password" "juego" {
  for_each = toset(["forwarding", "rcon", "db", "db-root", "redis"])
  length   = 32
  special  = false
}

# Base del namespace: secretos, cuentas de servicio y configuración común.
resource "helm_release" "juego_base" {
  namespace        = local.ns
  create_namespace = true
  name             = "juego-base"
  repository       = "https://bedag.github.io/helm-charts"
  chart            = "raw"
  version          = "2.0.2"

  values = [yamlencode({
    resources = concat(
      [
        {
          apiVersion = "v1"
          kind       = "Secret"
          metadata   = { name = "mcnet-secretos" }
          stringData = merge(
            {
              "forwarding-secret" = random_password.juego["forwarding"].result
              "rcon-password"     = random_password.juego["rcon"].result
              "db-nombre"         = var.base_datos.nombre
              "db-usuario"        = var.base_datos.usuario
              # Con base o Redis externos, la contraseña que trae quien llama (en EKS, de Secrets Manager).
              "db-password"    = var.base_datos.interna ? random_password.juego["db"].result : var.secretos_externos.base_datos
              "redis-password" = var.redis.interna ? random_password.juego["redis"].result : var.secretos_externos.redis
            },
            var.base_datos.interna ? { "db-root-password" = random_password.juego["db-root"].result } : {},
          )
        },
        {
          apiVersion = "v1"
          kind       = "ConfigMap"
          metadata   = { name = "mcnet-config" }
          data = {
            "hub.json"        = local.hub_json
            "geyser.yml"      = local.geyser_yml
            "tab.yml"         = local.tab_yml
            "tab-groups.yml"  = local.tab_groups_yml
            "maintenance.yml" = local.maintenance_yml
            # Traducción corregida (tildes y frases en inglés); el plugin no la pisa si ya existe.
            "maintenance-es.yml" = file("${path.module}/../../../stack/plantillas/maintenance/language-es.yml")
          }
        },
      ],
      [for k, _ in var.servidores : {
        apiVersion = "v1"
        kind       = "ServiceAccount"
        metadata   = { name = k }
      }],
      # Un Service por réplica de los servidores replicados, para que Velocity pueda probar la siguiente
      # si una no contesta (el Service común sigue mandando a un pod muerto ~1 min si cae su nodo).
      [for r in local.replicas_sueltas : {
        apiVersion = "v1"
        kind       = "Service"
        metadata   = { name = r.nombre }
        spec = {
          selector = { "statefulset.kubernetes.io/pod-name" = r.nombre }
          ports    = [{ name = "minecraft", port = 25565, targetPort = 25565 }]
        }
      }],
      # Ante un drenado de nodo (actualización, consolidación) siempre queda al menos una réplica.
      [for nombre, selector in merge(
        { proxy = { app = local.servicio_proxy } },
        { for k, v in var.servidores : k => { "mcnet/servidor" = k } if v.replicas > 1 },
        ) : {
        apiVersion = "policy/v1"
        kind       = "PodDisruptionBudget"
        metadata   = { name = nombre }
        spec       = { minAvailable = 1, selector = { matchLabels = selector } }
      }],
      # Redis interno: la contraseña se agrega al redis.conf del chart (extraSecretRedisConfigs).
      [for r in [{
        apiVersion = "v1"
        kind       = "Secret"
        metadata   = { name = "mcnet-redis-conf" }
        stringData = { "auth.conf" = "requirepass ${random_password.juego["redis"].result}\n" }
      }] : r if var.redis.interna],
      # Base externa con TLS: su CA, para LuckPerms.
      [for r in [{
        apiVersion = "v1"
        kind       = "ConfigMap"
        metadata   = { name = "mcnet-db-ca" }
        data       = { "ca.pem" = var.base_datos.ca_pem }
        binaryData = { "ca.p12" = var.base_datos.ca_pkcs12 }
      }] : r if local.db_tls],
      # Despertador: el plugin, la cuenta de servicio del proxy y permiso para escalar solo los mundos que duermen.
      # for con filtro: un condicional no admite una lista vacía contra objetos de formas distintas.
      [for r in [
        {
          apiVersion = "v1"
          kind       = "ConfigMap"
          metadata   = { name = "mcnet-despertador" }
          binaryData = { "despertador.jar" = filebase64(local.despertador_jar) }
        },
        { apiVersion = "v1", kind = "ServiceAccount", metadata = { name = "proxy" } },
        {
          apiVersion = "rbac.authorization.k8s.io/v1"
          kind       = "Role"
          metadata   = { name = "despertador" }
          rules = [{
            apiGroups     = ["apps"]
            resources     = ["statefulsets/scale"]
            resourceNames = local.mundos_que_duermen
            verbs         = ["get", "patch"]
          }]
        },
        {
          apiVersion = "rbac.authorization.k8s.io/v1"
          kind       = "RoleBinding"
          metadata   = { name = "despertador" }
          roleRef    = { apiGroup = "rbac.authorization.k8s.io", kind = "Role", name = "despertador" }
          subjects   = [{ kind = "ServiceAccount", name = "proxy", namespace = local.ns }]
        },
      ] : r if var.despertador.activo],
    )
  })]

}

resource "helm_release" "proxy" {
  namespace  = local.ns
  name       = "proxy"
  repository = "https://itzg.github.io/minecraft-server-charts"
  chart      = "minecraft-proxy"
  version    = "3.10.0"

  values = [yamlencode(merge({ nodeSelector = var.colocacion.selector_sistema }, {
    replicaCount = var.proxy_replicas
    # Hash de la configuración: si cambia, Kubernetes renueva los pods (un ConfigMap solo no los reinicia).
    podAnnotations = { "mcnet/config-sha" = sha1(join("", concat(
      [local.velocity_toml, local.hub_json, local.geyser_yml, local.tab_yml, local.tab_groups_yml, local.maintenance_yml, file("${path.module}/../../../stack/plantillas/maintenance/language-es.yml"), jsonencode(local.despertador_env)],
      var.despertador.activo ? [filesha1(local.despertador_jar)] : [],
    ))) }
    # Réplicas en nodos distintos: si se cae un nodo, se sigue entrando por la otra. Como preferencia no
    # alcanza en EKS: lo que piden entra en el nodo de sistema que ya existe, el scheduler pone las dos ahí y
    # Auto Mode no crea otro. Obligatorio, al cambiar la configuración el pod nuevo espera un tercer nodo
    # (~1-2 min) que Auto Mode crea y después quita vacío. jsonencode/jsondecode: las ramas tienen formas distintas.
    affinity = {
      podAntiAffinity = jsondecode(var.colocacion.proxy_en_nodos_distintos ? jsonencode({
        requiredDuringSchedulingIgnoredDuringExecution = [local.proxy_por_nodo]
        }) : jsonencode({
        preferredDuringSchedulingIgnoredDuringExecution = [{ weight = 100, podAffinityTerm = local.proxy_por_nodo }]
      }))
    }
    # Imagen precargada (infra/imagenes/proxy): Velocity, plugins y librerías adentro, arranca sin internet. Sin ella,
    # la de itzg baja todo en cada arranque. pullPolicy no tiene efecto: el chart fija imagePullPolicy: Always.
    image = var.imagen_proxy == null ? { repository = "itzg/mc-proxy", tag = "2026.9.2-java25", pullPolicy = "IfNotPresent" } : {
      repository = var.imagen_proxy.repository, tag = var.imagen_proxy.tag, pullPolicy = "IfNotPresent"
    }
    resources = {
      # Velocity + Geyser (traduce Bedrock a Java) + LuckPerms.
      requests = { cpu = "500m", memory = var.proxy_memoria.contenedor }
      limits   = { cpu = "1", memory = var.proxy_memoria.contenedor }
    }
    minecraftProxy = {
      # Con la imagen precargada, CUSTOM con el jar de la imagen (VELOCITY consulta la API de PaperMC en cada arranque).
      type                             = var.imagen_proxy == null ? "VELOCITY" : "CUSTOM"
      velocityVersion                  = "4.2.0"
      jarFile                          = var.imagen_proxy == null ? null : "/opt/mcnet/velocity.jar"
      onlineMode                       = var.online_mode
      memory                           = var.proxy_memoria.heap
      serviceType                      = var.proxy_tipo_servicio
      plugins                          = var.imagen_proxy == null ? local.plugins_proxy : []
      configFilePath                   = "/server/velocity.toml"
      config                           = local.velocity_toml
      velocityForwardingSecret         = random_password.juego["forwarding"].result
      velocityForwardingSecretFilePath = "/server/forwarding.secret"
      extraPorts = [{
        name          = "bedrock"
        containerPort = local.puerto_bedrock
        protocol      = "UDP"
        # En el mismo Service que Java (un LoadBalancer con TCP 25565 y UDP 19132).
        service = { enabled = true, embedded = true, port = local.puerto_bedrock }
        ingress = { enabled = false } # el chart falla si falta, aunque no se use
      }]
    }
    extraEnv = merge(var.imagen_proxy == null ? { VELOCITY_BUILD_ID = "30" } : {}, {
      LUCKPERMS_SERVER = "proxy"
      # Flags que recomienda Velocity (G1 ajustado a su carga; MaxInlineLevel mejora el rendimiento en general).
      # La imagen los pone antes de -Xms/-Xmx. https://docs.papermc.io/velocity/tuning
      JVM_XX_OPTS = "-XX:+UseG1GC -XX:G1HeapRegionSize=4M -XX:+UnlockExperimentalVMOptions -XX:+ParallelRefProcEnabled -XX:+AlwaysPreTouch -XX:MaxInlineLevel=15"
      }, local.luckperms_env, {
      # El proxy no guarda nada propio: lo de /config siempre pisa lo que haya escrito un plugin. Con la
      # copia por fecha, una réplica reiniciada arrancó con un config.yml de TAB que no era el montado.
      SYNC_SKIP_NEWER_IN_DESTINATION = "false"
      # La imagen reemplaza ${CFG_*} en los archivos de /config al copiarlos (configuración de TAB).
      CFG_REDIS_PASSWORD = { valueFrom = { secretKeyRef = { name = "mcnet-secretos", key = "redis-password" } } }
    }, local.despertador_env)
    extraVolumes = concat([{
      volumeMounts = [
        { name = "mcnet-config", mountPath = "/config/plugins/velocity-hub/config.json", subPath = "hub.json" },
        { name = "mcnet-config", mountPath = "/config/plugins/Geyser-Velocity/config.yml", subPath = "geyser.yml" },
        { name = "mcnet-config", mountPath = "/config/plugins/tab/config.yml", subPath = "tab.yml" },
        { name = "mcnet-config", mountPath = "/config/plugins/tab/groups.yml", subPath = "tab-groups.yml" },
        { name = "mcnet-config", mountPath = "/config/plugins/maintenance/config.yml", subPath = "maintenance.yml" },
        { name = "mcnet-config", mountPath = "/config/plugins/maintenance/language-es.yml", subPath = "maintenance-es.yml" },
      ]
      volumes = [{ name = "mcnet-config", configMap = { name = "mcnet-config" } }]
      }], !var.despertador.activo ? [] : [{
      # La imagen copia /plugins a /server/plugins al arrancar.
      volumeMounts = [{ name = "despertador", mountPath = "/plugins/despertador.jar", subPath = "despertador.jar" }]
      volumes      = [{ name = "despertador", configMap = { name = "mcnet-despertador" } }]
    }], local.volumen_ca_db)
    # Cuenta de servicio con permiso para escalar los mundos. Por extraPodSpec: el chart 3.10.0 chequea
    # "serviceAcccoutName" (sic) y no pone serviceAccountName.
    extraPodSpec = !var.despertador.activo ? {} : { serviceAccountName = "proxy" }
  }))]

  lifecycle {
    precondition {
      condition     = strcontains(local.tab_yml, local.redis_url)
      error_message = "stack/plantillas/tab/config.yml ya no trae la dirección de Redis que el módulo reemplaza (local.redis_url_interna)."
    }
    precondition {
      condition     = strcontains(local.tab_yml, "placeholder-output-replacements: ${local.tab_reemplazos}")
      error_message = "stack/plantillas/tab/config.yml ya no trae \"placeholder-output-replacements: {}\", que el módulo reemplaza (local.tab_reemplazos)."
    }
  }

  depends_on = [helm_release.juego_base, helm_release.mariadb, helm_release.redis]
}

resource "helm_release" "servidor" {
  for_each = var.servidores

  namespace  = local.ns
  name       = each.key
  repository = "https://itzg.github.io/minecraft-server-charts"
  chart      = "minecraft"
  version    = "5.2.0"
  # Paper tarda en arrancar (descarga, plugins, migración del mapa): no bloquear el apply.
  wait = false

  values = [yamlencode({
    fullnameOverride = each.key
    replicaCount     = each.value.replicas
    # IfNotPresent: el chart trae Always, que consulta el registro en cada arranque (y falla con una
    # imagen cargada solo en el clúster, como la local). Las etiquetas son fijas, así que no hace falta.
    image                 = { repository = var.imagen_paper.repository, tag = var.imagen_paper.tag, pullPolicy = "IfNotPresent" }
    workloadAsStatefulSet = true
    strategyType          = "RollingUpdate" # el valor por defecto (Recreate) solo vale para Deployments

    resources = {
      requests = { cpu = var.perfiles[each.value.perfil].cpu_pedido, memory = var.perfiles[each.value.perfil].memoria }
      limits   = { cpu = var.perfiles[each.value.perfil].cpu, memory = var.perfiles[each.value.perfil].memoria }
    }

    # Un servidor por nodo: solo nodos de juego y nunca dos servidores juntos.
    nodeSelector = merge(var.colocacion.selector_juego, var.colocacion.nodo_propio ? { "mcnet/servidor" = each.key } : {})
    tolerations  = concat(var.colocacion.tolerancias_juego, var.perfiles[each.value.perfil].tolerancias)
    podLabels    = { "mcnet/rol" = "servidor", "mcnet/servidor" = each.key, "mcnet/perfil" = each.value.perfil }
    affinity = !var.colocacion.un_nodo_por_servidor ? {} : {
      podAntiAffinity = {
        requiredDuringSchedulingIgnoredDuringExecution = [{
          labelSelector = { matchLabels = { "mcnet/rol" = "servidor" } }
          topologyKey   = "kubernetes.io/hostname"
        }]
      }
    }
    extraPodSpec = {
      serviceAccountName = each.key
      # La imagen atrapa SIGTERM y guarda el mundo antes de salir; darle tiempo.
      terminationGracePeriodSeconds = "60" # el chart pasa extraPodSpec por tpl: tiene que ser texto
    }
    # Sin karpenter.sh/do-not-disrupt: los NodePools ya no mueven un servidor con jugadores (solo consolidan nodos
    # vacíos y no renuevan por AMI; vencen a los 14 días), y con spot la anotación juega en contra. En la primera
    # prueba (13/10/2026) dejó el desalojo esperando hasta 24 h: ante una interrupción real, AWS apaga el nodo a los
    # 2 minutos y el servidor muere sin guardar. Sin ella, Paper recibe SIGTERM, guarda (60 s de gracia) y vuelve en
    # el nodo nuevo (~75 s medidos). https://karpenter.sh/docs/concepts/disruption/
    podAnnotations = {
      # Hash de los archivos montados: si cambian, el pod se renueva.
      "mcnet/config-sha" = sha1(join("", [for c, f in local.archivos[each.key] : f.contenido]))
    }

    # La sonda de arranque mira cada 2 s (hasta 10 min: la primera migración del mapa del lobby es
    # lenta). Las otras arrancan después de ella: sin el retraso de 30 s del chart, el pod queda listo
    # apenas Paper responde.
    startupProbe   = { enabled = true, failureThreshold = 300, periodSeconds = 2 }
    readinessProbe = { initialDelaySeconds = 0, periodSeconds = 5 }
    livenessProbe  = { initialDelaySeconds = 0 }

    initContainers = length(try(local.propio[each.key].artefactos, {})) == 0 ? [] : [local.init_artefactos[each.key]]

    minecraftServer = {
      eula        = "TRUE"
      type        = "PAPER"
      version     = "26.2"
      memory      = ""    # el heap sale de MAX_MEMORY (porcentaje del límite del contenedor)
      onlineMode  = false # detrás del proxy; la autenticación la hace Velocity
      motd        = try(local.propio[each.key].motd, each.key)
      serviceType = "ClusterIP"
      pluginUrls  = local.plugins[each.key]
      rcon        = { enabled = true, existingSecret = "mcnet-secretos", secretKey = "rcon-password" }
      extraPorts = concat([{
        name          = "metricas"
        containerPort = 9940
        protocol      = "TCP"
        service       = { enabled = true, embedded = true, port = 9940 }
        }], [
        # Puertos propios del servidor (valores/<servidor>.yaml). Su Service <servidor>-<nombre> no lo arma el chart (no
        # deja elegir el targetPort): va en extraDeploy, más abajo.
        for nombre, pp in try(local.propio[each.key].puertos, {}) : {
          name          = nombre
          containerPort = pp.puerto
          protocol      = "TCP"
          service       = { enabled = false }
        }
      ])
    }

    extraEnv = merge(
      {
        PAPER_BUILD = "134"
        # Heap como porcentaje del límite: al cambiar de perfil, el heap acompaña solo.
        # (INIT_MEMORY y MAX_MEMORY tienen prioridad sobre MEMORY, que no se define.)
        # Un heap fijo mayor que el límite del contenedor, reservado entero al arrancar (AlwaysPreTouch), hace que el
        # kernel lo mate: reinicios cada vez más espaciados. Con un porcentaje del límite no pasa (la imagen usa
        # InitialRAMPercentage y la JVM no lo ocupa entero; probado en k3d el 14/10/2026).
        INIT_MEMORY     = local.heap[each.key]
        MAX_MEMORY      = local.heap[each.key]
        USE_AIKAR_FLAGS = "true"
        # La JVM dimensiona sus hilos con la CPU que ve al arrancar. Con arranque_rapido vería la CPU
        # aumentada y quedaría con hilos de más al volver al límite normal: se fija la del perfil.
        JVM_XX_OPTS       = "-XX:ActiveProcessorCount=${ceil(local.cpu_nucleos[each.value.perfil])}"
        TZ                = "America/Argentina/Buenos_Aires"
        PATCH_DEFINITIONS = "/patches/mcnet.json" # local.parches
        # La lista de plugins es la verdad: un jar que se saca de la lista se borra del disco al arrancar.
        # Profundidad 1: solo plugins/*.jar (los addons de BentoBox, en subcarpetas, quedan).
        REMOVE_OLD_MODS       = "true"
        REMOVE_OLD_MODS_DEPTH = "1"
        # Paper lee el secreto de forwarding de esta variable (además de paper-global.yml).
        PAPER_VELOCITY_SECRET = { valueFrom = { secretKeyRef = { name = "mcnet-secretos", key = "forwarding-secret" } } }
      },
      local.luckperms_env,
      { LUCKPERMS_SERVER = each.key },
      local.plan_env[each.key],
      {
        # Plan (plan_env): el nombre del servidor, uno por réplica (lobby-0, lobby-1), y la contraseña de la base.
        # jsonencode/jsondecode: las dos ramas tienen tipos distintos.
        PLAN_SERVER_SERVERNAME       = jsondecode(each.value.replicas > 1 ? jsonencode({ valueFrom = { fieldRef = { fieldPath = "metadata.name" } } }) : jsonencode(each.key))
        PLAN_DATABASE_MYSQL_PASSWORD = { valueFrom = { secretKeyRef = { name = "mcnet-secretos", key = "db-password" } } }
      },
      try(local.propio[each.key].env, {}),
      {
        ENABLE_COMMAND_BLOCK = "true"
        RCON_CMDS_STARTUP    = join("\n", compact([trimspace(try(local.propio[each.key].env.RCON_CMDS_STARTUP, "")), local.rcon_bienvenida[each.key]]))
      },
    )

    extraVolumes = concat(
      var.artefactos.modo != "local" || length(try(local.propio[each.key].artefactos, {})) == 0 ? [] : [{
        volumes = [{ name = "externos", hostPath = { path = var.artefactos.ruta_local, type = "Directory" } }]
      }],
      # Archivos montados (siempre hay: el conjunto de parches y el exportador de métricas).
      [{
        volumeMounts = [for clave, f in local.archivos[each.key] : { name = "archivos", mountPath = f.ruta, subPath = clave }]
        volumes      = [{ name = "archivos", configMap = { name = "mcnet-archivos-${each.key}" } }]
      }],
      local.volumen_ca_db,
    )

    persistence = {
      storageClass = var.storage_class
      dataDir      = { enabled = true, Size = each.value.disco }
    }

    # jsonencode/jsondecode: las dos ramas tienen formas distintas.
    # El ConfigMap con los archivos montados va con el release del servidor (no en juego_base): así sembrar o reparar
    # una falla de un servidor no reaplica los archivos de los demás ni deshace lo que arreglaron los equipos.
    extraDeploy = concat([{
      apiVersion = "v1"
      kind       = "ConfigMap"
      metadata   = { name = "mcnet-archivos-${each.key}" }
      data       = { for clave, f in local.archivos[each.key] : clave => f.contenido }
      }], [
      # Un Service por puerto propio (survival-mapa, lobby-plan), con el mismo nombre que armaba el chart. port: el que
      # nombra el Ingress (var.puerto_servicio_web si es web); targetPort: el del pod. Falla http-mapa: el del mapa manda
      # a otro puerto del pod, donde no escucha nadie, y el ALB responde 502.
      for nombre, pp in try(local.propio[each.key].puertos, {}) : {
        apiVersion = "v1"
        kind       = "Service"
        metadata   = { name = "${each.key}-${nombre}", labels = { app = "${each.key}-${nombre}" } }
        spec = {
          type     = try(pp.publico, false) ? var.tipo_servicio_web : "ClusterIP"
          selector = { app = each.key }
          ports = [{
            name       = nombre
            port       = try(pp.publico, false) && var.puerto_servicio_web != null ? var.puerto_servicio_web : pp.puerto
            targetPort = each.key == "survival" && nombre == "mapa" && var.fallas.http_mapa_puerto != null ? var.fallas.http_mapa_puerto : pp.puerto
            protocol   = "TCP"
          }]
        }
      }
    ])

    # jsonencode/jsondecode: las dos ramas tienen formas distintas.
    mcbackup = jsondecode(try(local.propio[each.key].respaldo, false) ? jsonencode(local.respaldo) : jsonencode({ enabled = false }))
  })]

  lifecycle {
    precondition {
      condition     = !anytrue([for f in values(local.archivos[each.key]) : strcontains(f.contenido, "{{")])
      error_message = "Los archivos de ${each.key} no pueden tener \"{{\": el chart pasa extraDeploy por tpl."
    }
    precondition {
      condition     = alltrue([for f in keys(try(local.propio[each.key].ajustes, {})) : contains(local.archivos_ajustables, f)])
      error_message = "valores/${each.key}.yaml: ajustes solo admite ${join(", ", local.archivos_ajustables)}."
    }
  }

  # La política de arranque rápido tiene que existir antes que los pods: el webhook actúa al crearlos.
  # LuckPerms no arranca sin su base de datos.
  depends_on = [helm_release.juego_base, helm_release.arranque_rapido_politica, helm_release.mariadb]
}

# Monitoreo del juego: deja las mismas etiquetas que en Docker Compose (job="paper", servidor,
# server_host), así el dashboard de stack/grafana sirve igual.
resource "helm_release" "juego_monitoreo" {
  count = var.monitoreo ? 1 : 0

  namespace  = local.ns
  name       = "juego-monitoreo"
  repository = "https://bedag.github.io/helm-charts"
  chart      = "raw"
  version    = "2.0.2"

  values = [yamlencode({
    resources = concat([for k, _ in var.servidores : {
      # Solo recomienda (no toca nada): el tamaño se cambia con el perfil, en una ventana elegida.
      apiVersion = "autoscaling.k8s.io/v1"
      kind       = "VerticalPodAutoscaler"
      metadata   = { name = k }
      spec = {
        targetRef      = { apiVersion = "apps/v1", kind = "StatefulSet", name = k }
        updatePolicy   = { updateMode = "Off" }
        resourcePolicy = { containerPolicies = [{ containerName = k, controlledResources = ["cpu", "memory"] }] }
      }
      } if var.vpa], [
      {
        apiVersion = "monitoring.coreos.com/v1"
        kind       = "PodMonitor"
        metadata   = { name = "servidores" }
        spec = {
          selector = { matchLabels = { "mcnet/rol" = "servidor" } }
          podMetricsEndpoints = [{
            port     = "metricas"
            interval = "15s"
            relabelings = [
              { sourceLabels = ["__meta_kubernetes_pod_label_mcnet_servidor"], targetLabel = "servidor" },
              { targetLabel = "job", replacement = "paper" },
            ]
          }]
        }
      },
      {
        apiVersion = "v1"
        kind       = "ConfigMap"
        metadata   = { name = "sonda-bedrock" }
        data       = { "sonda_bedrock.py" = file("${path.module}/sonda/sonda_bedrock.py") }
      },
      {
        apiVersion = "apps/v1"
        kind       = "Deployment"
        metadata   = { name = "mc-monitor" }
        spec = {
          selector = { matchLabels = { app = "mc-monitor" } }
          template = {
            metadata = {
              labels      = { app = "mc-monitor" }
              annotations = { "mcnet/sonda" = filesha256("${path.module}/sonda/sonda_bedrock.py") }
            }
            spec = {
              nodeSelector = var.colocacion.selector_sistema
              # Dos exportadores: los servidores Paper no aceptan PROXY protocol y el proxy, detrás del NLB, solo
              # acepta conexiones que lo traen (haproxy-protocol). Cada uno consulta con lo que espera su destino.
              containers = [{
                name  = "mc-monitor"
                image = "itzg/mc-monitor:0.18.1"
                args  = ["export-for-prometheus"]
                # Bedrock no va acá: mc-monitor no manda PROXY protocol en UDP (lo hace sonda-bedrock, abajo).
                env = [{
                  name  = "EXPORT_SERVERS"
                  value = join(",", [for k in sort(keys(var.servidores)) : "${k}:25565"])
                }]
                ports     = [{ name = "metricas", containerPort = 8080 }]
                resources = { requests = { cpu = "20m", memory = "32Mi" }, limits = { memory = "64Mi" } }
                }, {
                name  = "mc-monitor-proxy"
                image = "itzg/mc-monitor:0.18.1"
                args  = ["export-for-prometheus"]
                env = [
                  { name = "EXPORT_SERVERS", value = "${local.servicio_proxy}:25565" },
                  { name = "EXPORT_PORT", value = "8081" },
                  { name = "EXPORT_USE_PROXY", value = tostring(var.haproxy_protocol) },
                  # Velocity acepta la versión 2 (la que manda el NLB).
                  { name = "EXPORT_PROXY_VERSION", value = "2" },
                ]
                ports     = [{ name = "metricas-proxy", containerPort = 8081 }]
                resources = { requests = { cpu = "10m", memory = "16Mi" }, limits = { memory = "64Mi" } }
                }, {
                # Ping de Bedrock (Geyser) con PROXY protocol cuando Geyser lo espera (detrás del NLB). Publica las
                # mismas métricas que mc-monitor, con server_host="proxy-bedrock" (sonda/sonda_bedrock.py).
                name    = "sonda-bedrock"
                image   = "python:3.14.7-alpine3.24"
                command = ["python3", "-I", "/sonda/sonda_bedrock.py"]
                env = [
                  { name = "DESTINO", value = "${local.servicio_proxy}.${local.ns}.svc.cluster.local:${local.puerto_bedrock}" },
                  { name = "PROXY_PROTOCOL", value = tostring(var.haproxy_protocol_bedrock) },
                  { name = "PUERTO_METRICAS", value = "8082" },
                ]
                ports        = [{ name = "sonda-bedrock", containerPort = 8082 }]
                volumeMounts = [{ name = "sonda", mountPath = "/sonda", readOnly = true }]
                resources    = { requests = { cpu = "10m", memory = "16Mi" }, limits = { memory = "64Mi" } }
              }]
              volumes = [{ name = "sonda", configMap = { name = "sonda-bedrock" } }]
            }
          }
        }
      },
      {
        apiVersion = "v1"
        kind       = "Service"
        metadata   = { name = "mc-monitor", labels = { app = "mc-monitor" } }
        spec = {
          selector = { app = "mc-monitor" }
          ports = [
            { name = "metricas", port = 8080, targetPort = "metricas" },
            { name = "metricas-proxy", port = 8081, targetPort = "metricas-proxy" },
            { name = "sonda-bedrock", port = 8082, targetPort = "sonda-bedrock" },
          ]
        }
      },
      {
        apiVersion = "monitoring.coreos.com/v1"
        kind       = "ServiceMonitor"
        metadata   = { name = "mc-monitor" }
        spec = {
          selector = { matchLabels = { app = "mc-monitor" } }
          endpoints = [for puerto in ["metricas", "metricas-proxy", "sonda-bedrock"] : {
            port        = puerto
            interval    = "15s"
            relabelings = [{ targetLabel = "job", replacement = "mc-monitor" }]
            # El Service del proxy se llama como lo nombra el chart; en el dashboard es "proxy".
            metricRelabelings = [{
              sourceLabels = ["server_host"]
              regex        = local.servicio_proxy
              targetLabel  = "server_host"
              replacement  = "proxy"
              }, {
              sourceLabels = ["server_host"]
              regex        = "${local.servicio_proxy}\\..*"
              targetLabel  = "server_host"
              replacement  = "proxy-bedrock"
            }]
          }]
        }
      },
      {
        apiVersion = "monitoring.coreos.com/v1"
        kind       = "PrometheusRule"
        metadata   = { name = "alertas-minecraft" }
        spec       = { groups = [{ name = "minecraft", rules = local.alertas }] }
      },
      {
        apiVersion = "v1"
        kind       = "ConfigMap"
        metadata   = { name = "dashboard-red-minecraft", labels = { grafana_dashboard = "1" } }
        # Generado con stack/grafana/generar_dashboard.py k8s <este archivo>
        data = { "red-minecraft.json" = file("${path.module}/dashboards/red-minecraft.json") }
      },
    ])
  })]

  depends_on = [helm_release.juego_base]
}

# Más CPU mientras un servidor arranca (ver var.arranque_rapido). El controlador es de la comunidad
# (https://github.com/google/kube-startup-cpu-boost): un webhook aumenta pedido y límite de CPU al crear
# el pod y los devuelve, sin reiniciarlo, cuando queda listo (redimensionado en caliente de Kubernetes).
# Si el webhook no responde, el pod arranca igual sin el aumento (failurePolicy Ignore).
resource "helm_release" "arranque_rapido" {
  count = var.arranque_rapido.habilitado ? 1 : 0

  namespace        = "kube-startup-cpu-boost-system"
  create_namespace = true
  name             = "kube-startup-cpu-boost"
  repository       = "https://google.github.io/kube-startup-cpu-boost"
  chart            = "kube-startup-cpu-boost"
  version          = "0.21.1"

  values = [yamlencode({
    controllerManager = {
      nodeSelector = var.colocacion.selector_sistema
      # Si el servidor se reinicia (OOMKilled, sonda), el arranque nuevo también va con más CPU.
      manager = { env = { boostOnRestart = "true" } }
    }
  })]
}

resource "helm_release" "arranque_rapido_politica" {
  count = var.arranque_rapido.habilitado ? 1 : 0

  namespace  = local.ns
  name       = "juego-arranque-rapido"
  repository = "https://bedag.github.io/helm-charts"
  chart      = "raw"
  version    = "2.0.2"

  values = [yamlencode({
    resources = [{
      apiVersion = "autoscaling.x-k8s.io/v1alpha1"
      kind       = "StartupCPUBoost"
      metadata   = { name = "servidores" }
      selector   = { matchLabels = { "mcnet/rol" = "servidor" } }
      spec = {
        resourcePolicy = {
          # Solo el contenedor del servidor (se llama como el servidor), no el de respaldos.
          containerPolicies = [for k in sort(keys(var.servidores)) : {
            containerName      = k
            percentageIncrease = { value = var.arranque_rapido.porcentaje }
          }]
        }
        # Hasta que el pod está listo, o 5 minutos como máximo.
        durationPolicy = {
          podCondition  = { type = "Ready", status = "True" }
          fixedDuration = { unit = "Seconds", value = 300 }
        }
      }
    }]
  })]

  depends_on = [helm_release.arranque_rapido, helm_release.juego_base]
}

# Base de datos compartida de la red (LuckPerms). Interna: MariaDB del chart de la comunidad groundhog2k
# (https://github.com/groundhog2k/helm-charts/tree/master/charts/mariadb), en los nodos de sistema. Solo en
# local: en EKS es RDS for MariaDB (var.base_datos).
resource "helm_release" "mariadb" {
  count = var.base_datos.interna ? 1 : 0

  namespace  = local.ns
  name       = "mariadb"
  repository = "https://groundhog2k.github.io/helm-charts"
  chart      = "mariadb"
  version    = "4.5.4"

  values = [yamlencode({
    nodeSelector = var.colocacion.selector_sistema
    settings = {
      existingSecret = "mcnet-secretos"
      rootPassword   = { secretKey = "db-root-password" }
    }
    userDatabase = {
      existingSecret = "mcnet-secretos"
      name           = { secretKey = "db-nombre" }
      user           = { secretKey = "db-usuario" }
      password       = { secretKey = "db-password" }
    }
    storage = { requestedSize = "2Gi", className = var.storage_class }
    resources = {
      requests = { cpu = "100m", memory = "256Mi" }
      limits   = { memory = "512Mi" }
    }
  })]

  depends_on = [helm_release.juego_base]
}

# Redis: las réplicas del proxy se pasan por acá qué jugadores tiene cada una (TAB, lista de toda la red).
# Solo mensajes en vivo: sin disco ni persistencia; si se reinicia, TAB vuelve a publicar su estado.
# Interno solo en local: en EKS es ElastiCache Serverless for Valkey (var.redis).
resource "helm_release" "redis" {
  count = var.redis.interna ? 1 : 0

  namespace  = local.ns
  name       = "redis"
  repository = "https://groundhog2k.github.io/helm-charts"
  chart      = "redis"
  version    = "2.4.8"

  values = [yamlencode({
    nodeSelector = var.colocacion.selector_sistema
    # requirepass, desde un Secret (no queda en los values del release).
    extraSecretRedisConfigs = "mcnet-redis-conf"
    # Para que redis-cli (sondas del chart) se autentique.
    env         = [{ name = "REDISCLI_AUTH", valueFrom = { secretKeyRef = { name = "mcnet-secretos", key = "redis-password" } } }]
    redisConfig = <<-EOT
      save ""
      appendonly no
      maxmemory 64mb
      maxmemory-policy noeviction
    EOT
    resources = {
      requests = { cpu = "50m", memory = "64Mi" }
      limits   = { memory = "128Mi" }
    }
  })]

  depends_on = [helm_release.juego_base]
}
