# Entrada de los jugadores: un NLB que crea EKS Auto Mode a partir de un Service de tipo LoadBalancer (clase
# eks.amazonaws.com/nlb, la predeterminada del clúster). TCP 25565 (Java, con PROXY protocol v2) y UDP 19132
# (Bedrock) en el mismo NLB, con destinos tipo IP: llega directo a los pods del proxy. Auto Mode crea también el SG
# del NLB (sus reglas salen de loadBalancerSourceRanges: falla sg-nlb) y abre el tráfico en el SG del clúster.
# https://docs.aws.amazon.com/eks/latest/userguide/auto-configure-nlb.html
#
# Probado el 13/10/2026: con dos SG con kubernetes.io/cluster/<clúster> en los nodos (el del módulo de EKS y el del
# clúster), Auto Mode no abría el tráfico y los health checks fallaban. Los nodos usan solo el SG del clúster
# (plataforma.tf), el único que la política de Auto Mode le deja modificar.
# https://docs.aws.amazon.com/eks/latest/userguide/auto-networking.html#auto-lb-consider

locals {
  puerto_juego = 25565
  # Puerto del contenedor del proxy (lo fija el chart minecraft-proxy): el NLB llega directo al pod.
  puerto_pod_proxy = 25577
  # Bedrock (Geyser en el proxy): UDP, mismo puerto en el NLB y en el pod.
  puerto_bedrock = 19132
  # Falla sg-nlb: en lugar de internet queda solo una IP /32.
  origenes_nlb = var.fallas.sg_nlb_origen != null ? [var.fallas.sg_nlb_origen] : ["0.0.0.0/0"]

  # Nombres fijos: verificar.sh, restos.sh y los registros DNS los buscan por nombre.
  nombre_nlb = "${local.nombre}-juego"
  # Etiquetas del proyecto en lo que crea Auto Mode (balanceador, target groups y SG), como "clave=valor,…".
  etiquetas_lb = join(",", [for k in sort(keys(local.etiquetas)) : "${k}=${local.etiquetas[k]}"])
}

resource "helm_release" "entrada_juego" {
  namespace  = module.juego.namespace
  name       = "entrada-juego"
  repository = "https://bedag.github.io/helm-charts"
  chart      = "raw"
  version    = "2.0.2"
  # Helm espera a que el Service tenga la dirección del NLB: recién ahí se lo puede leer (data.aws_lb.juego).
  wait = true

  values = [yamlencode({
    resources = [{
      apiVersion = "v1"
      kind       = "Service"
      metadata = {
        name = "juego"
        annotations = {
          "service.beta.kubernetes.io/aws-load-balancer-name"            = local.nombre_nlb
          "service.beta.kubernetes.io/aws-load-balancer-scheme"          = "internet-facing"
          "service.beta.kubernetes.io/aws-load-balancer-nlb-target-type" = "ip"
          # PROXY protocol v2 para que Velocity vea la IP del jugador. Es un
          # atributo de todos los target groups del Service, también el de UDP: Geyser lo espera
          # (haproxy_protocol_bedrock en juego.tf). La respuesta de Bedrock necesita además snatPolicy Disabled en el
          # NodeClass (plataforma.tf). También va en los health checks.
          # https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html#proxy-protocol
          "service.beta.kubernetes.io/aws-load-balancer-target-group-attributes" = "proxy_protocol_v2.enabled=true,deregistration_delay.timeout_seconds=30"
          # UDP no admite health check propio: los dos target groups miran el puerto Java del pod (si el proxy
          # responde, Geyser también corre).
          "service.beta.kubernetes.io/aws-load-balancer-healthcheck-protocol"     = "TCP"
          "service.beta.kubernetes.io/aws-load-balancer-healthcheck-port"         = tostring(local.puerto_pod_proxy)
          "service.beta.kubernetes.io/aws-load-balancer-additional-resource-tags" = local.etiquetas_lb
        }
      }
      spec = {
        type                     = "LoadBalancer"
        loadBalancerClass        = "eks.amazonaws.com/nlb"
        loadBalancerSourceRanges = local.origenes_nlb
        selector                 = { app = module.juego.servicio_proxy }
        ports = [
          { name = "java", port = local.puerto_juego, targetPort = "proxy", protocol = "TCP" },
          { name = "bedrock", port = local.puerto_bedrock, targetPort = "bedrock", protocol = "UDP" },
        ]
      }
    }]
  })]

  depends_on = [module.juego]
}

# El NLB que creó Auto Mode, para los registros DNS y las salidas (por nombre: si la anotación del nombre dejara de
# respetarse, la espera falla a los 10 minutos con un error claro).
resource "terraform_data" "espera_nlb" {
  triggers_replace = [helm_release.entrada_juego.id, local.nombre_nlb]

  provisioner "local-exec" {
    command = "aws elbv2 wait load-balancer-exists --names ${local.nombre_nlb} --region ${var.region} ${join(" ", local.perfil_cli)}"
  }
}

data "aws_lb" "juego" {
  name       = local.nombre_nlb
  depends_on = [terraform_data.espera_nlb]
}
