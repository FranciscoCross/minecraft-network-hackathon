#!/usr/bin/env bash
# Pruebas sin AWS: plan de bootstrap, compartido, equipo, el módulo juego y el panel con proveedores simulados, la API
# del panel y el cliente simulado
# (terraform test y mock_provider). Encuentran errores que validate no ve (valores nulos, count/for_each,
# argumentos que faltan) sin credenciales. No prueban permisos ni cuotas reales: eso lo hace make verificar.
# Corre sobre una copia temporal para no tocar el .terraform de cada carpeta.
set -euo pipefail
infra=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/infra"
cp -r "$infra/../stack" "$tmp/"
# panel: también publica el panel de costo de tools/, la mascota de assets/ y el diagrama de arquitectura de
# presentacion/ (sitio.tf).
mkdir -p "$tmp/tools/panel" "$tmp/assets/logo" "$tmp/presentacion/img"
cp "$infra/../tools/panel/index.html" "$tmp/tools/panel/"
cp "$infra/../assets/logo/mascota-sticker.png" "$tmp/assets/logo/"
cp "$infra/../presentacion/img/arquitectura-servicio.svg" "$tmp/presentacion/img/"
(cd "$infra" && tar --exclude='.terraform' --exclude='terraform.tfstate*' --exclude='.helm' --exclude='.kube' \
  --exclude='planes' --exclude='registros' -cf - .) | tar -xf - -C "$tmp/infra"

# panel: lo que arma construir.sh (fuente, catálogo y kubectl), vacío; las Lambdas se reemplazan en la prueba.
mkdir -p "$tmp/infra/panel/build/api" "$tmp/infra/panel/build/validador/bin"
: >"$tmp/infra/panel/build/fuente.zip"; echo '[]' >"$tmp/infra/panel/build/api/catalogo.json"

falla=0
for d in bootstrap compartido equipo modules/juego panel; do
  echo "== $d"
  terraform -chdir="$tmp/infra/$d" init -backend=false -input=false >/dev/null
  # equipo usa el workspace como nombre del equipo
  if TF_WORKSPACE=prueba terraform -chdir="$tmp/infra/$d" test -no-color; then :; else falla=1; fi
done
echo "== panel (API, boto3 simulado; catálogo de fallas contra docs/03) y cliente simulado (DNS y proxy falsos)"
python3 -I "$tmp/infra/panel/tests/test_api.py" || falla=1
python3 -I "$infra/panel/tests/test_catalogo.py" || falla=1
python3 -I "$infra/validador/tests/test_cliente.py" || falla=1
python3 -I "$infra/validador/tests/test_validador.py" || falla=1
exit $falla
