#!/usr/bin/env bash
# Antes de destruir un equipo: borra lo que Kubernetes creó en AWS por fuera de Terraform, mientras los
# controladores de Auto Mode que lo limpian (nodos, driver de EBS) siguen vivos. Si se destruye el clúster primero,
# los nodos de juego y los discos de los mundos quedan huérfanos y siguen cobrando.
# Uso: vaciar.sh <equipo>   (lo llama make destruir)
set -uo pipefail
# shellcheck source=../comun.sh
source "$(dirname "$0")/../comun.sh"

eq=${1:?Uso: vaciar.sh <equipo>}
ctx=mc-$eq
# Kubeconfig propio del equipo: no toca ~/.kube/config (varios equipos se vacían en paralelo).
kc="$infra/equipo/.kube/$eq"
k() { command kubectl --kubeconfig "$kc" --context "$ctx" "$@"; }

aws_ eks describe-cluster --name "mc-$eq" >/dev/null 2>&1 || { echo "No hay clúster mc-$eq: nada que vaciar"; exit 0; }
aws_ eks update-kubeconfig --name "mc-$eq" --alias "$ctx" --kubeconfig "$kc" >/dev/null

echo "== Balanceadores (Auto Mode los creó desde el Service juego y los Ingress)"
# Primero, y esperando a que AWS los borre (~5 min): si se destruye el clúster antes, el NLB, el ALB y sus SG quedan
# huérfanos y la VPC no se puede borrar.
k delete ingress --all -A --ignore-not-found --wait=true --timeout=10m
k get svc -A -o json | jq -r '.items[] | select(.spec.type == "LoadBalancer") | "\(.metadata.namespace) \(.metadata.name)"' \
  | while read -r ns svc; do k -n "$ns" delete svc "$svc" --ignore-not-found --wait=true --timeout=10m; done
aws_ elbv2 wait load-balancers-deleted --names "mc-$eq-juego" "mc-$eq-web" 2>/dev/null \
  && echo "OK: sin balanceadores" || echo "AVISO: los balanceadores mc-$eq-juego y mc-$eq-web siguen; restos.sh los va a mostrar"

echo "== Cargas con disco (juego y monitoreo)"
k -n monitoreo delete prometheus,alertmanager --all --ignore-not-found --wait=false 2>/dev/null
for ns in juego monitoreo; do k -n "$ns" delete statefulsets,deployments --all --ignore-not-found --wait=true --timeout=5m; done

echo "== Discos (PVC → volúmenes EBS)"
k delete pvc --all -A --wait=true --timeout=5m
for _ in $(seq 60); do [[ $(k get pv --no-headers 2>/dev/null | wc -l) -eq 0 ]] && break; sleep 5; done
restantes=$(k get pv --no-headers 2>/dev/null | wc -l)
[[ $restantes -eq 0 ]] && echo "OK: sin volúmenes" || echo "AVISO: quedan $restantes volúmenes; restos.sh los va a mostrar"

echo "== PodDisruptionBudgets"
# Sin NodePools no hay a dónde mover nada: un PDB (el del recomendador de VPA, en kube-system) deja el último nodo
# esperando 24 h (terminationGracePeriod de Auto Mode). Pasó en la primera prueba (13/10/2026).
k delete pdb --all -A --ignore-not-found 2>/dev/null

echo "== Nodos (Auto Mode)"
# Solo los NodePools propios: el integrado "system" lo administra Auto Mode y no se puede borrar.
mapfile -t propios < <(k get nodepools -o name | grep -vE '/(system|general-purpose)$')
[[ ${#propios[@]} -gt 0 ]] && k delete "${propios[@]}" --ignore-not-found --wait=true --timeout=10m
for _ in $(seq 60); do [[ $(k get nodeclaims --no-headers 2>/dev/null | wc -l) -eq 0 ]] && break; sleep 10; done
restantes=$(k get nodeclaims --no-headers 2>/dev/null | wc -l)
[[ $restantes -eq 0 ]] && echo "OK: sin nodos" || { echo "FALLA: quedan $restantes nodos de Auto Mode"; exit 1; }
