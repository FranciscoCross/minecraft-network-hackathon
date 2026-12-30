#!/usr/bin/env bash
# Prueba 8: los servicios de la red además del juego Java.
# Esperado: Bedrock responde por UDP desde afuera, el mapa web responde por HTTP, LuckPerms usa la
# base compartida y sincroniza entre servidores, el proxy usa Redis y los logs llegan a Loki.
set -uo pipefail
source "$(dirname "$0")/comun.sh"

falla=0
ok() { echo "OK: $*"; }
mal() { echo "FALLA: $*"; falla=1; }

esperar_listos 600 >/dev/null || exit 1

# 1. Bedrock (Geyser en el proxy) por UDP 19132, como un cliente de celular o consola.
if r=$(python3 -I "$AQUI/bedrockping.py" 127.0.0.1:19132 --intentos 3 2>/dev/null); then ok "Bedrock por UDP: $r"; else mal "Bedrock no responde en UDP 19132"; fi

# 2. Mapa web (BlueMap en el survival).
# BlueMap abre su servidor web unos segundos después de que Paper está listo: hasta 60 s.
for _ in $(seq 1 30); do
  codigo=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8100/)
  [[ $codigo == 200 ]] && break
  sleep 2
done
mapas=$(curl -s http://127.0.0.1:8100/settings.json | jq -r '.maps | join(",")' 2>/dev/null)
[[ $codigo == 200 && -n $mapas ]] && ok "mapa web: HTTP $codigo, mapas $mapas" || mal "mapa web: HTTP $codigo"

# 3. LuckPerms: todos con la base compartida, y un cambio en un servidor llega a los demás.
# Quién está conectado a la base: IPs de origen de las conexiones del usuario de LuckPerms.
ips_db=$(k exec mariadb-0 -c mariadb -- sh -c 'mariadb -N -u"$MARIADB_USER" -p"$MARIADB_PASSWORD" -e "select distinct substring_index(host, \":\", 1) from information_schema.processlist where user = \"$MARIADB_USER\""' 2>/dev/null)
sin_db=""
for pod in lobby-0 lobby-1 survival-0 skyblock-0 minijuego-0 pvp-0 $(k get pods -l app=proxy-minecraft-proxy -o name | sed 's#pod/##'); do
  ip=$(k get pod "$pod" -o jsonpath='{.status.podIP}')
  grep -qx "$ip" <<<"$ips_db" || sin_db+=" $pod"
done
[[ -z $sin_db ]] && ok "LuckPerms conectado a MariaDB desde los 6 servidores y las réplicas del proxy" || mal "sin conexión a MariaDB:$sin_db"
grupos=$(k exec mariadb-0 -c mariadb -- sh -c 'mariadb -N -u"$MARIADB_USER" -p"$MARIADB_PASSWORD" "$MARIADB_DATABASE" -e "select name from luckperms_groups"' 2>/dev/null | tr '\n' ' ')
[[ $grupos == *admin* && $grupos == *moderador* ]] && ok "grupos en la base: $grupos" || mal "faltan grupos en la base ($grupos)"
desde=$(date -u +%Y-%m-%dT%H:%M:%SZ)
g="prueba$RANDOM"
k exec survival-0 -c survival -- rcon-cli lp creategroup "$g" >/dev/null 2>&1
sleep 10
recibido=$(k logs skyblock-0 -c skyblock --since-time="$desde" | grep -ac 'Messaging.*Received')
[[ $recibido -gt 0 ]] && ok "un cambio en survival llegó a skyblock por la base ($recibido mensajes)" || mal "skyblock no recibió el cambio"
k exec survival-0 -c survival -- rcon-cli lp deletegroup "$g" >/dev/null 2>&1

# 4. Redis: cada réplica del proxy conectada (TAB comparte por ahí la lista de jugadores de toda la red).
ips_redis=$(k exec deploy/redis -c redis-server -- redis-cli client list 2>/dev/null | grep -o 'addr=[0-9.]*' | cut -d= -f2 | sort -u)
sin_redis=""
for pod in $(k get pods -l app=proxy-minecraft-proxy -o name | sed 's#pod/##'); do
  ip=$(k get pod "$pod" -o jsonpath='{.status.podIP}')
  grep -qx "$ip" <<<"$ips_redis" || sin_redis+=" $pod"
done
[[ -z $sin_redis ]] && ok "TAB: las réplicas del proxy están conectadas a Redis" || mal "sin conexión a Redis:$sin_redis"
sin_auth=$(k exec deploy/redis -c redis-server -- sh -c 'env -u REDISCLI_AUTH redis-cli ping' 2>/dev/null)
[[ $sin_auth == *NOAUTH* ]] && ok "Redis pide contraseña" || mal "Redis responde sin contraseña ($sin_auth)"

# 5. Logs en Loki (Alloy los toma de la API de Kubernetes).
command kubectl --context "$CTX" -n monitoreo port-forward svc/loki 13100:3100 >/dev/null 2>&1 &
pf=$!
until curl -s http://127.0.0.1:13100/ready 2>/dev/null | grep -q ready; do sleep 1; done
lineas=$(curl -s --get http://127.0.0.1:13100/loki/api/v1/query --data-urlencode 'query=sum(count_over_time({namespace="juego",servidor="survival"}[10m]))' | jq -r '.data.result[0].value[1] // 0')
kill $pf
[[ $lineas -gt 0 ]] && ok "Loki tiene $lineas líneas del survival en los últimos 10 min" || mal "Loki no tiene logs del survival"

exit $falla
