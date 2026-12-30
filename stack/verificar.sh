#!/usr/bin/env bash
# Ping de protocolo Minecraft (server list ping) contra una dirección, como lo haría un cliente.
# Uso: verificar.sh host:puerto | dominio (resuelve el SRV _minecraft._tcp)
set -euo pipefail
destino=${1:?Uso: verificar.sh host:puerto | dominio}

if [[ "$destino" == *:* ]]; then
  host=${destino%:*}; puerto=${destino##*:}
else
  srv=$(dig +short SRV "_minecraft._tcp.$destino" | head -1)
  [[ -n "$srv" ]] || { echo "Sin registro SRV para _minecraft._tcp.$destino" >&2; exit 1; }
  read -r _ _ puerto host <<<"$srv"
  host=${host%.}
  echo "SRV: $host puerto $puerto"
fi

docker run --rm --network host itzg/mc-monitor:0.18.1 status --host "$host" --port "$puerto" --timeout 10s
