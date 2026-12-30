# kube-prometheus-stack (Prometheus, Grafana, node-exporter, kube-state-metrics, cAdvisor vía kubelet).
# Se usa igual en EKS y en local. Grafana carga los dashboards de los ConfigMap con grafana_dashboard=1.

terraform {
  required_version = ">= 1.10"
  required_providers {
    helm   = { source = "hashicorp/helm", version = "~> 3.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

variable "selector_sistema" {
  description = "nodeSelector de los componentes de monitoreo"
  type        = map(string)
  default     = { "mcnet/pool" = "sistema" }
}

variable "logs_namespaces" {
  description = "Namespaces cuyos logs se guardan en Loki"
  type        = list(string)
  default     = ["juego"]
}

variable "grafana_url" {
  description = "URL pública de Grafana (server.root_url) si se publica detrás de un balanceador; null = solo port-forward"
  type        = string
  default     = null
}

variable "alertas_desactivadas" {
  description = "Alertas de kube-prometheus-stack que no aplican a este clúster (por nombre)"
  type        = list(string)
  default     = []
}

locals {
  ns         = "monitoreo"
  en_sistema = { nodeSelector = var.selector_sistema }
  # Dashboards: solo los que sirven para la hackatón, en lugar de los ~25 que trae kube-prometheus-stack (AIX, MacOS,
  # multi-cluster, API server...): DNS, red y recursos por pod, discos y nodos. Son los del chart (versión de abajo),
  # copiados en dashboards/; el de los servidores ("Red Minecraft") lo pone modules/juego.
  dashboards = {
    coredns          = "CoreDNS"
    red-por-pod      = "Kubernetes / Networking / Namespace (Pods)"
    recursos-por-pod = "Kubernetes / Compute Resources / Namespace (Pods)"
    discos           = "Kubernetes / Persistent Volumes"
    nodos            = "Node Exporter / Nodes"
  }
}

resource "random_password" "grafana" {
  length  = 32
  special = false
}

resource "helm_release" "base" {
  namespace        = local.ns
  create_namespace = true
  name             = "monitoreo-base"
  repository       = "https://bedag.github.io/helm-charts"
  chart            = "raw"
  version          = "2.0.2"

  values = [yamlencode({
    resources = concat([{
      apiVersion = "v1"
      kind       = "Secret"
      metadata   = { name = "grafana-admin" }
      stringData = { "admin-user" = "admin", "admin-password" = random_password.grafana.result }
      }], [for archivo, titulo in local.dashboards : {
      apiVersion = "v1"
      kind       = "ConfigMap"
      metadata   = { name = "dashboard-${archivo}", labels = { grafana_dashboard = "1" }, annotations = { "mcnet/dashboard" = titulo } }
      data       = { "${archivo}.json" = file("${path.module}/dashboards/${archivo}.json") }
    }])
  })]
}

resource "helm_release" "kube_prometheus_stack" {
  namespace  = local.ns
  name       = "kube-prometheus-stack"
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"
  version    = "91.5.1"

  values = [yamlencode({
    # Ni EKS ni k3s exponen estos componentes del plano de control.
    kubeEtcd              = { enabled = false }
    kubeControllerManager = { enabled = false }
    kubeScheduler         = { enabled = false }
    kubeProxy             = { enabled = false }

    defaultRules = { disabled = { for a in var.alertas_desactivadas : a => true } }

    prometheus = {
      prometheusSpec = merge(local.en_sistema, {
        # Toma los PodMonitor, ServiceMonitor y PrometheusRule de cualquier namespace, no solo
        # los que tienen la etiqueta release del chart.
        serviceMonitorSelectorNilUsesHelmValues = false
        podMonitorSelectorNilUsesHelmValues     = false
        ruleSelectorNilUsesHelmValues           = false
        scrapeInterval                          = "15s"
        retention                               = "7d"
        retentionSize                           = "8GB"
        # Disco propio (la StorageClass predeterminada): si el nodo se va (spot), Prometheus vuelve en otro con el
        # historial que usan los equipos para diagnosticar. Sin disco, arrancaría vacío.
        storageSpec = {
          volumeClaimTemplate = {
            spec = { accessModes = ["ReadWriteOnce"], resources = { requests = { storage = "10Gi" } } }
          }
        }
      })
    }
    alertmanager       = { alertmanagerSpec = local.en_sistema }
    prometheusOperator = merge(local.en_sistema, { admissionWebhooks = { patch = local.en_sistema } })
    kube-state-metrics = merge(local.en_sistema, {
      # Exporta las recomendaciones del VPA (kube-state-metrics ya no las trae de fábrica):
      # kube_customresource_vpa_recomendacion{verticalpodautoscaler, container, resource}.
      rbac = {
        extraRules = [{ apiGroups = ["autoscaling.k8s.io"], resources = ["verticalpodautoscalers"], verbs = ["list", "watch"] }]
      }
      customResourceState = {
        enabled = true
        config = {
          kind = "CustomResourceStateMetrics"
          spec = {
            resources = [{
              groupVersionKind = { group = "autoscaling.k8s.io", kind = "VerticalPodAutoscaler", version = "v1" }
              labelsFromPath   = { verticalpodautoscaler = ["metadata", "name"], namespace = ["metadata", "namespace"] }
              metricNamePrefix = "kube_customresource"
              metrics = [for r in ["cpu", "memory"] : {
                name         = "vpa_recomendacion"
                help         = "Recomendación (target) del VPA por contenedor"
                commonLabels = { resource = r, unit = r == "cpu" ? "core" : "byte" }
                each = {
                  type = "Gauge"
                  gauge = {
                    path           = ["status", "recommendation", "containerRecommendations"]
                    labelsFromPath = { container = ["containerName"] }
                    valueFrom      = ["target", r]
                  }
                }
              }]
            }]
          }
        }
      }
    })
    grafana = merge(local.en_sistema, {
      # Sin los dashboards del chart: van los de local.dashboards (helm_release.base).
      defaultDashboardsEnabled = false
      # Visor sin contraseña para los participantes (por el ALB o por port-forward); admin sigue con usuario.
      # Con URL pública (EKS con subdominio, detrás del ALB), root_url hace que los enlaces y redirecciones de
      # Grafana usen ese nombre.
      "grafana.ini" = merge(
        { "auth.anonymous" = { enabled = true, org_role = "Viewer" } },
        var.grafana_url == null ? {} : { server = { root_url = var.grafana_url } },
      )
      admin = {
        existingSecret = "grafana-admin"
        userKey        = "admin-user"
        passwordKey    = "admin-password"
      }
      # El dashboard usa el datasource con uid "prometheus".
      datasources = {
        "datasources.yaml" = {
          apiVersion = 1
          datasources = [{
            name      = "Prometheus"
            uid       = "prometheus"
            type      = "prometheus"
            url       = "http://kube-prometheus-stack-prometheus.${local.ns}:9090"
            access    = "proxy"
            isDefault = true
            }, {
            name   = "Loki"
            uid    = "loki"
            type   = "loki"
            url    = "http://loki.${local.ns}:3100"
            access = "proxy"
          }]
        }
      }
      sidecar = {
        dashboards  = { searchNamespace = "ALL" }
        datasources = { defaultDatasourceEnabled = false }
      }
    })
  })]

  depends_on = [helm_release.base]
}

# VPA solo como recomendador: no cambia pods (los servidores se escalan por perfil, en una ventana).
resource "helm_release" "vpa" {
  namespace  = "kube-system"
  name       = "vertical-pod-autoscaler"
  repository = "https://kubernetes.github.io/autoscaler"
  chart      = "vertical-pod-autoscaler"
  version    = "0.13.0"

  values = [yamlencode({
    # Una réplica (el chart trae dos, con elección de líder): si se cae, solo se demoran las recomendaciones.
    # Sin PodDisruptionBudget: con una réplica y minAvailable 1 trabaría el drenado de su nodo (pasó el 13/10).
    recommender = merge(local.en_sistema, {
      enabled             = true
      replicas            = 1
      podDisruptionBudget = { enabled = false }
    })
    updater             = { enabled = false }
    admissionController = { enabled = false }
  })]
}

# Logs: Loki en un solo proceso (sin buckets: disco propio) y Alloy, que lee los logs de los pods
# por la API de Kubernetes (no necesita montar el disco de cada nodo) y se los manda.
resource "helm_release" "loki" {
  namespace  = local.ns
  name       = "loki"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "loki"
  version    = "7.3.0"

  values = [yamlencode({
    deploymentMode = "SingleBinary"
    loki = {
      auth_enabled  = false
      commonConfig  = { replication_factor = 1 }
      storage       = { type = "filesystem" }
      schemaConfig  = { configs = [{ from = "2026-01-01", store = "tsdb", object_store = "filesystem", schema = "v13", index = { prefix = "loki_index_", period = "24h" } }] }
      limits_config = { retention_period = "168h", volume_enabled = true }
      compactor     = { retention_enabled = true, delete_request_store = "filesystem" }
    }
    singleBinary = merge(local.en_sistema, {
      replicas    = 1
      persistence = { size = "5Gi" }
      resources = {
        requests = { cpu = "100m", memory = "256Mi" }
        limits   = { memory = "512Mi" }
      }
    })
    # Modo un solo proceso: sin los componentes del modo escalable ni cachés aparte.
    read         = { replicas = 0 }
    write        = { replicas = 0 }
    backend      = { replicas = 0 }
    chunksCache  = { enabled = false }
    resultsCache = { enabled = false }
    gateway      = { enabled = false }
    lokiCanary   = { enabled = false }
    test         = { enabled = false }
  })]

  # El namespace lo crea helm_release.base: sin esto, Terraform puede instalar Loki antes y falla con "namespaces
  # monitoreo not found" (pasó en la segunda prueba en AWS, 13/10/2026).
  depends_on = [helm_release.base]
}

resource "helm_release" "alloy" {
  namespace  = local.ns
  name       = "alloy"
  repository = "https://grafana.github.io/helm-charts"
  chart      = "alloy"
  version    = "1.12.1"

  values = [yamlencode({
    controller = merge(local.en_sistema, { type = "deployment", replicas = 1 })
    alloy = {
      resources = {
        requests = { cpu = "50m", memory = "128Mi" }
        limits   = { memory = "256Mi" }
      }
      configMap = {
        content = <<-EOT
          discovery.kubernetes "pods" {
            role = "pod"
            namespaces { names = ${jsonencode(var.logs_namespaces)} }
          }
          // Etiquetas de los logs: namespace, pod, contenedor y servidor (etiqueta mcnet/servidor).
          discovery.relabel "pods" {
            targets = discovery.kubernetes.pods.targets
            rule {
              source_labels = ["__meta_kubernetes_namespace"]
              target_label  = "namespace"
            }
            rule {
              source_labels = ["__meta_kubernetes_pod_name"]
              target_label  = "pod"
            }
            rule {
              source_labels = ["__meta_kubernetes_pod_container_name"]
              target_label  = "container"
            }
            rule {
              source_labels = ["__meta_kubernetes_pod_label_mcnet_servidor"]
              target_label  = "servidor"
            }
          }
          loki.source.kubernetes "pods" {
            targets    = discovery.relabel.pods.output
            forward_to = [loki.process.limpiar.receiver]
          }
          // La consola de Paper escribe colores y prompts (códigos ANSI): se sacan antes de guardar.
          // Entre comillas invertidas: Alloy no interpreta las barras como escapes.
          loki.process "limpiar" {
            stage.replace {
              expression = `(\x1b\[[0-9;?]*[A-Za-z=>]|>\.\.\.\.|\r)`
              replace    = ""
            }
            forward_to = [loki.write.loki.receiver]
          }
          loki.write "loki" {
            endpoint { url = "http://loki.${local.ns}:3100/loki/api/v1/push" }
          }
        EOT
      }
    }
  })]

  depends_on = [helm_release.loki]
}

output "namespace" {
  value = local.ns
}

# Contraseña del admin de Grafana (usuario admin; Secret grafana-admin): infra/equipo la copia a Secrets Manager para
# que el panel la muestre a la organización.
output "grafana_admin_password" {
  value     = random_password.grafana.result
  sensitive = true
}
