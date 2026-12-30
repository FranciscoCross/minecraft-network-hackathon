# Mapa web del survival (BlueMap, puerto 8100 del pod), Grafana (puerto 3000) y Plan (puerto 8804 del lobby), en un
# ALB que crea EKS Auto Mode a partir de Ingress en juego y en monitoreo de un mismo IngressClass, con grupo: un
# solo ALB. https://docs.aws.amazon.com/eks/latest/userguide/auto-configure-alb.html
# Con subdominio: https://mapa.<equipo>.<dominio>, https://grafana.<equipo>.<dominio> y, si var.cidrs_admin tiene
# orígenes, https://plan.<equipo>.<dominio>, con un certificado de ACM (lo crea Terraform); sin subdominio, solo el
# mapa, por HTTP al DNS del ALB (Grafana y Plan quedan por port-forward).

locals {
  # port de los Services del mapa y de Plan (juego.tf), el que nombran los Ingress. El targetPort es el puerto del pod
  # (BlueMap 8100, Plan 8804): distintos a propósito, para que en la falla http-mapa se vea cuál es cuál.
  puerto_servicio_web = 80
  puerto_grafana      = 3000
  host_mapa           = local.dominio != null ? "mapa.${local.equipo}.${local.dominio}" : null
  host_grafana        = local.dominio != null ? "grafana.${local.equipo}.${local.dominio}" : null
  # Falla host-grafana: el Ingress pide otro nombre. El DNS y el certificado siguen con host_grafana, así que el
  # navegador llega al ALB con grafana.<equipo> y el ALB, sin regla para ese nombre, responde su 404 por defecto.
  host_ingress_grafana = var.fallas.grafana_host != null && local.dominio != null ? "${var.fallas.grafana_host}.${local.equipo}.${local.dominio}" : local.host_grafana
  # Plan no tiene login: solo se publica si hay orígenes en var.cidrs_admin.
  host_plan = local.dominio != null && length(var.cidrs_admin) > 0 && module.juego.servicio_plan != null ? "plan.${local.equipo}.${local.dominio}" : null

  nombre_alb = "${local.nombre}-web"
  # HTTP solo sin subdominio; con subdominio, HTTP redirige a HTTPS.
  puertos_alb = local.host_mapa == null ? jsonencode([{ HTTP = 80 }]) : jsonencode([{ HTTP = 80 }, { HTTPS = 443 }])
  anotaciones_alb = merge(
    { "alb.ingress.kubernetes.io/listen-ports" = local.puertos_alb },
    local.host_mapa == null ? {} : { "alb.ingress.kubernetes.io/ssl-redirect" = "443" },
  )

  # Plan: solo con orígenes en var.cidrs_admin (no tiene login); la regla exige que el origen esté ahí. Aparte del
  # helm_release para poder probarlo: los valores del release dependen del certificado (desconocido en el plan).
  ingress_plan = [for r in [{
    apiVersion = "networking.k8s.io/v1"
    kind       = "Ingress"
    metadata = {
      name      = "plan"
      namespace = module.juego.namespace
      annotations = merge(local.anotaciones_alb, {
        # La raíz redirige a la página del servidor (302): el health check acepta redirecciones.
        "alb.ingress.kubernetes.io/healthcheck-path"                                               = "/"
        "alb.ingress.kubernetes.io/success-codes"                                                  = "200-399"
        "alb.ingress.kubernetes.io/conditions.${coalesce(module.juego.servicio_plan, "sin-plan")}" = jsonencode([{ field = "source-ip", sourceIpConfig = { values = var.cidrs_admin } }])
      })
    }
    spec = {
      ingressClassName = "web"
      rules = [{
        host = local.host_plan
        http = { paths = [{ path = "/", pathType = "Prefix", backend = { service = { name = module.juego.servicio_plan, port = { number = local.puerto_servicio_web } } } }] }
      }]
    }
  }] : r if local.host_plan != null]
}

module "certificado_mapa" {
  source  = "terraform-aws-modules/acm/aws"
  version = "6.3.1"

  create_certificate        = local.host_mapa != null
  domain_name               = coalesce(local.host_mapa, "sin-dominio.invalid")
  subject_alternative_names = compact([local.host_grafana, local.host_plan])
  zone_id                   = try(local.compartido.zona_id, null)
  validation_method         = "DNS"
  wait_for_validation       = true
}

# La clase "web" (IngressClassParams e IngressClass) va en su propio release, antes que los Ingress: al destruir,
# Terraform borra primero los Ingress (y Auto Mode, el ALB) y después la clase. En un solo release Helm borraba todo
# a la vez, y si la clase se iba antes de que Auto Mode soltara el ALB, el Ingress quedaba con su finalizer y el
# destroy se cortaba a los 5 minutos (ensayo con tres equipos del 21/10/2026). Un equipo desplegado antes de este
# cambio no pasa con un apply (Helm no deja que clase-web adopte la clase de entrada-web): destruirlo y desplegarlo.
resource "helm_release" "clase_web" {
  namespace  = module.juego.namespace
  name       = "clase-web"
  repository = "https://bedag.github.io/helm-charts"
  chart      = "raw"
  version    = "2.0.2"

  values = [yamlencode({
    resources = [
      {
        # Lo común del ALB: nombre, grupo (un ALB para todos los Ingress), certificado, política TLS y etiquetas.
        apiVersion = "eks.amazonaws.com/v1"
        kind       = "IngressClassParams"
        metadata   = { name = "web" }
        spec = merge(
          {
            scheme           = "internet-facing"
            loadBalancerName = local.nombre_alb
            group            = { name = "web" }
            tags             = [for k in sort(keys(local.etiquetas)) : { key = k, value = local.etiquetas[k] }]
          },
          # jsonencode/jsondecode: las dos ramas tienen formas distintas.
          jsondecode(local.host_mapa == null ? "{}" : jsonencode({
            certificateARNs = [module.certificado_mapa.acm_certificate_arn]
            sslPolicy       = "ELBSecurityPolicy-TLS13-1-2-2021-06"
          })),
        )
      },
      {
        apiVersion = "networking.k8s.io/v1"
        kind       = "IngressClass"
        metadata   = { name = "web" }
        spec = {
          controller = "eks.amazonaws.com/alb"
          parameters = { apiGroup = "eks.amazonaws.com", kind = "IngressClassParams", name = "web" }
        }
      },
    ]
  })]

  depends_on = [helm_release.nodos]
}

resource "helm_release" "entrada_web" {
  namespace  = module.juego.namespace
  name       = "entrada-web"
  repository = "https://bedag.github.io/helm-charts"
  chart      = "raw"
  version    = "2.0.2"

  values = [yamlencode({
    resources = concat(
      [
        {
          apiVersion = "networking.k8s.io/v1"
          kind       = "Ingress"
          metadata = {
            name      = "mapa"
            namespace = module.juego.namespace
            annotations = merge(local.anotaciones_alb, {
              "alb.ingress.kubernetes.io/healthcheck-path" = "/"
            })
          }
          spec = {
            ingressClassName = "web"
            rules = [merge(
              local.host_mapa == null ? {} : { host = local.host_mapa },
              { http = { paths = [{ path = "/", pathType = "Prefix", backend = { service = { name = "survival-mapa", port = { number = local.puerto_servicio_web } } } }] } },
            )]
          }
        },
      ],
      # Grafana: solo con subdominio, y la regla exige además que el origen esté en var.cidrs_grafana.
      [for r in [{
        apiVersion = "networking.k8s.io/v1"
        kind       = "Ingress"
        metadata = {
          name      = "grafana"
          namespace = module.monitoreo.namespace
          annotations = merge(local.anotaciones_alb, {
            "alb.ingress.kubernetes.io/healthcheck-path"                         = "/api/health"
            "alb.ingress.kubernetes.io/conditions.kube-prometheus-stack-grafana" = jsonencode([{ field = "source-ip", sourceIpConfig = { values = var.cidrs_grafana } }])
          })
        }
        spec = {
          ingressClassName = "web"
          rules = [{
            host = local.host_ingress_grafana
            http = { paths = [{ path = "/", pathType = "Prefix", backend = { service = { name = "kube-prometheus-stack-grafana", port = { number = 80 } } } }] }
          }]
        }
      }] : r if local.host_grafana != null],
      local.ingress_plan,
    )
  })]

  depends_on = [module.juego, module.monitoreo, helm_release.clase_web]
}

# Auto Mode crea el ALB uno o dos minutos después del Ingress, y Helm no espera Ingress: se espera acá, para leerlo.
resource "terraform_data" "espera_alb" {
  triggers_replace = [helm_release.entrada_web.id, local.nombre_alb]

  provisioner "local-exec" {
    command = "aws elbv2 wait load-balancer-exists --names ${local.nombre_alb} --region ${var.region} ${join(" ", local.perfil_cli)}"
  }
}

data "aws_lb" "web" {
  name       = local.nombre_alb
  depends_on = [terraform_data.espera_alb]
}
