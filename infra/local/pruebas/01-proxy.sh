#!/usr/bin/env bash
# Prueba 1: matar una réplica del proxy mientras se pinguea la entrada cada 0,5 s.
# Esperado: ningún ping falla (la otra réplica atiende) y Kubernetes repone la réplica.
set -uo pipefail
source "$(dirname "$0")/comun.sh"

"$AQUI/mcping.py" 127.0.0.1:25565 --cada 0.5 --durante 60 > /tmp/mcping-proxy.log 2>&1 &
ping_pid=$!
sleep 10
victima=$(k get pods -l app=proxy-minecraft-proxy -o name | head -1)
echo "$(date +%H:%M:%S) borro $victima"
k delete "$victima" --wait=false
wait $ping_pid; r=$?
cat /tmp/mcping-proxy.log
esperar_listos 300 >/dev/null && echo "réplicas del proxy listas: $(k get deploy proxy-minecraft-proxy -o jsonpath='{.status.readyReplicas}')/2"
exit $r
