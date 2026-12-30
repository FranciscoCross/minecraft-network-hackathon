#!/usr/bin/env bash
# Prueba 3: matar el survival (una sola réplica: su mundo es único).
# Esperado: guarda el mundo al recibir SIGTERM, vuelve solo y lo guardado persiste en su disco.
set -uo pipefail
source "$(dirname "$0")/comun.sh"

esperar_listos 600 >/dev/null || exit 1
marca="prueba$RANDOM"
rcon survival-0 scoreboard objectives add "$marca" dummy
echo "$(date +%H:%M:%S) marca creada en el mundo: $marca; borro pod/survival-0"
uid=$(k get pod survival-0 -o jsonpath='{.metadata.uid}')
k logs -f survival-0 -c survival --since=1s > /tmp/survival-apagado.log 2>&1 &
# Cuándo termina cada contenedor del pod.
( while k get pod survival-0 -o json 2>/dev/null | jq -e --arg u "$uid" '.metadata.uid == $u' >/dev/null; do
    k get pod survival-0 -o json 2>/dev/null | jq -r --arg u "$uid" 'select(.metadata.uid == $u) | .status.containerStatuses[] | select(.state.terminated) | "\(.name) \(.state.terminated.reason) código=\(.state.terminated.exitCode)"'
    sleep 1
  done | awk -v t0="$(date +%s)" '!visto[$0]++ { print "  +" (systime() - t0) " s: " $0 }' ) &
t0=$SECONDS
k delete pod survival-0 --wait=true >/dev/null
echo "pod terminado en $((SECONDS - t0)) s (período de gracia: 60 s)"
echo "--- lo que registró al apagarse:"; grep -iE 'stopping|saving|saved|closing' /tmp/survival-apagado.log | sed 's/\x1b\[[0-9;]*m//g' | tail -5
esperar_pod_nuevo survival-0 "$uid" 600 || exit 1
echo "survival listo de nuevo $((SECONDS - t0)) s después de borrarlo"
if rcon survival-0 scoreboard objectives list | grep -q "$marca"; then
  echo "OK: la marca $marca sigue en el mundo"; rcon survival-0 scoreboard objectives remove "$marca" >/dev/null
else
  echo "FALLA: la marca $marca no está"; exit 1
fi
