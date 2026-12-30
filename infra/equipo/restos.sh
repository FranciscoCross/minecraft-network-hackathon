#!/usr/bin/env bash
# Después de destruir un equipo: busca recursos que sigan existiendo (y cobrando).
# Uso: restos.sh <equipo>   (lo llama make destruir). Sale con 1 si encuentra algo.
set -uo pipefail
# shellcheck source=../comun.sh
source "$(dirname "$0")/../comun.sh"

eq=${1:?Uso: restos.sh <equipo>}
encontrado=0
mostrar() { [[ -n $2 ]] && { echo "QUEDA ($1):"; sed 's/^/  /' <<<"$2"; encontrado=1; }; }

[[ $(visibilidad) == visible ]] || echo "AVISO: los recursos administrados de Auto Mode están ocultos en EC2 (make visibilidad): nodos, discos e interfaces pueden no aparecer abajo."

# Todo lo etiquetado Equipo=<eq>: lo de Terraform (default_tags), nodos y discos de Auto Mode (NodeClass y StorageClass).
# La API de etiquetas muestra un tiempo lo recién borrado: vigente (comun.sh) pregunta a cada servicio si sigue.
mostrar "etiqueta Equipo=$eq" "$(aws_ resourcegroupstaggingapi get-resources --tag-filters "Key=Equipo,Values=$eq" \
  --query 'ResourceTagMappingList[].ResourceARN' --output text | tr '\t' '\n' | grep -v '^$' \
  | while read -r arn; do vigente "$arn" && echo "$arn"; done)"
mostrar "instancias" "$(aws_ ec2 describe-instances --filters "Name=tag:eks:eks-cluster-name,Values=mc-$eq" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId' --output text | tr '\t' '\n' | grep -v '^$')"
mostrar "discos" "$(aws_ ec2 describe-volumes --filters "Name=tag:eks:eks-cluster-name,Values=mc-$eq" --query 'Volumes[].VolumeId' --output text | tr '\t' '\n' | grep -v '^$')"
# Interfaces de red de los nodos y pods (Auto Mode las etiqueta con el nombre del clúster).
mostrar "interfaces de red" "$(aws_ ec2 describe-network-interfaces --filters "Name=tag:eks:eks-cluster-name,Values=mc-$eq" \
  --query 'NetworkInterfaces[].NetworkInterfaceId' --output text | tr '\t' '\n' | grep -v '^$')"
mostrar "balanceadores" "$(aws_ elbv2 describe-load-balancers --query "LoadBalancers[?starts_with(LoadBalancerName, 'mc-$eq')].LoadBalancerName" --output text | tr '\t' '\n' | grep -v '^$')"
mostrar "clúster" "$(aws_ eks list-clusters --query "clusters[?@ == 'mc-$eq']" --output text)"
mostrar "base RDS" "$(aws_ rds describe-db-instances --query "DBInstances[?DBInstanceIdentifier == 'mc-$eq'].DBInstanceIdentifier" --output text)"
mostrar "caché ElastiCache" "$(aws_ elasticache describe-serverless-caches --query "ServerlessCaches[?ServerlessCacheName == 'mc-$eq'].ServerlessCacheName" --output text 2>/dev/null)"

[[ $encontrado == 0 ]] && echo "OK: no quedan recursos de $eq" || echo "Revisar y borrar a mano lo que quedó (o volver a correr make destruir EQUIPO=$eq)."
exit $encontrado
