#!/usr/bin/env bash
# Abre en una ventana nueva de Firefox lo que se usa el día del evento: el panel de costo con los puntos (la portada del
# panel, para el proyector), el panel de la organización y la presentación.
#
#   tools/abrir-evento.sh                         con el panel de docs/07-guion-evento.md
#   PANEL=https://panel.<dominio> tools/abrir-evento.sh
set -euo pipefail
raiz=$(cd "$(dirname "$0")/.." && pwd)
panel=${PANEL:-https://panel.minecraft.example.com}
command -v firefox >/dev/null || { echo "Falta firefox" >&2; exit 1; }

# La primera llamada abre la ventana (o arranca Firefox, y entonces queda corriendo: va en segundo plano); las pestañas
# siguientes van a esa ventana, así que se espera a que exista.
nohup firefox --new-window "$panel/" >/dev/null 2>&1 &
for _ in $(seq 1 20); do pgrep -x firefox >/dev/null && break; sleep 0.5; done
sleep 2
firefox --new-tab "$panel/organizacion.html"
firefox --new-tab "file://$raiz/presentacion/index.html"
echo "Abierto: $panel/ (proyector), $panel/organizacion.html y la presentación"
