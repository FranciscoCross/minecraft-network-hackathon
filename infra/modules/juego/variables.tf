variable "servidores" {
  description = <<-EOT
    Servidores Paper. Cada uno corre en su propio nodo cuando colocacion.un_nodo_por_servidor es true.
    Agregar un mundo = una entrada acá y un archivo valores/<nombre>.yaml (ver valores/README.md).
    Escalar verticalmente = cambiar su perfil (ver var.perfiles) y aplicar.
  EOT
  type = map(object({
    perfil   = optional(string, "chico")
    disco    = optional(string, "10Gi") # volumen del mundo
    replicas = optional(number, 1)      # >1 solo para servidores sin estado propio (lobby); cada réplica en su nodo
  }))
}

variable "perfiles" {
  description = <<-EOT
    Tamaños de servidor. El heap de Java es var.heap_porcentaje del límite de memoria, así que cambiar de
    perfil cambia todo junto. Si el perfil no entra en el nodo actual, el pod se muda: en EKS Auto Mode crea
    un nodo a medida; en local va al nodo "grande" (por eso las tolerancias).
  EOT
  type = map(object({
    cpu        = string # límite: por encima, el kernel lo frena
    cpu_pedido = string # lo que reserva en el nodo
    memoria    = string # límite del contenedor
    # Parte del límite para el heap. La memoria fuera del heap es casi fija (~550 MiB con estos plugins, medido en
    # k3d el 14/10/2026): en contenedores chicos el porcentaje tiene que ser menor. null = var.heap_porcentaje.
    heap_porcentaje = optional(number)
    tolerancias     = optional(list(object({ key = string, operator = string, value = string, effect = string })), [])
  }))
  default = {
    # chico: 2,5 GiB (heap 1,6 GiB) para que, con el respaldo del survival, entre en un c7i.large (4 GiB): según la
    # fórmula de EKS (255 MiB + 11 MiB por pod, 29 pods), deja ~3,1 GiB para pods. Con 3 GiB no entraba y Auto Mode
    # elegía m7i.large (8 GiB), un 11 % más caro on-demand y ~25 % en spot. Verificar el tipo en make verificar.
    # https://docs.aws.amazon.com/batch/latest/userguide/memory-cpu-batch-eks.md
    chico   = { cpu = "2", cpu_pedido = "1500m", memoria = "2560Mi", heap_porcentaje = 65 }
    mediano = { cpu = "4", cpu_pedido = "3", memoria = "6Gi" }
    grande  = { cpu = "8", cpu_pedido = "6", memoria = "12Gi" }
  }
}

variable "heap_porcentaje" {
  description = "Porcentaje del límite de memoria para el heap de Java si el perfil no define el suyo"
  type        = number
  default     = 70
}

variable "online_mode" {
  type    = bool
  default = false
}

variable "haproxy_protocol" {
  description = "Velocity espera proxy protocol v2 (true detrás del NLB; false en local o con A4 sembrada)"
  type        = bool
  default     = true
}

variable "artefactos" {
  description = <<-EOT
    De dónde bajan los servidores los archivos de stack/externos (mapa del lobby, addon de skyblock).
    s3: desde el bucket de artefactos, con Pod Identity. local: desde un hostPath en cada nodo,
    donde el archivo se llama como el último tramo de la clave (lobby.zip, BSkyBlock.jar).
  EOT
  type = object({
    modo       = string
    bucket     = optional(string)
    region     = optional(string, "sa-east-1") # Pod Identity da credenciales pero no la región
    ruta_local = optional(string, "/externos")
  })

  validation {
    condition     = contains(["s3", "local"], var.artefactos.modo)
    error_message = "modo tiene que ser s3 o local."
  }
}

variable "colocacion" {
  description = "Dónde corren los pods: selector y tolerancias de los nodos de juego y de sistema"
  type = object({
    un_nodo_por_servidor = optional(bool, true)
    selector_juego       = optional(map(string), { "mcnet/pool" = "juego" })
    tolerancias_juego = optional(list(object({
      key      = string
      operator = string
      value    = string
      effect   = string
    })), [{ key = "mcnet/juego", operator = "Equal", value = "true", effect = "NoSchedule" }])
    selector_sistema = optional(map(string), { "mcnet/pool" = "sistema" })
    # true: cada servidor va además a los nodos con mcnet/servidor=<servidor> (en EKS, su propio NodePool).
    nodo_propio = optional(bool, false)
    # Réplicas del proxy en nodos distintos, obligatorio. false = solo preferencia (en local hay un nodo de sistema).
    proxy_en_nodos_distintos = optional(bool, true)
  })
  default = {}
}

variable "proxy_tipo_servicio" {
  description = "ClusterIP en EKS (lo registra el TargetGroupBinding); LoadBalancer en local"
  type        = string
  default     = "ClusterIP"
}

variable "monitoreo" {
  description = "Crea PodMonitor, mc-monitor y el dashboard (requiere los CRDs de kube-prometheus-stack)"
  type        = bool
  default     = true
}

variable "storage_class" {
  description = "StorageClass de los volúmenes de los mundos (null = la predeterminada del clúster)"
  type        = string
  default     = null
}

variable "despertador" {
  description = <<-EOT
    Mundos que duermen sin jugadores (plugin de Velocity, infra/plugins/despertador): a los inactividad_minutos
    sin nadie, el StatefulSet baja a 0 (en EKS, Auto Mode saca el nodo vacío) y vuelve cuando alguien lo elige,
    mientras el jugador espera en el lobby con un cartel. El lobby nunca duerme. activo = false: todos despiertos.
    espera_maxima_minutos: si el mundo no responde en ese tiempo, el cartel pasa a "No se pudo levantar" (un mundo
    despierta en 1,5 a 2 minutos con un nodo nuevo; con ruta-nat no despierta nunca y el error tiene que verse pronto).
  EOT
  type = object({
    activo                = optional(bool, true)
    inactividad_minutos   = optional(number, 15)
    espera_maxima_minutos = optional(number, 3)
  })
  default  = {}
  nullable = false
}

variable "proxy_memoria" {
  description = <<-EOT
    Memoria de cada réplica del proxy: heap de Java y límite del contenedor. Velocity pide ~512 MB de heap por
    cada 500 jugadores más ~1 GB de margen, y que el heap sea la mitad del contenedor (Geyser y Netty usan memoria
    fuera del heap): https://docs.papermc.io/velocity/tuning. El valor por defecto es para ~100 jugadores.
  EOT
  type        = object({ heap = string, contenedor = string })
  default     = { heap = "1G", contenedor = "2Gi" }
}

variable "proxy_replicas" {
  description = "Réplicas del proxy Velocity: con 2, si cae una los jugadores siguen entrando por la otra"
  type        = number
  default     = 2
}

variable "vpa" {
  description = "Crea un VerticalPodAutoscaler en modo recomendación por servidor (requiere el VPA del módulo monitoreo)"
  type        = bool
  default     = true
}

variable "imagen_paper" {
  description = <<-EOT
    Imagen de los servidores Paper. precargada = true para la de infra/imagenes/paper (Paper, plugins y
    configuraciones por defecto adentro): el arranque no sale a la red y tarda ~10 s menos. En EKS hay que
    subirla a ECR antes; mientras tanto, la imagen original descarga todo en cada arranque.
  EOT
  type = object({
    repository = string
    tag        = string
    precargada = bool
  })
  default  = { repository = "itzg/minecraft-server", tag = "2026.9.1-java25", precargada = false }
  nullable = false # null = la imagen original
}

variable "arranque_rapido" {
  description = <<-EOT
    Más CPU solo mientras el servidor arranca (kube-startup-cpu-boost): Paper arranca casi el doble de rápido
    con el doble de CPU. Se devuelve al quedar listo. Sube también el pedido de CPU durante el arranque: en
    EKS Auto Mode dimensiona el nodo para el pedido aumentado (nodo más grande que lo necesario).
  EOT
  type = object({
    habilitado = bool
    porcentaje = optional(number, 100) # aumento de pedido y límite de CPU
  })
  default = { habilitado = false }
}

variable "base_datos" {
  description = <<-EOT
    Base de datos compartida de la red (LuckPerms: rangos y permisos iguales en todos los servidores).
    interna = true: MariaDB dentro del clúster. false: una externa (en EKS, RDS for MariaDB) en host, con la
    contraseña en secretos_externos.base_datos. ca_pem: CA del servidor (PEM, puede ser un paquete); con ella,
    LuckPerms se conecta por TLS y verifica certificado y nombre (RDS exige TLS). ca_pkcs12: la misma CA como
    almacén PKCS12 sin contraseña, en base64, para Plan (su driver no lee PEM); va siempre junto con ca_pem.
  EOT
  type = object({
    interna   = optional(bool, true)
    host      = optional(string)
    puerto    = optional(number, 3306)
    nombre    = optional(string, "mcnet")
    usuario   = optional(string, "mcnet")
    ca_pem    = optional(string)
    ca_pkcs12 = optional(string)
  })
  default  = {}
  nullable = false
  validation {
    condition     = var.base_datos.interna || var.base_datos.host != null
    error_message = "Con una base externa (interna = false) hace falta host."
  }
  validation {
    condition     = (var.base_datos.ca_pem == null) == (var.base_datos.ca_pkcs12 == null)
    error_message = "ca_pem y ca_pkcs12 van juntos: LuckPerms usa la CA en PEM y Plan en PKCS12."
  }
}

variable "redis" {
  description = <<-EOT
    Redis entre las réplicas del proxy (TAB). interna = true: Redis dentro del clúster. false: uno externo (en
    EKS, ElastiCache Serverless for Valkey) en host, con el usuario de su ACL y la contraseña en
    secretos_externos.redis. tls: rediss:// (ElastiCache Serverless solo acepta TLS).
  EOT
  type = object({
    interna = optional(bool, true)
    host    = optional(string)
    puerto  = optional(number, 6379)
    tls     = optional(bool, true)
    usuario = optional(string, "")
  })
  default  = {}
  nullable = false
  validation {
    condition     = var.redis.interna || var.redis.host != null
    error_message = "Con un Redis externo (interna = false) hace falta host."
  }
}

variable "secretos_externos" {
  description = "Contraseñas de la base y del Redis externos, traídas del gestor de secretos por quien llama (no escribirlas en el código). Con los internos no se usan: las genera el módulo"
  type = object({
    base_datos = optional(string)
    redis      = optional(string)
  })
  default   = {}
  nullable  = false
  sensitive = true
}

variable "haproxy_protocol_bedrock" {
  description = "Geyser espera PROXY protocol en UDP (si el NLB lo agrega al tráfico Bedrock)"
  type        = bool
  default     = false
}

variable "tipo_servicio_web" {
  description = "Tipo de Service de las páginas web de los servidores (mapa): LoadBalancer en local, ClusterIP en EKS (lo registra el TargetGroupBinding del ALB)"
  type        = string
  default     = "ClusterIP"
}

variable "puerto_servicio_web" {
  description = "port de los Services de las páginas web (survival-mapa, lobby-plan); el targetPort sigue siendo el puerto del pod. null: el mismo del pod (local, LoadBalancer en localhost:8100). En EKS, 80: port y targetPort distintos"
  type        = number
  default     = null
}

variable "fallas" {
  description = <<-EOT
    Fallas de la hackatón dentro del clúster (las siembra infra/fallas.sh; respuestas en docs/03-fallas-hackaton.md,
    solo para organizadores). Todo vacío = red sana.
  EOT
  type = object({
    http_mapa_puerto = optional(number) # puerto del pod al que manda el Service del mapa (p. ej. 8101; el bueno es 8100)
  })
  default  = {}
  nullable = false
}

variable "respaldo_s3" {
  description = "Respaldos del survival a S3 con rclone (la cuenta de servicio survival necesita Pod Identity con escritura). null = un volumen del clúster"
  type        = object({ bucket = string, prefijo = string, region = string })
  default     = null
}

variable "imagen_proxy" {
  description = "Imagen precargada del proxy (infra/imagenes/proxy). null = itzg/mc-proxy, que baja Velocity y los plugins en cada arranque"
  type        = object({ repository = string, tag = string })
  default     = null
}
