#!/usr/bin/env bash
# Ensaya una interrupción de spot en el nodo de un servidor y mide cuánto tarda en volver. Borra el NodeClaim
# del nodo: Auto Mode lo saca como ante el aviso real (taint, desalojo, nodo nuevo), pero sin el plazo de
# 2 minutos. El aviso real se puede mandar con AWS FIS (aws:ec2:send-spot-instance-interruptions); no está
# confirmado que funcione con las instancias administradas de Auto Mode.
# https://karpenter.sh/docs/concepts/disruption/
# Uso: simular-spot.sh <equipo> [servidor|proxy]   (por defecto, survival). SI=1 no pide confirmación.
# Durante el evento no: el servidor se cae de verdad unos minutos.
set -uo pipefail
# shellcheck source=../comun.sh
source "$(dirname "$0")/../comun.sh"

eq=${1:?Uso: simular-spot.sh <equipo> [servidor|proxy]}
servidor=${2:-survival}
ctx=mc-$eq
kc="$infra/equipo/.kube/$eq"
k() { command kubectl --kubeconfig "$kc" --context "$ctx" "$@"; }
aws_ eks update-kubeconfig --name "mc-$eq" --alias "$ctx" --kubeconfig "$kc" >/dev/null || { echo "No se pudo configurar kubectl"; exit 1; }

if [[ $servidor == proxy ]]; then sel=app=proxy-minecraft-proxy; else sel=mcnet/servidor=$servidor; fi
pod=$(k -n juego get pods -l "$sel" -o jsonpath='{.items[0].metadata.name}')
nodo=$(k -n juego get pod "$pod" -o jsonpath='{.spec.nodeName}' 2>/dev/null)
claim=$(k get nodeclaims -o jsonpath="{range .items[?(@.status.nodeName==\"$nodo\")]}{.metadata.name}{end}")
[[ -n $pod && -n $nodo && -n $claim ]] || { echo "No encontré el pod, el nodo o el NodeClaim de $servidor"; exit 1; }
pods=$(k -n juego get pods -l "$sel" --no-headers | grep -c .)
echo "$servidor: $pods pod(s); se interrumpe el nodo $nodo (NodeClaim $claim), donde corre $pod"
[[ ${SI:-} == 1 ]] || { read -rp "¿Seguir? [s/N] " r; [[ $r == s ]] || exit 0; }

inicio=$(date +%s)
marca() { echo "+$(( $(date +%s) - inicio )) s  $*"; }
k delete nodeclaim "$claim" --wait=false >/dev/null && marca "NodeClaim borrado"

# Pods listos (todos sus contenedores ready): "<en el nodo interrumpido> <en otros nodos>".
listos() {
  k -n juego get pods -l "$sel" -o jsonpath='{range .items[*]}{.spec.nodeName} {.status.containerStatuses[*].ready}{"\n"}{end}' \
    | awk -v viejo="$nodo" '$1 != "" { ok = 1; for (i = 2; i <= NF; i++) if ($i != "true") ok = 0; if ($1 == viejo) v += ok; else o += ok }
                            END { print v + 0, o + 0 }'
}
taint=0 fuera=0 caida=0
for _ in $(seq 180); do
  if [[ $taint == 0 ]] && k get node "$nodo" -o jsonpath='{.spec.taints[*].key}' 2>/dev/null | grep -q 'karpenter.sh/disrupted'; then
    taint=1; marca "el nodo tiene el taint karpenter.sh/disrupted (lo que mira la alerta NodoReemplazadoPorAWS)"
  fi
  read -r viejos otros < <(listos)
  if [[ $caida == 0 ]] && (( viejos + otros < pods )); then
    caida=$(date +%s); marca "$servidor: $(( viejos + otros )) de $pods pod(s) listos"
  fi
  if [[ $fuera == 0 ]] && ! k get node "$nodo" >/dev/null 2>&1; then fuera=1; marca "el nodo $nodo ya no existe"; fi
  if (( otros >= pods )); then
    marca "$servidor: $pods pod(s) listos fuera del nodo interrumpido ($(k -n juego get pods -l "$sel" -o jsonpath='{.items[*].spec.nodeName}'))"
    (( caida > 0 )) && echo "Tiempo con menos pods listos que los pedidos: $(( $(date +%s) - caida )) s"
    [[ $taint == 1 ]] || echo "AVISO: no se vio el taint karpenter.sh/disrupted: revisar la alerta NodoReemplazadoPorAWS"
    exit 0
  fi
  sleep 5
done
marca "$servidor no volvió en 15 minutos: revisar con kubectl -n juego get pods,events"
exit 1
