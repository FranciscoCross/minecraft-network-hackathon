# Entorno local sobre k3d: mismos módulos y charts que EKS (infra/equipo), sin lo propio de AWS
# (Auto Mode, NLB, NACL, IAM). Crear el clúster con ./cluster.sh antes del apply.

terraform {
  required_version = ">= 1.10"
  required_providers {
    helm   = { source = "hashicorp/helm", version = "~> 3.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "helm" {
  kubernetes = {
    config_path    = "~/.kube/config"
    config_context = "k3d-mcnet"
  }
}

variable "servidores" {
  description = "Mismos servidores que en EKS. Escalar = cambiar el perfil (ver pruebas/escalar.sh)"
  type = map(object({
    perfil   = optional(string, "chico")
    disco    = optional(string, "5Gi")
    replicas = optional(number, 1)
  }))
  default = {
    lobby     = { replicas = 2 } # puerta de entrada: si cae una réplica, se sigue entrando
    minijuego = {}
    survival  = {}
    skyblock  = {}
    pvp       = {}
  }
}

variable "fallas" {
  description = "Fallas dentro del clúster para probarlas en local (fallas.auto.tfvars.json; ver modules/juego, variable fallas)"
  type        = any
  default     = {}
}

locals {
  # Perfiles a escala de laptop. Los nodos de juego tienen 2 GB (entra un "chico"); el nodo "grande"
  # tiene 4 GB y un taint, así que solo van ahí los perfiles que lo toleran (en EKS, Auto Mode crea
  # un nodo a medida y no hace falta).
  tolera_grande = [{ key = "mcnet/tamano", operator = "Equal", value = "grande", effect = "NoSchedule" }]
  perfiles = {
    # heap: medido en las pruebas. Con 1,5 GiB, 70 % llevó al survival a OOM y con 55 % el lobby quedó al
    # 96 % sin jugadores (su memoria fuera del heap ronda 630 MiB). En contenedores chicos, 50 %.
    # memoria: con Plan y HuskHomes (14/10/2026), el survival con 1,5 GiB usaba 1,33 GiB sin jugadores y lo
    # mataron por memoria en el primer arranque. 1,75 GiB entra en un nodo chico (2 GiB disponibles).
    chico   = { cpu = "1", cpu_pedido = "500m", memoria = "1792Mi", heap_porcentaje = 50 }
    mediano = { cpu = "2", cpu_pedido = "1", memoria = "2560Mi", heap_porcentaje = 65, tolerancias = local.tolera_grande }
    grande  = { cpu = "3", cpu_pedido = "1500m", memoria = "3584Mi", heap_porcentaje = 70, tolerancias = local.tolera_grande }
  }
}

module "monitoreo" {
  source = "../modules/monitoreo"

  # Los nodos de k3d son contenedores sobre el mismo kernel: node-exporter ve el swap de la laptop en
  # todos los nodos y la alerta se dispara sin que el clúster tenga nada. En EKS sí aplica.
  alertas_desactivadas = ["NodeMemoryMajorPagesFaults"]
}

module "juego" {
  source = "../modules/juego"

  servidores          = var.servidores
  perfiles            = local.perfiles
  haproxy_protocol    = false # sin NLB adelante
  proxy_tipo_servicio = "LoadBalancer"
  # Proxy a escala de laptop (en EKS, 1 GB de heap en 2 GiB): la mitad del contenedor para el heap, como pide Velocity.
  proxy_memoria = { heap = "640M", contenedor = "1280Mi" }
  # Un solo nodo de sistema: las dos réplicas del proxy comparten nodo (en EKS, una por nodo).
  colocacion = { proxy_en_nodos_distintos = false }

  # Imagen con Paper y los plugins adentro: infra/imagenes/paper/construir.sh --k3d (lo hace make cluster).
  imagen_paper = { repository = "mcnet/paper", tag = trimspace(file("${path.module}/../imagenes/paper/etiqueta")), precargada = true }
  # Proxy: la imagen de itzg (baja Velocity y los plugins al arrancar). La precargada (infra/imagenes/proxy) no sirve
  # acá: el chart del proxy fija imagePullPolicy Always y en k3d la imagen está importada, no en un registro. Se prueba
  # en Docker sin red (ver infra/imagenes/proxy/README.md).
  # El clúster local no se autoescala: el aumento de CPU al arrancar no tiene costo.
  arranque_rapido = { habilitado = true }

  fallas = var.fallas

  # Mapa web del survival en localhost:8100 (en EKS, detrás del ALB con un TargetGroupBinding).
  tipo_servicio_web = "LoadBalancer"

  # cluster.sh monta stack/externos en /externos de cada nodo.
  artefactos = { modo = "local", ruta_local = "/externos" }

  depends_on = [module.monitoreo]
}

output "como_entrar" {
  value = <<-EOT
    Minecraft: localhost:25565
    Grafana:   kubectl --context k3d-mcnet -n monitoreo port-forward svc/kube-prometheus-stack-grafana 3000:80
               usuario admin; contraseña: kubectl --context k3d-mcnet -n monitoreo get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
    Plan:      http://localhost:8804 (estadísticas; sin login)
    Pods:      kubectl --context k3d-mcnet -n juego get pods -o wide
  EOT
}
