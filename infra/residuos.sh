#!/usr/bin/env bash
# ¿Queda algo de la hackatón en la cuenta? Todo lo del proyecto lleva Proyecto=hackaton-minecraft y Componente
# (bootstrap, compartido, panel o equipo; lo de cada equipo, además, Equipo=<nombre>): lo pone Terraform (default_tags) y,
# en lo que crean por su cuenta, Auto Mode (NodeClass) y el driver de EBS (StorageClass). Revisa:
#   1. todo lo etiquetado, con la API de etiquetas de AWS (región del perfil)
#   2. lo que cobra por hora o impide borrar la VPC, buscado por etiqueta y por nombre (por si perdió la etiqueta)
#   3. IAM, aparte: la API de etiquetas no lista usuarios ni roles
# Uso: residuos.sh          después de destruir-todos: solo puede quedar compartido, panel y bootstrap
#      residuos.sh --todo   al final, después de destruir también panel, compartido y bootstrap: no puede quedar nada
# Sale con 1 si encuentra residuos. La API de etiquetas puede mostrar unos minutos lo recién borrado: si aparece
# algo que la sección 2 no confirma, volver a correrlo.
set -uo pipefail
# shellcheck source=comun.sh
source "$(dirname "$0")/comun.sh"

proyecto=hackaton-minecraft
todo=0; [[ ${1:-} == --todo ]] && todo=1
residuos=0
queda() { echo "  RESIDUO  $*"; residuos=$((residuos + 1)); }
listar() { tr '\t' '\n' | grep -v -E '^(None)?$'; } # salida --output text de la CLI, un valor por línea

[[ $(visibilidad) == visible ]] || echo "AVISO: los recursos de Auto Mode están ocultos en EC2 (make visibilidad): nodos, discos e interfaces pueden no aparecer."

echo "== 1. Etiquetados Proyecto=$proyecto en $region"
inventario=$(aws_ resourcegroupstaggingapi get-resources --tag-filters "Key=Proyecto,Values=$proyecto" --output json) \
  || { echo "No se pudo consultar la API de etiquetas" >&2; exit 1; }
esperados=0
borrados=0
while IFS=$'\t' read -r componente equipo arn; do
  if ! vigente "$arn"; then borrados=$((borrados + 1)); continue; fi
  case $componente in
    equipo) queda "equipo $equipo: $arn" ;;
    compartido | bootstrap | panel)
      if [[ $todo == 1 ]]; then queda "$componente: $arn"; else esperados=$((esperados + 1)); echo "  esperado ($componente)  $arn"; fi ;;
    *) queda "sin Componente: $arn" ;;
  esac
done < <(jq -r '.ResourceTagMappingList[] | (.Tags | from_entries) as $t
                | [($t.Componente // "?"), ($t.Equipo // "-"), .ResourceARN] | @tsv' <<<"$inventario" | sort)
[[ $borrados -gt 0 ]] && echo "  ($borrados ya borrados que la API de etiquetas todavía muestra, o claves de KMS en borrado programado: no cuentan)"

echo "== 2. Lo que cobra por hora o bloquea la VPC (por etiqueta y por nombre)"
# Filtros de EC2: dentro de una llamada se combinan con Y; las dos búsquedas se juntan.
ec2_ids() { # ec2_ids <describe-…> <consulta> [filtros extra…]
  local accion=$1 q=$2; shift 2
  { aws_ ec2 "$accion" --filters "Name=tag:Proyecto,Values=$proyecto" "$@" --query "$q" --output text
    aws_ ec2 "$accion" --filters "Name=tag:eks:eks-cluster-name,Values=mc-*" "$@" --query "$q" --output text; } 2>/dev/null | listar | sort -u
}
for c in $(aws_ eks list-clusters --query "clusters[?starts_with(@, 'mc-')]" --output text | listar); do queda "clúster EKS $c"; done
for i in $(ec2_ids describe-instances 'Reservations[].Instances[].InstanceId' "Name=instance-state-name,Values=pending,running,stopping,stopped"); do queda "instancia $i"; done
for v in $(ec2_ids describe-volumes 'Volumes[].VolumeId'); do queda "disco EBS $v"; done
for e in $(ec2_ids describe-network-interfaces 'NetworkInterfaces[].NetworkInterfaceId'); do queda "interfaz de red $e"; done
for n in $(aws_ ec2 describe-nat-gateways --filter "Name=tag:Proyecto,Values=$proyecto" "Name=state,Values=pending,available,deleting" \
  --query 'NatGateways[].NatGatewayId' --output text | listar); do queda "NAT gateway $n"; done
for a in $(aws_ ec2 describe-addresses --filters "Name=tag:Proyecto,Values=$proyecto" --query 'Addresses[].AllocationId' --output text | listar); do queda "IP elástica $a"; done
for l in $(aws_ elbv2 describe-load-balancers --query "LoadBalancers[?starts_with(LoadBalancerName, 'mc-')].LoadBalancerName" --output text | listar); do queda "balanceador $l"; done
for d in $(aws_ rds describe-db-instances --query "DBInstances[?starts_with(DBInstanceIdentifier, 'mc-')].DBInstanceIdentifier" --output text | listar); do queda "base RDS $d"; done
for c in $(aws_ elasticache describe-serverless-caches --query "ServerlessCaches[?starts_with(ServerlessCacheName, 'mc-')].ServerlessCacheName" --output text | listar); do queda "caché ElastiCache $c"; done
# La contraseña de cada base (rds!db-…, sin las etiquetas del proyecto). RDS la borra con la base:
# https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-secrets-manager.html
for s in $(aws_ secretsmanager list-secrets --filters Key=owning-service,Values=rds --query "SecretList[?contains(Description, ':db:mc-')].Name" --output text | listar); do queda "secreto $s"; done
# EKS puede volver a crear su grupo de logs (sin etiquetas) si el plano de control escribe mientras se borra.
for g in $(aws_ logs describe-log-groups --log-group-name-prefix /aws/eks/mc- --query 'logGroups[].logGroupName' --output text | listar); do queda "grupo de logs $g"; done

if [[ $todo == 1 ]]; then
  dominio=$(sed -n 's/^dominio *= *"\(.*\)"/\1/p' "$infra/compartido/hackaton.auto.tfvars" 2>/dev/null)
  for b in $(aws_ s3api list-buckets --query "Buckets[?starts_with(Name, 'craftech-hackaton-')].Name" --output text | listar); do queda "bucket S3 $b"; done
  for r in mcnet/paper mcnet/proxy; do
    aws_ ecr describe-repositories --repository-names "$r" >/dev/null 2>&1 && queda "repositorio ECR $r"
  done
  [[ -n $dominio ]] && for z in $(aws_ route53 list-hosted-zones --query "HostedZones[?Name=='$dominio.'].Id" --output text | listar); do queda "zona Route 53 $dominio ($z)"; done
  aws_ budgets describe-budget --account-id "$(aws_ sts get-caller-identity --query Account --output text)" --budget-name hackaton-minecraft >/dev/null 2>&1 \
    && queda "presupuesto hackaton-minecraft"
fi

echo "== 3. IAM (global)"
etiqueta_iam() { # etiqueta_iam <role|user|policy> <nombre o ARN>: "<Componente> <Equipo>" si es del proyecto
  local tags
  case $1 in
    role) tags=$(aws_ iam list-role-tags --role-name "$2" --output json) ;;
    user) tags=$(aws_ iam list-user-tags --user-name "$2" --output json) ;;
    policy) tags=$(aws_ iam list-policy-tags --policy-arn "$2" --output json) ;;
  esac 2>/dev/null
  [[ -n $tags ]] || tags='{"Tags": []}'
  jq -r --arg p "$proyecto" '(.Tags | from_entries) as $t | select($t.Proyecto == $p) | "\($t.Componente // "?") \($t.Equipo // "-")"' <<<"$tags"
}
revisar_iam() { # revisar_iam <tipo> <descripción> <nombres…>
  local tipo=$1 desc=$2; shift 2
  for x in "$@"; do
    read -r componente equipo < <(etiqueta_iam "$tipo" "$x") || continue
    [[ -z ${componente:-} ]] && continue
    [[ $equipo == - ]] && equipo=""
    if [[ $componente == equipo || $todo == 1 ]]; then queda "$desc ${x##*/} ($componente${equipo:+ $equipo})"
    else esperados=$((esperados + 1)); echo "  esperado ($componente)  $desc ${x##*/}"; fi
  done
}
# Todo lo que el proyecto crea en IAM empieza con mc- (usuario y política del equipo, roles de EKS, nodos, pods y
# Flow Logs): se revisan las etiquetas solo de esos, no de los cientos de roles de la cuenta.
mapfile -t roles < <(aws_ iam list-roles --query "Roles[?starts_with(RoleName, 'mc-')].RoleName" --output text | listar)
mapfile -t usuarios < <(aws_ iam list-users --query "Users[?starts_with(UserName, 'mc-')].UserName" --output text | listar)
mapfile -t politicas < <(aws_ iam list-policies --scope Local --query "Policies[?starts_with(PolicyName, 'mc-')].Arn" --output text | listar)
revisar_iam role rol "${roles[@]}"
revisar_iam user usuario "${usuarios[@]}"
revisar_iam policy política "${politicas[@]}"

echo
if [[ $residuos == 0 ]]; then
  echo "OK: no quedan residuos$([[ $todo == 0 && $esperados -gt 0 ]] && echo " (siguen $esperados recursos de compartido, panel y bootstrap, como corresponde)")."
else
  if [[ $todo == 1 ]]; then echo "Quedan $residuos residuos. Limpieza final: ver infra/README.md (Residuos después de destruir)."
  else echo "Quedan $residuos residuos. Volver a correr make destruir-todos y, si siguen, borrarlos a mano."; fi
  echo "En la consola: Resource Groups → Tag Editor, etiqueta Proyecto=$proyecto, región $region."
fi
exit $((residuos > 0))
