# Plataforma del clúster sobre EKS Auto Mode: el NodeClass y los NodePools de donde salen los nodos, la
# StorageClass de los mundos y el monitoreo (módulo compartido con local). Karpenter, el registro de pods en
# los balanceadores y el driver de EBS vienen con Auto Mode: no se instalan.

locals {
  # Etiquetas de todo lo del equipo en AWS: las de Terraform (default_tags) y las que ponen Auto Mode (NodeClass) y
  # el driver de EBS (StorageClass) en lo que crean por fuera de Terraform.
  etiquetas = { Proyecto = "hackaton-minecraft", Componente = "equipo", Equipo = local.equipo }

  # https://docs.aws.amazon.com/eks/latest/userguide/create-node-pool.html#auto-supported-labels
  capacidad_nodos = ["spot", "on-demand"]
  familias_nodos  = ["m7i", "m7a", "m8i", "m8a", "c7i", "c7a", "c8i", "c8a"]

  # Requisitos comunes de los nodos. Claves de Auto Mode (eks.amazonaws.com/*), no las de Karpenter:
  # https://docs.aws.amazon.com/eks/latest/userguide/create-node-pool.html#auto-supported-labels
  requisitos_nodo = [
    # Familias de uso general, sin las variantes caras: en la primera prueba (13/10/2026), con c y m de generación
    # 7 en adelante, Auto Mode eligió m8azn y m8in (~US$ 0,07–0,09/h por nodo contra ~0,055 de m7i): spot elige
    # por precio y capacidad, y la tarifa de Auto Mode sale del precio on-demand del tipo, más alto en esas.
    # Tampoco las "flex": no garantizan el 100 % de la CPU y Minecraft depende de un núcleo
    # (https://aws.amazon.com/ec2/instance-types/m7i/). Varias familias: más capacidad spot de donde elegir.
    { key = "eks.amazonaws.com/instance-family", operator = "In", values = local.familias_nodos },
    # Spot, y on-demand si no hay capacidad: con las dos, Auto Mode prioriza spot. Spot cuesta ~55 % menos en EC2
    # (la tarifa de Auto Mode no cambia), pero AWS puede recuperar el nodo con 2 minutos de aviso y el servidor
    # se reinicia en otro: durante el evento no es una falla sembrada (docs/03). La cuota de spot por defecto es
    # de 5 vCPU por región: make cuotas.
    { key = "karpenter.sh/capacity-type", operator = "In", values = local.capacidad_nodos },
    { key = "kubernetes.io/arch", operator = "In", values = ["amd64"] },
  ]
  # Auto Mode reemplaza los nodos cuando sale una AMI nueva (más o menos una vez por semana) y a las 336 h:
  # durante el evento no se reemplaza ninguno por AMI ni se mueven pods para ahorrar. Levantar los equipos
  # menos de 14 días antes del evento.
  # https://docs.aws.amazon.com/eks/latest/userguide/create-node-pool.html#_disruption
  disrupcion_nodos = {
    consolidationPolicy = "WhenEmpty"
    consolidateAfter    = "2m"
    budgets             = [{ nodes = "0", reasons = ["Drifted"] }]
  }

  # vCPU del nodo según el perfil del servidor (su límite de CPU, ver modules/juego): sin esto, Auto Mode eligió
  # nodos de 4 vCPU (c8i.xlarge, m7i.xlarge) para servidores de 2, al doble de precio (13/10/2026).
  vcpu_perfil = { chico = 2, mediano = 4, grande = 8 }
  # Los NodePools de juego eligen su capacidad (spot u on-demand) por servidor: el resto de los requisitos es común.
  requisitos_juego = [for r in local.requisitos_nodo : r if r.key != "karpenter.sh/capacity-type"]

  # Un NodePool por servidor (juego-<servidor>), con su capacidad, el tamaño de su perfil y su tope de CPU: el
  # doble de lo que usa, para que un reemplazo (spot, AMI) pueda crear el nodo nuevo antes de que se vaya el viejo.
  # Agregar un mundo en var.servidores crea su NodePool.
  nodepools_juego = [for s, v in var.servidores : {
    apiVersion = "karpenter.sh/v1"
    kind       = "NodePool"
    metadata   = { name = "juego-${s}" }
    spec = {
      template = {
        metadata = { labels = { "mcnet/pool" = "juego", "mcnet/servidor" = s } }
        spec = {
          nodeClassRef = { group = "eks.amazonaws.com", kind = "NodeClass", name = "mcnet" }
          taints       = [{ key = "mcnet/juego", value = "true", effect = "NoSchedule" }]
          expireAfter  = "336h"
          requirements = concat(local.requisitos_juego, [
            { key = "karpenter.sh/capacity-type", operator = "In", values = v.capacidad },
            { key = "eks.amazonaws.com/instance-cpu", operator = "In", values = [tostring(local.vcpu_perfil[v.perfil])] },
          ])
        }
      }
      limits     = { cpu = local.vcpu_perfil[v.perfil] * v.replicas * 2 }
      disruption = local.disrupcion_nodos
    }
  }]
}

# NodeClass propio: subredes privadas y solo el SG principal del clúster que crea EKS (el que Auto Mode modifica
# para dejar pasar el tráfico de los balanceadores; ver eks.tf). Usa el rol de nodos que crea Auto Mode, que ya
# tiene su access entry.
# NodePool "sistema": proxy y monitoreo. NodePools "juego-<servidor>": uno por servidor (local.nodepools_juego),
# un nodo por réplica (lo asegura la antiafinidad de los pods).
# Red de los pods en el NodeClass (aparte para probarla sin AWS: equipo/tests).
locals {
  red_nodos = {
    # NetworkPolicy aplicadas: sin política, todo permitido. Hace falta además el ConfigMap
    # amazon-vpc-cni de abajo. https://docs.aws.amazon.com/eks/latest/userguide/auto-net-pol.html
    networkPolicy          = "DefaultAllow"
    networkPolicyEventLogs = "Disabled"
    # Sin SNAT: los pods salen con su IP (el NAT Gateway traduce al salir a internet). Con el valor por defecto
    # (Random), lo que un pod manda fuera de la VPC sale con la IP del nodo, y la respuesta de Bedrock (UDP: el NLB
    # conserva la IP del jugador y no se puede apagar) no coincide con el flujo del NLB y no llega al jugador.
    # Java no lo sufre: en TCP el origen es la IP privada del NLB, dentro de la VPC.
    # https://docs.aws.amazon.com/eks/latest/userguide/create-node-class.html
    # https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html#client-ip-preservation
    snatPolicy = "Disabled"
  }
}

resource "helm_release" "nodos" {
  namespace  = "kube-system"
  name       = "nodos"
  repository = "https://bedag.github.io/helm-charts"
  chart      = "raw"
  version    = "2.0.2"

  values = [yamlencode({
    resources = concat([
      {
        apiVersion = "eks.amazonaws.com/v1"
        kind       = "NodeClass"
        metadata   = { name = "mcnet" }
        spec = merge(local.red_nodos, {
          role                       = module.eks.node_iam_role_name
          subnetSelectorTerms        = [{ tags = { "karpenter.sh/discovery" = local.nombre } }]
          securityGroupSelectorTerms = [{ id = module.eks.cluster_primary_security_group_id }]
          # 20 GiB: la imagen más grande (Paper) ocupa ~1 GB; el mínimo de Auto Mode es 1 GiB.
          # https://docs.aws.amazon.com/eks/latest/userguide/create-node-class.html
          ephemeralStorage = { size = "20Gi" }
          # Red de los pods: ver local.red_nodos.
          tags = local.etiquetas
        })
      },
      {
        apiVersion = "v1"
        kind       = "ConfigMap"
        metadata   = { name = "amazon-vpc-cni", namespace = "kube-system" }
        data       = { "enable-network-policy-controller" = "true" }
      },
      {
        apiVersion = "karpenter.sh/v1"
        kind       = "NodePool"
        metadata   = { name = "sistema" }
        spec = {
          template = {
            metadata = { labels = { "mcnet/pool" = "sistema" } }
            spec = {
              nodeClassRef = { group = "eks.amazonaws.com", kind = "NodeClass", name = "mcnet" }
              expireAfter  = "336h"
              # Prometheus, Grafana y Loki no piden memoria y Auto Mode dimensiona por lo pedido: nodos de 8 GiB
              # o más para que no queden en uno chico (en local, lo de sistema usa ~3 GiB).
              requirements = concat(local.requisitos_nodo, [
                { key = "eks.amazonaws.com/instance-memory", operator = "Gt", values = ["7000"] },
              ])
            }
          }
          limits     = { cpu = 16 }
          disruption = local.disrupcion_nodos
        }
      },
    ], local.nodepools_juego)
  })]

  depends_on = [module.eks]
}

# metrics-server como add-on comunitario de EKS (sin costo propio; Auto Mode no lo trae): kubectl top para los
# equipos (el RBAC de acceso.tf ya lo permite) y uso real de CPU y memoria para el recomendador del VPA.
# Fuera de module.eks a propósito: el add-on recién queda ACTIVE con su pod corriendo, y en un equipo nuevo el
# NodePool "sistema" no existe hasta helm_release.nodos.
# https://docs.aws.amazon.com/eks/latest/userguide/community-addons.html
resource "aws_eks_addon" "metrics_server" {
  cluster_name  = module.eks.cluster_name
  addon_name    = "metrics-server"
  addon_version = "v0.9.0-eksbuild.11" # la predeterminada para 1.36 (aws eks describe-addon-versions, 13/10/2026)

  # Infra mínima: una réplica (trae dos) y sin PodDisruptionBudget, en los nodos de sistema. Su guía de escalado
  # pide 100m y 200 MiB para hasta 100 nodos; un equipo tiene ~10, así que reserva menos y el límite de memoria
  # queda en esos 200 MiB. Si kubectl top se demora o el pod reinicia por memoria, subirlo.
  # https://github.com/kubernetes-sigs/metrics-server#scaling
  configuration_values = jsonencode({
    replicas            = 1
    podDisruptionBudget = { enabled = false }
    nodeSelector        = { "mcnet/pool" = "sistema" }
    resources = {
      requests = { cpu = "20m", memory = "64Mi" }
      limits   = { memory = "200Mi" }
    }
  })
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [helm_release.nodos]
}

module "monitoreo" {
  source = "../modules/monitoreo"

  grafana_url = local.host_grafana != null ? "https://${local.host_grafana}/" : null

  # Sin nodos fijos: los pods esperan a que el NodePool "sistema" exista para que Auto Mode cree un nodo.
  depends_on = [helm_release.nodos]
}

# Discos de los mundos: gp3 cifrado, predeterminado del clúster, con el driver de EBS de Auto Mode.
# https://docs.aws.amazon.com/eks/latest/userguide/create-storage-class.html
resource "helm_release" "almacenamiento" {
  namespace  = "kube-system"
  name       = "almacenamiento"
  repository = "https://bedag.github.io/helm-charts"
  chart      = "raw"
  version    = "2.0.2"

  values = [yamlencode({
    resources = [{
      apiVersion           = "storage.k8s.io/v1"
      kind                 = "StorageClass"
      metadata             = { name = "gp3", annotations = { "storageclass.kubernetes.io/is-default-class" = "true" } }
      provisioner          = "ebs.csi.eks.amazonaws.com"
      volumeBindingMode    = "WaitForFirstConsumer"
      allowVolumeExpansion = true
      # Etiquetas del proyecto en cada disco (tagSpecification_N = "clave=valor"): equipo/restos.sh e
      # infra/residuos.sh encuentran los que queden después de destruir.
      # https://github.com/kubernetes-sigs/aws-ebs-csi-driver/blob/master/docs/tagging.md
      parameters = merge({ type = "gp3", encrypted = "true" }, {
        for i, k in sort(keys(local.etiquetas)) : "tagSpecification_${i + 1}" => "${k}=${local.etiquetas[k]}"
      })
    }]
  })]

  depends_on = [module.eks]
}
