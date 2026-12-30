# Acceso al clúster y a la cuenta.
#
# Organizadores: admin en el clúster (los ARN de compartido/organizadores, que incluyen a quien aplicó compartido y
# los roles del panel, más quien aplica ahora).
# Participantes: un usuario de IAM por equipo, solo consola (sin claves de acceso). Pueden ver la red de la
# cuenta y modificar únicamente lo de red que tiene la etiqueta Equipo=<su equipo>. Las acciones Describe de
# EC2 no admiten permisos por recurso, así que ven los recursos de los otros equipos pero no los tocan
# (https://docs.aws.amazon.com/service-authorization/latest/reference/list_amazonec2.html).
# Usan CloudShell para kubectl y aws (https://docs.aws.amazon.com/cloudshell/latest/userguide/vm-specs.html).
#
# La contraseña de consola no pasa por Terraform: la genera equipo/credenciales.sh y la guarda en el secreto
# mcnet/<equipo>/consola de Secrets Manager, que solo leen los organizadores.

data "aws_iam_session_context" "actual" {
  arn = data.aws_caller_identity.actual.arn
}

data "aws_caller_identity" "actual" {}

locals {
  cuenta = data.aws_caller_identity.actual.account_id
  # Mismo nombre que crea bootstrap y que usa iniciar() de comun.sh para el backend.
  bucket_estado = "craftech-hackaton-tfstate-${local.cuenta}"
  grupo_k8s     = "mcnet:participantes"

  # Admins: organizadores de compartido y quien aplica, con la clave sacada del ARN. Así el conjunto no depende de
  # quién aplica: antes, el admin de quien aplicaba (enable_cluster_creator_admin_permissions) se reemplazaba cuando
  # aplicaba otro (el panel, desde CodeBuild) y la organización perdía el acceso.
  organizadores = sort(distinct(concat(try(local.compartido.organizadores, []), [data.aws_iam_session_context.actual.issuer_arn])))

  accesos_eks = merge(
    { for arn in local.organizadores : "admin-${substr(sha1(arn), 0, 10)}" => {
      principal_arn = arn
      policy_associations = {
        admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    } },
    {
      participantes = {
        principal_arn = aws_iam_user.participantes.arn
        # Ver nodos, NodePools, NodeClaims y TargetGroupBindings, y llegar a Grafana (RBAC en helm_release.acceso).
        kubernetes_groups = [local.grupo_k8s]
        policy_associations = {
          ver = {
            policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"
            access_scope = { type = "cluster" }
          }
          editar_juego = {
            policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSEditPolicy"
            access_scope = { type = "namespace", namespaces = ["juego"] } # literal: module.juego depende del clúster
          }
        }
      }
    },
  )
}

resource "aws_iam_user" "participantes" {
  name = "${local.nombre}-equipo"
  # Sin path: EKS documenta access entries con path solo para roles
  # (https://docs.aws.amazon.com/eks/latest/userguide/creating-access-entries.html).
  # Borra también el perfil de consola que crea credenciales.sh.
  force_destroy = true
}

resource "aws_secretsmanager_secret" "consola" {
  name                    = "mcnet/${local.equipo}/consola"
  description             = "Usuario y contraseña de consola del equipo ${local.equipo} (los carga equipo/credenciales.sh)"
  recovery_window_in_days = 0
}

# Admin de Grafana del equipo (el usuario admin; los participantes entran como visor sin contraseña). Una copia del
# Secret grafana-admin del clúster, para que el panel la muestre a la organización sin kubectl. Los equipos no leen
# Secrets Manager (política Nunca, abajo).
resource "aws_secretsmanager_secret" "grafana" {
  name                    = "mcnet/${local.equipo}/grafana"
  description             = "Usuario y contraseña del admin de Grafana del equipo ${local.equipo}"
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "grafana" {
  secret_id = aws_secretsmanager_secret.grafana.id
  secret_string = jsonencode({
    usuario    = "admin"
    contrasena = module.monitoreo.grafana_admin_password
    url        = local.host_grafana != null ? "https://${local.host_grafana}" : null
  })
}

resource "aws_iam_user_policy_attachment" "participantes" {
  # Sin IAMUserChangePassword: el usuario es compartido y un cambio dejaría afuera al resto del equipo.
  for_each = toset(["arn:aws:iam::aws:policy/AWSCloudShellFullAccess"])

  user       = aws_iam_user.participantes.name
  policy_arn = each.value
}

resource "aws_iam_policy" "participantes" {
  name        = "${local.nombre}-troubleshooting"
  path        = "/hackaton/"
  description = "Ver la red de la cuenta y arreglar la del equipo ${local.equipo}"
  policy      = data.aws_iam_policy_document.participantes.json
}

resource "aws_iam_user_policy_attachment" "troubleshooting" {
  user       = aws_iam_user.participantes.name
  policy_arn = aws_iam_policy.participantes.arn
}

data "aws_iam_policy_document" "participantes" {
  # Lectura: lo que hace falta para diagnosticar red, balanceadores, DNS, nodos, base, Valkey y métricas.
  statement {
    sid = "Ver"
    actions = [
      "ec2:Describe*",
      "ec2:GetSecurityGroupsForVpc",
      "elasticloadbalancing:Describe*",
      "route53:Get*",
      "route53:List*",
      "acm:Describe*",
      "acm:List*",
      "eks:Describe*",
      "eks:List*",
      "rds:Describe*",
      "rds:ListTagsForResource",
      "elasticache:Describe*",
      "elasticache:ListTagsForResource",
      "autoscaling:Describe*",
      "cloudwatch:Describe*",
      "cloudwatch:Get*",
      "cloudwatch:List*",
      "logs:DescribeLogGroups",
      "logs:DescribeQueries",
      "logs:GetQueryResults",
      "logs:StopQuery",
      "servicequotas:Get*",
      "servicequotas:List*",
      "tag:GetResources",
    ]
    resources = ["*"]
  }

  # Ver pods y nodos desde la consola de EKS (además de kubectl).
  statement {
    sid       = "ConsolaEKS"
    actions   = ["eks:AccessKubernetesApi"]
    resources = [module.eks.cluster_arn]
  }

  # Flow Logs de su VPC (pista principal de las fallas de NACL y rutas).
  statement {
    sid = "FlowLogs"
    actions = [
      "logs:DescribeLogStreams",
      "logs:FilterLogEvents",
      "logs:GetLogEvents",
      "logs:GetLogGroupFields",
      "logs:StartQuery",
      "logs:StartLiveTail",
    ]
    resources = [module.vpc.vpc_flow_log_destination_arn, "${module.vpc.vpc_flow_log_destination_arn}:*"]
  }

  # Arreglar red: solo sobre recursos con su etiqueta.
  statement {
    sid = "ArreglarRed"
    actions = [
      "ec2:AuthorizeSecurityGroupIngress",
      "ec2:AuthorizeSecurityGroupEgress",
      "ec2:RevokeSecurityGroupIngress",
      "ec2:RevokeSecurityGroupEgress",
      "ec2:ModifySecurityGroupRules",
      "ec2:UpdateSecurityGroupRuleDescriptionsIngress",
      "ec2:UpdateSecurityGroupRuleDescriptionsEgress",
      "ec2:CreateNetworkAclEntry",
      "ec2:ReplaceNetworkAclEntry",
      "ec2:DeleteNetworkAclEntry",
      "ec2:ReplaceNetworkAclAssociation",
      "ec2:CreateRoute",
      "ec2:ReplaceRoute",
      "ec2:DeleteRoute",
      "ec2:ReplaceRouteTableAssociation",
      "elasticloadbalancing:ModifyListener",
      "elasticloadbalancing:ModifyListenerAttributes",
      "elasticloadbalancing:ModifyLoadBalancerAttributes",
      "elasticloadbalancing:ModifyTargetGroup",
      "elasticloadbalancing:ModifyTargetGroupAttributes",
      "elasticloadbalancing:SetSecurityGroups",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Equipo"
      values   = [local.equipo]
    }
  }

  # Una regla nueva de un SG es un recurso propio (security-group-rule) que todavía no tiene etiqueta; el SG,
  # que sí la tiene, lo exige el statement anterior.
  statement {
    sid       = "ReglasNuevas"
    actions   = ["ec2:AuthorizeSecurityGroupIngress", "ec2:AuthorizeSecurityGroupEgress", "ec2:ModifySecurityGroupRules"]
    resources = ["arn:aws:ec2:${var.region}:${local.cuenta}:security-group-rule/*"]
  }

  # Las reglas de la base y de Valkey dejan entrar desde el SG del clúster: al editarlas, AWS pide el permiso también
  # sobre el SG nombrado, que crea EKS sin la etiqueta Equipo. Sin esto, sg-db no se puede arreglar (probado en
  # creeper el 28/10/2026: "not authorized to perform: ec2:ModifySecurityGroupRules" sobre eks-cluster-sg-mc-<equipo>).
  statement {
    sid       = "SGDelClusterReferenciado"
    actions   = ["ec2:AuthorizeSecurityGroupIngress", "ec2:RevokeSecurityGroupIngress", "ec2:ModifySecurityGroupRules"]
    resources = ["arn:aws:ec2:${var.region}:${local.cuenta}:security-group/${module.eks.cluster_primary_security_group_id}"]
  }

  # DNS: la zona es compartida y Route 53 no admite etiquetas en condiciones; se limita por nombre.
  # https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/specifying-rrset-conditions.html
  dynamic "statement" {
    for_each = local.dominio != null ? [1] : []
    content {
      sid       = "ArreglarDNS"
      actions   = ["route53:ChangeResourceRecordSets"]
      resources = ["arn:aws:route53:::hostedzone/${local.compartido.zona_id}"]
      condition {
        test     = "ForAllValues:StringLike"
        variable = "route53:ChangeResourceRecordSetsNormalizedRecordNames"
        values   = ["*.${local.equipo}.${lower(local.dominio)}"]
      }
    }
  }

  # Ni el estado de Terraform (contiene las fallas y contraseñas) ni los artefactos, ni etiquetas: cambiar
  # Equipo en un recurso ajeno le daría permiso de escritura sobre él.
  statement {
    sid    = "Nunca"
    effect = "Deny"
    actions = [
      "s3:*",
      "secretsmanager:GetSecretValue",
      "ec2:CreateTags",
      "ec2:DeleteTags",
      "elasticloadbalancing:AddTags",
      "elasticloadbalancing:RemoveTags",
      "route53:ChangeTagsForResource",
      # Solo CloudShell: el usuario no tiene claves de acceso, y esto niega "aws login" (la CLI de una notebook con
      # las credenciales de la consola) aunque alguien le agregue SignInLocalDevelopmentAccess. Probado el 29/10/2026:
      # con ese permiso, aws login andaba desde una notebook.
      # https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-sign-in.html
      "signin:AuthorizeOAuth2Access",
      "signin:CreateOAuth2Token",
      "iam:CreateAccessKey",
    ]
    resources = ["*"]
  }
}

# RBAC que no cubren las access policies: nodos, NodePools, NodeClass y TargetGroupBindings (lectura), y
# port-forward a Grafana, Prometheus y Alertmanager (Grafana entra como visor sin contraseña).
resource "helm_release" "acceso" {
  namespace  = "kube-system"
  name       = "acceso"
  repository = "https://bedag.github.io/helm-charts"
  chart      = "raw"
  version    = "2.0.2"

  values = [yamlencode({
    resources = [
      {
        apiVersion = "rbac.authorization.k8s.io/v1"
        kind       = "ClusterRole"
        metadata   = { name = "mcnet-participantes" }
        rules = [
          { apiGroups = [""], resources = ["nodes", "persistentvolumes"], verbs = ["get", "list", "watch"] },
          { apiGroups = ["storage.k8s.io"], resources = ["storageclasses"], verbs = ["get", "list", "watch"] },
          { apiGroups = ["karpenter.sh"], resources = ["nodepools", "nodeclaims"], verbs = ["get", "list", "watch"] },
          # Recursos de Auto Mode: NodeClass y TargetGroupBinding (en juego también los ve por la política Edit).
          { apiGroups = ["eks.amazonaws.com"], resources = ["nodeclasses", "targetgroupbindings"], verbs = ["get", "list", "watch"] },
          { apiGroups = ["metrics.k8s.io"], resources = ["nodes", "pods"], verbs = ["get", "list"] },
        ]
      },
      {
        apiVersion = "rbac.authorization.k8s.io/v1"
        kind       = "ClusterRoleBinding"
        metadata   = { name = "mcnet-participantes" }
        roleRef    = { apiGroup = "rbac.authorization.k8s.io", kind = "ClusterRole", name = "mcnet-participantes" }
        subjects   = [{ apiGroup = "rbac.authorization.k8s.io", kind = "Group", name = local.grupo_k8s }]
      },
      {
        apiVersion = "rbac.authorization.k8s.io/v1"
        kind       = "Role"
        metadata   = { name = "mcnet-participantes", namespace = module.monitoreo.namespace }
        rules = [
          { apiGroups = [""], resources = ["pods", "services"], verbs = ["get", "list"] },
          { apiGroups = [""], resources = ["pods/portforward"], verbs = ["create"] },
          # Solo el Ingress de Grafana: la falla host-grafana se arregla editándolo.
          { apiGroups = ["networking.k8s.io"], resources = ["ingresses"], resourceNames = ["grafana"], verbs = ["get", "update", "patch"] },
        ]
      },
      {
        apiVersion = "rbac.authorization.k8s.io/v1"
        kind       = "RoleBinding"
        metadata   = { name = "mcnet-participantes", namespace = module.monitoreo.namespace }
        roleRef    = { apiGroup = "rbac.authorization.k8s.io", kind = "Role", name = "mcnet-participantes" }
        subjects   = [{ apiGroup = "rbac.authorization.k8s.io", kind = "Group", name = local.grupo_k8s }]
      },
    ]
  })]

  depends_on = [module.monitoreo]
}
