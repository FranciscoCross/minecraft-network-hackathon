#!/usr/bin/env bash
# Prueba 7: volver el survival a un backup.
# Esperado: lo que había al hacer el backup vuelve, lo hecho después desaparece, y el backup no
# contiene los archivos con secretos.
set -uo pipefail
source "$(dirname "$0")/comun.sh"

esperar_listos 600 >/dev/null || exit 1
antes="antes$RANDOM"; despues="despues$RANDOM"
rcon survival-0 scoreboard objectives add "$antes" dummy >/dev/null
rcon survival-0 save-all flush >/dev/null
echo "$(date +%H:%M:%S) marca $antes creada; hago un backup"
k exec survival-0 -c survival-mc-backup -- backup now 2>&1 | grep -aiE 'backup|error' | tail -2
archivo=$(k exec survival-0 -c survival-mc-backup -- ls -t /backups | grep '\.tar\.gz$' | head -1)
echo "backup: $archivo"

secretos=$(k exec survival-0 -c survival-mc-backup -- tar tzf "/backups/$archivo" | grep -E 'rcon-cli|server\.properties|paper-global\.yml' || true)
[[ -z $secretos ]] && echo "OK: el backup no tiene archivos con secretos" || { echo "FALLA: el backup incluye $secretos"; exit 1; }

rcon survival-0 scoreboard objectives add "$despues" dummy >/dev/null
echo "$(date +%H:%M:%S) marca $despues creada después del backup"

"$AQUI/restaurar.sh" survival "$archivo" || exit 1

lista=$(rcon survival-0 scoreboard objectives list)
ok=0
grep -q "$antes" <<<"$lista" && echo "OK: $antes volvió con el backup" || { echo "FALLA: falta $antes"; ok=1; }
grep -q "$despues" <<<"$lista" && { echo "FALLA: $despues no debería estar"; ok=1; } || echo "OK: $despues desapareció"
rcon survival-0 scoreboard objectives remove "$antes" >/dev/null
# El mundo que apartó la restauración es basura de la prueba.
k exec survival-0 -c survival -- sh -c 'for d in /data/world*.antes-*; do [ -d "$d" ] && rm -r "$d"; done; true'
exit $ok
