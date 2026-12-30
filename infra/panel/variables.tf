variable "perfil_aws" {
  type    = string
  default = "default"
}

variable "region" {
  type    = string
  default = "sa-east-1"
}

# El estado de Terraform y el registro de fallas están en us-east-1 (backend.hcl, bootstrap).
variable "region_estado" {
  type    = string
  default = "us-east-1"
}

variable "protocolos_java" {
  description = "Número de protocolo de cada versión de Minecraft Java, para el login de la sonda del cliente simulado (validador/cliente.py). El proxy anuncia el más nuevo que conoce, así que no sale del ping: agregar la versión nueva al actualizar la imagen de Paper. 26.2: 776 (ping a lobby-0 de staff, 16/10/2026)"
  type        = map(number)
  default     = { "26.1" = 775, "26.2" = 776 }
}

variable "subdominio" {
  description = "Nombre del panel bajo el dominio de la hackatón (<subdominio>.<dominio>). Sin dominio: el de CloudFront"
  type        = string
  default     = "panel"
}

# Versiones que instala CodeBuild para correr fallas.sh, con su sha256 (las mismas que la laptop de la organización).
# https://releases.hashicorp.com/terraform/1.12.2/terraform_1.12.2_SHA256SUMS y https://dl.k8s.io/release/v1.36.4/bin/linux/amd64/kubectl.sha256
variable "herramientas" {
  type = object({
    terraform        = string
    terraform_sha256 = string
    kubectl          = string
    kubectl_sha256   = string
  })
  default = {
    terraform        = "1.12.2"
    terraform_sha256 = "1eaed12ca41fcfe094da3d76a7e9aa0639ad3409c43be0103ee9f5a1ff4b7437"
    kubectl          = "1.36.4"
    kubectl_sha256   = "8b8f088da2dab964f853b38464033b1be15ede2839eca751482357c45abdd05a"
  }
}
