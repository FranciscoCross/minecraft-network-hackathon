variable "nombre" {
  description = "Identificador corto del equipo (minúsculas, sin espacios). Se usa en nombres, etiquetas y DNS"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.nombre))
    error_message = "Usar minúsculas, números y guiones; entre 2 y 21 caracteres."
  }
}

variable "cidr_vpc" {
  description = "CIDR /24 o mayor de la VPC del equipo; no debe solaparse con otros equipos"
  type        = string
}

variable "zona_disponibilidad" {
  description = "Zona donde vive todo el equipo. La copia reducida usa una sola zona"
  type        = string
}

variable "tipo_instancia" {
  type    = string
  default = "c7i.2xlarge"
}

variable "online_mode" {
  description = "Si el proxy autentica contra Mojang. Apagado, cualquier cliente puede entrar sin cuenta"
  type        = bool
  default     = false
}

variable "origenes_jugadores" {
  description = "CIDR desde los que se permite TCP 25565 hacia el NLB en el estado sano"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "artefactos" {
  description = "Bucket y clave del paquete del stack que descarga la instancia"
  type = object({
    bucket     = string
    bucket_arn = string
    clave      = string
  })
}

variable "fallas" {
  description = <<-EOT
    Fallas sembradas. Todo vacío = infraestructura sana. Ver docs/03-fallas-hackaton.md.
    Las de AWS (A) se aplican con terraform apply; las de la instancia (A4, B, C) se escriben en
    el archivo de entorno del equipo y se aplican al correr el documento SSM de despliegue.
  EOT
  type = object({
    a1_srv_puerto           = optional(number)      # Puerto equivocado en el SRV (p. ej. 25566)
    a2_sg_origen            = optional(string)      # CIDR /32 que reemplaza a origenes_jugadores en el SG del NLB
    a3_tg_puerto            = optional(number)      # Puerto equivocado del target group (p. ej. 25577)
    a4_sin_haproxy          = optional(bool, false) # Velocity sin haproxy-protocol mientras el TG envía proxy protocol v2
    a5_nacl_sin_efimeros    = optional(bool, false) # NACL privada sin la regla de puertos efímeros de respuesta
    a5_sin_ruta_nat         = optional(bool, false) # Subred privada sin ruta por defecto al NAT (variante sin online-mode)
    b1_lobby_host           = optional(string)      # Host equivocado del lobby en velocity.toml (p. ej. "loby")
    b2_secreto_distinto     = optional(bool, false) # Paper con un secreto de reenvío distinto al de Velocity
    b3_minijuego_aislado    = optional(bool, false) # Minijuego fuera de la red de Docker del proxy
    b4_survival_mem_limite  = optional(string)      # Límite de memoria del contenedor survival menor que el heap (p. ej. "1536m")
    c1_rcon_backup_distinto = optional(bool, false) # mc-backup con una contraseña de RCON distinta
    c2_puerto_metricas_mj   = optional(number)      # Puerto equivocado de métricas del minijuego en Prometheus (p. ej. 9941)
  })
  default = {}
}

variable "etiquetas" {
  type    = map(string)
  default = {}
}
