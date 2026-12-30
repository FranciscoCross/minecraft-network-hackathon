#!/usr/bin/env bash
# Prueba 2: matar una réplica del lobby mientras se pinguea el Service "lobby" cada 0,5 s.
# Esperado: casi sin fallas (el Service deja de mandar a la réplica que se va) y la réplica vuelve.
set -uo pipefail
source "$(dirname "$0")/comun.sh"

mcping_interno lobby:25565 --cada 0.5 --durante 90 > /tmp/mcping-lobby.log 2>&1 &
ping_pid=$!
sleep 15
echo "$(date +%H:%M:%S) borro pod/lobby-1"
t0=$SECONDS
k delete pod lobby-1 --wait=false
wait $ping_pid; r=$?
cat /tmp/mcping-lobby.log
esperar_listos 600 >/dev/null && echo "lobby-1 volvió a estar listo $((SECONDS - t0)) s después de borrarlo"
exit $r
