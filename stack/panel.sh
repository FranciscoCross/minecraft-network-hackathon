#!/usr/bin/env bash
# Panel en vivo del stack local: estado de cada servidor según Prometheus y uso de los contenedores.
# Uso: ./panel.sh [segundos]   (Ctrl+C para salir)
set -uo pipefail
export LC_NUMERIC=C
cd "$(dirname "$0")" || exit
intervalo=${1:-2}
prom=http://127.0.0.1:9090/api/v1/query

q() { curl -s --get "$prom" --data-urlencode "query=$1" | jq -r '.data.result[] | "\(.metric.server_host // .metric.servidor // .metric.instance)\t\(.value[1])"' 2>/dev/null; }
fila() { printf '%-11s' "$1"; }

while true; do
  salida=$(
    printf '\033[1mRed Minecraft · %s\033[0m\n\n' "$(date +%H:%M:%S)"
    printf '\033[1m%-11s %-9s %-10s %-9s %-6s %-10s %-14s %-7s %-8s\033[0m\n' SERVIDOR RESPONDE RESP_MS JUGADORES TPS ENTIDADES HEAP_USADO_MB CHUNKS METRICAS
    declare -A ok rt jug tps ent heap up chk
    while IFS=$'\t' read -r k v; do ok[$k]=$v; done < <(q 'minecraft_status_healthy')
    while IFS=$'\t' read -r k v; do rt[$k]=$v; done < <(q 'minecraft_status_response_time_seconds * 1000')
    while IFS=$'\t' read -r k v; do jug[$k]=$v; done < <(q 'minecraft_status_players_online_count')
    while IFS=$'\t' read -r k v; do tps[$k]=$v; done < <(q 'mc_tps')
    while IFS=$'\t' read -r k v; do ent[$k]=$v; done < <(q 'sum by (servidor) (mc_entities_total)')
    while IFS=$'\t' read -r k v; do heap[$k]=$v; done < <(q '(sum by (servidor) (mc_jvm_memory{type="allocated"}) - sum by (servidor) (mc_jvm_memory{type="free"})) / 1048576')
    while IFS=$'\t' read -r k v; do up[$k]=$v; done < <(q 'up{job="paper"}')
    while IFS=$'\t' read -r k v; do chk[$k]=$v; done < <(q 'sum by (servidor) (mc_loaded_chunks_total)')
    for s in proxy lobby minijuego survival skyblock; do
      t=${tps[$s]:-}; [[ -n "$t" ]] && t=$(printf '%.1f' "$t") || t=-
      h=${heap[$s]:-}; [[ -n "$h" ]] && h=$(printf '%.0f' "$h") || h=-
      r=${ok[$s]:-}; [[ "$r" == 1 ]] && r=$'\033[32msí\033[0m      ' || r=$'\033[31mNO\033[0m      '
      m=${up[$s]:--}; [[ "$m" == 1 ]] && m=$'\033[32mup\033[0m' || { [[ "$m" == 0 ]] && m=$'\033[31mdown\033[0m'; }
      printf '%-11s %s %-10.0f %-9s %-6s %-10s %-14s %-7s %s\n' "$s" "$r" "${rt[$s]:-0}" "${jug[$s]:--}" "$t" "${ent[$s]:--}" "$h" "${chk[$s]:--}" "$m"
    done
    printf '\n\033[1mContenedores\033[0m\n'
    docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}' 2>/dev/null | sed 's/^mcnet-//'
    printf '\n\033[1mReinicios\033[0m  '
    for c in $(docker compose ps -q 2>/dev/null); do
      docker inspect -f '{{.Name}}={{.RestartCount}}' "$c"
    done | sed 's|^/mcnet-||; s|-1=|=|' | tr '\n' ' '
    printf '\n'
  )
  clear
  printf '%s\n' "$salida"
  sleep "$intervalo"
done
