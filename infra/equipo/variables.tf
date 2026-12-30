variable "perfil_aws" {
  description = "Perfil de AWS CLI. Vacío: las credenciales del entorno (el rol de CodeBuild cuando aplica el panel)"
  type        = string
  default     = "default"
}

locals {
  perfil     = var.perfil_aws == "" ? null : var.perfil_aws
  perfil_cli = var.perfil_aws == "" ? [] : ["--profile", var.perfil_aws]
}

variable "region" {
  description = "Región del equipo (y de compartido). São Paulo desde el 14/10/2026: más cerca de la oficina"
  type        = string
  default     = "sa-east-1"
}

variable "region_estado" {
  description = "Región del bucket del estado de Terraform (lo crea bootstrap; ver backend.hcl). Para leer el de compartido"
  type        = string
  default     = "us-east-1"
}

variable "cidr_vpc" {
  description = "CIDR de la VPC del equipo. Cada equipo tiene su VPC; no hay peering, así que pueden repetirse"
  type        = string
  default     = "10.60.0.0/16"
}

variable "kubernetes_version" {
  type    = string
  default = "1.36"
}

variable "cidrs_api" {
  description = <<-EOT
    Desde dónde se puede usar la API de Kubernetes del clúster (kubectl, Terraform). Por defecto, cualquier
    lugar: conviene restringirla a la IP pública de la oficina y de quienes organizan, en notación CIDR.
    Ojo: los participantes usan kubectl desde CloudShell, que sale por IP de AWS; restringirla los deja afuera.
  EOT
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "cidrs_grafana" {
  description = <<-EOT
    Desde dónde se abre Grafana en https://grafana.<equipo>.<dominio> (regla del ALB; el mapa sigue público).
    Por defecto, cualquier lugar: entra como visor sin contraseña y ve la pantalla de login de admin.
    Queda abierto a propósito: el cliente simulado prueba Grafana desde AWS (falla host-grafana) y, con la IP de la
    oficina, recibiría 404 siempre.
  EOT
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "cidrs_admin" {
  description = <<-EOT
    Desde dónde se abre la web de Plan (estadísticas de la red) en https://plan.<equipo>.<dominio>, en notación
    CIDR: la IP pública de la oficina y de quienes organizan. Plan no tiene login (ver modules/juego), así que la
    regla del ALB es lo único que la protege. Vacío (por defecto): no se publica y se entra por port-forward.
    Sin 0.0.0.0/0: sería pública para cualquiera.
  EOT
  type        = list(string)
  default     = []
  nullable    = false
  validation {
    condition     = !contains(var.cidrs_admin, "0.0.0.0/0")
    error_message = "cidrs_admin no puede incluir 0.0.0.0/0: Plan no tiene login."
  }
}

variable "online_mode" {
  description = "Si el proxy autentica contra Mojang. Apagado, cualquier cliente entra sin cuenta"
  type        = bool
  default     = false
}

variable "servidores" {
  description = <<-EOT
    Servidores Paper del equipo, cada uno con su NodePool (juego-<servidor>, plataforma.tf). Escalar = cambiar el
    perfil (chico, mediano, grande; ver modules/juego): cambia también el tamaño del nodo. capacidad: spot y, si no
    hay, on-demand (lo más barato), o solo on-demand para los que guardan un mundo que no conviene cortar.
  EOT
  type = map(object({
    perfil    = optional(string, "chico")
    disco     = optional(string, "10Gi")
    replicas  = optional(number, 1)
    capacidad = optional(list(string), ["spot", "on-demand"])
  }))
  default = {
    lobby     = { replicas = 2 } # puerta de entrada: si cae una réplica, se sigue entrando
    minijuego = {}
    # Survival y skyblock guardan lo que construyen los jugadores: on-demand, sin interrupciones de spot (el 13/10
    # hubo ~10 por hora). Cuesta ~US$ 0,056/h más por servidor (m7i.large on-demand contra spot).
    survival = { capacidad = ["on-demand"] }
    skyblock = { capacidad = ["on-demand"] }
    pvp      = {}
  }
  validation {
    condition     = alltrue([for v in values(var.servidores) : contains(["chico", "mediano", "grande"], v.perfil) && length(v.capacidad) > 0 && length(setsubtract(v.capacidad, ["spot", "on-demand"])) == 0])
    error_message = "Cada servidor necesita un perfil chico, mediano o grande y una capacidad con spot, on-demand o las dos."
  }
}

variable "despertador" {
  description = "Mundos que duermen a los inactividad_minutos sin jugadores y despiertan cuando alguien los elige; si no responden en espera_maxima_minutos, el jugador ve que no se pudo levantar (ver modules/juego). activo = false para tenerlos siempre arriba (por ejemplo, durante el evento)"
  type = object({
    activo                = optional(bool, true)
    inactividad_minutos   = optional(number, 15)
    espera_maxima_minutos = optional(number, 3)
  })
  default  = {}
  nullable = false
}

variable "fallas" {
  description = "Fallas sembradas (infra/fallas.sh; respuestas en docs/03-fallas-hackaton.md). Todo vacío = infraestructura sana"
  type = object({
    # En AWS (este directorio): local.fallas_aws en juego.tf las separa de las del clúster.
    dns_play_web       = optional(bool, false) # dns-play: play. apunta al ALB de la web
    sg_db_puerto       = optional(number)      # sg-db: puerto de la regla de entrada del SG de MariaDB (el bueno es 3306)
    grafana_host       = optional(string)      # host-grafana: nombre mal escrito en el Ingress de Grafana (p. ej. "grafna")
    dns_srv_puerto     = optional(number)      # dns-srv: puerto del registro SRV
    sg_nlb_origen      = optional(string)      # sg-nlb: único origen del SG del NLB (CIDR)
    nacl_udp_bloqueado = optional(bool, false) # nacl-udp: DENY de UDP 19132 en la NACL privada
    a5_sin_ruta_nat    = optional(bool, false) # a5-ruta: las subredes privadas sin ruta al NAT
    # Dentro del clúster (las pasa a modules/juego; ver su variable fallas).
    http_mapa_puerto = optional(number)
  })
  default = {}
}
