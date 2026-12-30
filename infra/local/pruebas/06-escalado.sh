#!/usr/bin/env bash
# Prueba 6: escalado vertical del survival bajo carga, sin perder el mundo.
#  1. Carga como de muchos jugadores (chunks explorados + entidades) sobre el perfil chico.
#  2. Espera la alerta TickCercaDelLimite y muestra lo que recomienda el VPA.
#  3. Escala a "mediano" (no entra en un nodo chico: se muda al nodo grande con su disco).
#  4. Verifica el mundo y compara la carga antes y después. 5. Vuelve a "chico" y limpia.
set -uo pipefail
source "$(dirname "$0")/comun.sh"

esperar_listos 600 >/dev/null || exit 1
marca="escalado$RANDOM"
rcon survival-0 "scoreboard objectives add $marca dummy" >/dev/null
echo "== 1. carga sobre el perfil chico (marca en el mundo: $marca)"
"$AQUI/carga.sh" survival chunks 20 1 | tail -1
"$AQUI/carga.sh" survival animales 4500
for _ in 1 2 3; do sleep 30; foto survival; done

echo "== 2. alerta de escalado"
t0=$SECONDS
until alertas | grep -q 'firing.*TickCercaDelLimite'; do
  (( SECONDS - t0 > 600 )) && { echo "la alerta no se disparó en 10 min"; break; }
  sleep 30
done
alertas | grep -E 'Tick|Heap|Memoria' || true
echo "VPA recomienda: $(k get vpa survival -o json | jq -r '.status.recommendation.containerRecommendations[] | select(.containerName=="survival") | "cpu=\(.target.cpu) memoria=\(.target.memory)"')"

echo "== 3. escalar a mediano"
"$AQUI/escalar.sh" survival mediano || exit 1

echo "== 4. después de escalar"
if rcon survival-0 "scoreboard objectives list" | grep -q "$marca"; then echo "OK: la marca $marca sigue en el mundo"
else echo "FALLA: falta la marca"; r=1; fi
for _ in 1 2 3 4; do sleep 30; foto survival; done

echo "== 5. volver a chico y limpiar"
"$AQUI/carga.sh" survival limpiar >/dev/null
rcon survival-0 "scoreboard objectives remove $marca" >/dev/null
"$AQUI/escalar.sh" survival chico || exit 1
exit ${r:-0}
