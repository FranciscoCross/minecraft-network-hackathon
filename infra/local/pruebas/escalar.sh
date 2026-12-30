#!/usr/bin/env bash
# Runbook de escalado vertical: escalar.sh <servidor> <perfil>
# 1. Guarda el mundo. 2. Cambia el perfil en servidores.auto.tfvars.json (queda en el código: se mantiene).
# 3. Aplica: el pod se recrea con más recursos y, si no entra en su nodo, se muda (en EKS, Auto Mode
#    crea un nodo a medida; en local, al nodo "grande"). El disco del mundo lo acompaña.
# 4. Mide el corte del servidor y muestra dónde quedó.
set -euo pipefail
source "$(dirname "$0")/comun.sh"
srv=${1:?servidor}; perfil=${2:?chico|mediano|grande}
tfvars="$AQUI/../servidores.auto.tfvars.json"

antes=$(k get pod "$srv-0" -o jsonpath='{.spec.nodeName} {.metadata.labels.mcnet/perfil}')
echo "$(date +%H:%M:%S) $srv: $antes -> perfil $perfil"
rcon "$srv-0" save-all flush | tail -1

jq --arg s "$srv" --arg p "$perfil" '.servidores[$s].perfil = $p' "$tfvars" > "$tfvars.tmp" && mv "$tfvars.tmp" "$tfvars"

uid=$(k get pod "$srv-0" -o jsonpath='{.metadata.uid}')
mcping_interno "$srv:25565" --cada 1 --durante 600 > /tmp/escalar-ping.log 2>&1 &
ping_pid=$!
t0=$SECONDS
terraform -chdir="$AQUI/.." apply -auto-approve -input=false -no-color -target="module.juego.helm_release.servidor[\"$srv\"]" >/tmp/escalar-apply.log 2>&1 ||
  { echo "falló el apply"; tail -20 /tmp/escalar-apply.log; kill $ping_pid; exit 1; }
if ! esperar_pod_nuevo "$srv-0" "$uid" "${ESPERA:-600}"; then
  kill $ping_pid 2>/dev/null; limpiar_pingers
  echo "El pod no arrancó con el perfil $perfil. Motivo:"
  k get events --field-selector "involvedObject.name=$srv-0" --sort-by=.lastTimestamp | grep -E 'FailedScheduling|Failed|OOM' | tail -2 | cut -c1-300
  cat <<AYUDA
Para volver atrás: escalar.sh $srv <perfil anterior> y, si el pod sigue Pending, borrarlo a mano
(kubectl -n juego delete pod $srv-0): un StatefulSet no reemplaza solo un pod que nunca estuvo listo.
AYUDA
  exit 1
fi
listo=$((SECONDS - t0))
# Esperar a que el ping registre la vuelta y cortarlo.
for _ in $(seq 1 15); do grep -aq 'volvió' /tmp/escalar-ping.log && break; sleep 1; done
kill $ping_pid 2>/dev/null; wait $ping_pid 2>/dev/null || true
limpiar_pingers
echo "$(date +%H:%M:%S) listo $listo s después de aplicar; $(grep -aE 'volvió tras' /tmp/escalar-ping.log | tail -1 | sed 's/^[0-9:]* //' | sed 's/volvió tras/servidor sin responder durante/')"
tamanos | grep "^$srv-"
