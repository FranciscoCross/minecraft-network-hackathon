#!/usr/bin/env bash
# Genera run/ a partir de plantillas/ y .env. Lo usan igual el entorno local y la instancia.
# En local, si faltan secretos en .env, los genera y los guarda ahí.
set -euo pipefail
cd "$(dirname "$0")"

[[ -f .env ]] || { echo "Falta .env: copiar .env.example a .env" >&2; exit 1; }

for s in FORWARDING_SECRET RCON_PASSWORD GRAFANA_ADMIN_PASSWORD; do
  if ! grep -qE "^$s=.+" .env; then
    v=$(openssl rand -hex 16)
    if grep -qE "^$s=" .env; then
      sed -i "s|^$s=.*|$s=$v|" .env
    else
      printf '%s=%s\n' "$s" "$v" >> .env
    fi
  fi
done

set -a
# shellcheck source=/dev/null
source .env
set +a
# Sin valor propio, Paper y mc-backup usan el mismo secreto que Velocity y el survival.
export PAPER_FORWARDING_SECRET="${PAPER_FORWARDING_SECRET:-$FORWARDING_SECRET}"
export BACKUP_RCON_PASSWORD="${BACKUP_RCON_PASSWORD:-$RCON_PASSWORD}"

requeridas=(MC_ONLINE_MODE PROXY_HAPROXY_PROTOCOL PROXY_LOBBY_HOST MINIJUEGO_RED
  SURVIVAL_MEMORIA_LIMITE PROM_MINIJUEGO_PUERTO)
for v in "${requeridas[@]}"; do
  [[ -n "${!v:-}" ]] || { echo "Falta $v en .env" >&2; exit 1; }
done

# Solo se reemplazan estas variables, para no tocar otros "$" de las plantillas.
vars=$(printf '$%s ' "${requeridas[@]}" PAPER_FORWARDING_SECRET)

# Sobrescribir en el lugar: borrar run/ dejaría colgados los archivos montados en contenedores en marcha.
mkdir -p run
while IFS= read -r -d '' f; do
  destino="run/${f#plantillas/}"
  mkdir -p "$(dirname "$destino")"
  envsubst "$vars" < "$f" > "$destino"
done < <(find plantillas -type f -print0)

# Secretos como archivos, sin salto de línea final.
mkdir -p run/secretos
printf '%s' "$FORWARDING_SECRET" > run/velocity/forwarding.secret
printf '%s' "$RCON_PASSWORD" > run/secretos/rcon
printf '%s' "$BACKUP_RCON_PASSWORD" > run/secretos/rcon_backup

# Los contenedores de itzg corren con UID 1000; Prometheus y Grafana solo leen archivos sin secretos.
find run -type d -exec chmod 755 {} +
find run -type f -exec chmod 644 {} +
chmod 600 run/velocity/forwarding.secret run/paper/*.json run/secretos/*
if [[ $(id -u) -eq 0 ]]; then
  chown -R 1000:1000 run
fi

echo "Configuración generada en $(pwd)/run"
