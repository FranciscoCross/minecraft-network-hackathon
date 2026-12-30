#!/usr/bin/env bash
# Simula carga de muchos jugadores en un servidor, por RCON (sin clientes):
#   carga.sh <servidor> chunks <radio> [pausa]
#                                          carga a la fuerza (2*radio)^2 chunks alrededor del spawn, de a
#                                          16 con [pausa] s entre bloques, como jugadores explorando:
#                                          sube memoria y CPU (generarlos)
#   carga.sh <servidor> animales <n>       genera n vacas en el spawn: sube el tiempo del tick
#   carga.sh <servidor> limpiar            quita los chunks forzados y las vacas generadas
# Los chunks forzados se guardan en el mundo: la carga sigue después de un reinicio o un escalado.
set -euo pipefail
source "$(dirname "$0")/comun.sh"
srv=${1:?servidor}; accion=${2:?chunks|animales|limpiar}; pod="$srv-0"

case $accion in
  chunks)
    r=${3:-12}; pausa=${4:-2}
    # De a 4x4 chunks con una pausa entre bloques, como jugadores explorando: generar cientos de chunks
    # de una vez bloquea el tick más de 60 s y el watchdog de Paper apaga el servidor (código 70).
    # El comando va entre comillas: rcon-cli toma las coordenadas negativas como opciones.
    n=0
    for cx in $(seq $(( -r )) 4 $(( r - 1 ))); do
      for cz in $(seq $(( -r )) 4 $(( r - 1 ))); do
        rcon "$pod" "forceload add $(( cx * 16 )) $(( cz * 16 )) $(( (cx + 3) * 16 )) $(( (cz + 3) * 16 ))" >/dev/null
        n=$(( n + 16 )); sleep "$pausa"
      done
      echo "$(date +%H:%M:%S) $n chunks forzados"
    done ;;
  animales)
    n=${3:-300}
    for _ in $(seq 1 "$n"); do echo "summon cow ~ ~ ~ {Tags:[\"carga\"]}"; done |
      k exec -i "$pod" -c "$srv" -- rcon-cli >/dev/null
    echo "$n vacas generadas" ;;
  limpiar)
    rcon "$pod" forceload remove all
    rcon "$pod" kill @e[type=cow,tag=carga] ;;
esac
