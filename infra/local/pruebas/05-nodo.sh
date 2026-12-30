#!/usr/bin/env bash
# Prueba 5: apagar el nodo donde corre lobby-1 (como perder una instancia) mientras se pinguea "lobby".
# Mide cuánto tiempo el Service sigue mandando conexiones al pod muerto.
set -uo pipefail
source "$(dirname "$0")/comun.sh"

esperar_listos 600 >/dev/null || exit 1
nodo=$(k get pod lobby-1 -o jsonpath='{.spec.nodeName}')
mcping_interno lobby:25565 --cada 0.5 --durante 150 > /tmp/mcping-nodo.log 2>&1 &
ping_pid=$!
sleep 15
echo "$(date +%H:%M:%S) apago el nodo $nodo"
docker stop "$nodo" >/dev/null
( for _ in $(seq 1 25); do
    echo "  $(date +%H:%M:%S) nodo=$(command kubectl --context "$CTX" get node "$nodo" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}') lobby-1=$(k get pod lobby-1 -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
    sleep 5
  done ) &
wait $ping_pid; r=$?
cat /tmp/mcping-nodo.log
echo "$(date +%H:%M:%S) vuelvo a encender $nodo"
docker start "$nodo" >/dev/null
esperar_listos 600 >/dev/null && echo "todo listo de nuevo"
exit $r
