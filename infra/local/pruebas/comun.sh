# shellcheck shell=bash
# Funciones comunes de las pruebas de resiliencia (source desde cada prueba).
CTX=${CTX:-k3d-mcnet}  # para EKS: CTX=<contexto del equipo>
NS=juego
AQUI=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

k() { command kubectl --context "$CTX" -n "$NS" "$@"; }

# Espera a que cada StatefulSet y Deployment del namespace tenga todas sus réplicas listas y
# actualizadas (máximo $1 segundos, 900 por defecto). Mirar solo los pods existentes da falsos
# positivos mientras un pod borrado todavía no fue recreado.
esperar_listos() {
  local limite=${1:-900} t0=$SECONDS
  sleep 2
  until k get statefulsets,deployments -o json | jq -e '[.items[] | (.spec.replicas // 1) as $r |
        select((.status.readyReplicas // 0) < $r or (.status.updatedReplicas // 0) < $r
               or ((.status.currentRevision // "") != (.status.updateRevision // "")))] | length == 0' >/dev/null; do
    (( SECONDS - t0 > limite )) && { echo "No quedaron listos en $limite s"; k get pods; return 1; }
    sleep 3
  done
  echo "Todo listo en $((SECONDS - t0)) s"
}

rcon() { # pod comando...
  local pod=$1; shift
  k exec "$pod" -c "${pod%-*}" -- rcon-cli "$@" 2>&1 | sed 's/\x1b\[[0-9;]*m//g; s/§.//g' | grep -v '^$'
}

# Alertas que están disparando ahora en Prometheus.
alertas() {
  command kubectl --context "$CTX" -n monitoreo port-forward svc/kube-prometheus-stack-prometheus 19090:9090 >/dev/null 2>&1 &
  local pf=$!
  until curl -s http://127.0.0.1:19090/-/ready | grep -q Ready; do sleep 1; done
  curl -s http://127.0.0.1:19090/api/v1/alerts | jq -r '.data.alerts[] | select(.labels.alertname != "Watchdog") | "\(.state)\t\(.labels.alertname)\t\(.annotations.summary // "")"'
  kill $pf
}

# Corre mcping.py dentro del clúster (para pinguear Services internos). Argumentos: los de mcping.py.
mcping_interno() {
  k run "pinger-$RANDOM" -i --rm --quiet --restart=Never --image python:3.13.15-alpine --labels mcnet/prueba=pinger \
    --overrides='{"spec":{"nodeSelector":{"mcnet/pool":"sistema"}}}' \
    -- python - "$@" < "$AQUI/mcping.py"
}

# Espera a que el pod $1 sea uno nuevo (UID distinto de $2) y esté listo. Máximo $3 segundos.
esperar_pod_nuevo() {
  local pod=$1 uid_viejo=$2 limite=${3:-900} t0=$SECONDS
  until [[ $(k get pod "$pod" -o json 2>/dev/null | jq -r --arg u "$uid_viejo" 'select(.metadata.uid != $u and .metadata.deletionTimestamp == null) | all(.status.containerStatuses[]?; .ready) and (.status.containerStatuses | length > 0)') == "true" ]]; do
    (( SECONDS - t0 > limite )) && { echo "$pod no volvió en $limite s"; return 1; }
    sleep 2
  done
}

# Muestra de cada servidor: nodo, perfil, límite de memoria y heap máximo de la JVM (por métricas).
tamanos() {
  k get pods -l mcnet/rol=servidor -o json | jq -r '.items[] | "\(.metadata.name)\t\(.spec.nodeName)\t\(.metadata.labels["mcnet/perfil"])\t\(.spec.containers[0].resources.limits.memory)\t\(.spec.containers[0].resources.limits.cpu)"' |
    while IFS=$'\t' read -r pod nodo perfil mem cpu; do
      heap=$(k exec "$pod" -c "${pod%-*}" -- curl -s localhost:9940/metrics 2>/dev/null | awk '/^mc_jvm_memory\{type="max"/ {printf "%.0f MiB", $2/1048576}')
      printf '%-12s %-20s %-8s mem=%-7s cpu=%-3s heap_max=%s\n' "$pod" "$nodo" "$perfil" "$mem" "$cpu" "${heap:-?}"
    done
}

# Consultas a Prometheus con un solo port-forward. Uso: con_prom; prom 'consulta'; ...; sin_prom
con_prom() {
  command kubectl --context "$CTX" -n monitoreo port-forward svc/kube-prometheus-stack-prometheus 19090:9090 >/dev/null 2>&1 &
  PF_PROM=$!
  until curl -s http://127.0.0.1:19090/-/ready 2>/dev/null | grep -q Ready; do sleep 1; done
}
sin_prom() { kill "$PF_PROM" 2>/dev/null; wait "$PF_PROM" 2>/dev/null || true; }
prom() {
  curl -s --get http://127.0.0.1:19090/api/v1/query --data-urlencode "query=$1" | jq -r '.data.result[] | "\(.metric.servidor // .metric.container // .metric.pod // "") \(.value[1] | tonumber | . * 10 | round / 10)"'
}

# Foto de un servidor: tick usado, heap usado, CPU sobre el límite, chunks y entidades.
foto() {
  local s=$1
  con_prom
  printf '%s tick=%s%% heap=%s%% mem_cont=%s%% cpu_limite=%s%% frenado=%s%% chunks=%s entidades=%s\n' "$(date +%H:%M:%S)" \
    "$(prom "100 * mc_tick_duration_average{servidor=\"$s\"} / 5e7" | awk '{print $NF}')" \
    "$(prom "100 * (sum(mc_jvm_memory{servidor=\"$s\",type=\"allocated\"}) - sum(mc_jvm_memory{servidor=\"$s\",type=\"free\"})) / sum(mc_jvm_memory{servidor=\"$s\",type=\"max\"})" | awk '{print $NF}')" \
    "$(prom "100 * sum(container_memory_working_set_bytes{namespace=\"juego\",container=\"$s\"}) / sum(kube_pod_container_resource_limits{namespace=\"juego\",container=\"$s\",resource=\"memory\"})" | awk '{print $NF}')" \
    "$(prom "100 * sum(rate(container_cpu_usage_seconds_total{namespace=\"juego\",container=\"$s\"}[1m])) / sum(kube_pod_container_resource_limits{namespace=\"juego\",container=\"$s\",resource=\"cpu\"})" | awk '{print $NF}')" \
    "$(prom "100 * sum(rate(container_cpu_cfs_throttled_periods_total{namespace=\"juego\",container=\"$s\"}[1m])) / sum(rate(container_cpu_cfs_periods_total{namespace=\"juego\",container=\"$s\"}[1m]))" | awk '{print $NF}')" \
    "$(prom "sum(mc_loaded_chunks_total{servidor=\"$s\"})" | awk '{print $NF}')" \
    "$(prom "sum(mc_entities_total{servidor=\"$s\"})" | awk '{print $NF}')"
  sin_prom
}

# Borra los pods de ping que quedaron si se cortó una prueba a la mitad.
limpiar_pingers() { k delete pod -l mcnet/prueba=pinger --wait=false >/dev/null 2>&1 || true; }
