variable "perfil_aws" {
  type    = string
  default = "default"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "zona_disponibilidad" {
  type    = string
  default = "us-east-1a"
}

variable "dominio" {
  description = "Subdominio delegado para la hackatón (p. ej. hackaton.<dominio>). null = sin DNS; se entra por el nombre del NLB"
  type        = string
  default     = null
}

variable "online_mode" {
  type    = bool
  default = false
}

variable "tipo_instancia" {
  type    = string
  default = "c7i.2xlarge"
}

variable "equipos" {
  description = "Equipos a levantar. La clave es el nombre del equipo; fallas vacías = infraestructura sana"
  type = map(object({
    cidr_vpc = string
    # Mismo tipo que la variable fallas de modules/equipo; ver su descripción.
    fallas = optional(object({
      a1_srv_puerto           = optional(number)
      a2_sg_origen            = optional(string)
      a3_tg_puerto            = optional(number)
      a4_sin_haproxy          = optional(bool, false)
      a5_nacl_sin_efimeros    = optional(bool, false)
      a5_sin_ruta_nat         = optional(bool, false)
      b1_lobby_host           = optional(string)
      b2_secreto_distinto     = optional(bool, false)
      b3_minijuego_aislado    = optional(bool, false)
      b4_survival_mem_limite  = optional(string)
      c1_rcon_backup_distinto = optional(bool, false)
      c2_puerto_metricas_mj   = optional(number)
    }), {})
  }))
  default = {}
}
