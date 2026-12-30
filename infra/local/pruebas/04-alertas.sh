#!/usr/bin/env bash
# Prueba 4: apagar el minijuego 3 minutos y ver que Prometheus dispare ServidorNoResponde.
# Esperado: la alerta pasa a "firing" a los ~2 min y se apaga cuando el minijuego vuelve.
set -uo pipefail
source "$(dirname "$0")/comun.sh"

echo "$(date +%H:%M:%S) bajo el minijuego a 0 réplicas"
k scale statefulset minijuego --replicas=0 >/dev/null
for t in 60 120 150 180; do
  sleep $(( t - ${prev:-0} )); prev=$t
  echo "--- +$t s"; alertas | grep -E 'ServidorNoResponde|minijuego' || echo "(sin alertas del minijuego)"
done
echo "$(date +%H:%M:%S) vuelvo a 1 réplica"
k scale statefulset minijuego --replicas=1 >/dev/null
uid=none; esperar_pod_nuevo minijuego-0 "$uid" 600 && echo "minijuego listo"
sleep 60; echo "--- 1 min después de volver"; alertas | grep -E 'ServidorNoResponde' || echo "OK: ya no hay alerta del minijuego"
