#!/usr/bin/env bash
# Verifica los archivos de terceros de la imagen (Velocity, plugins y librerías de LuckPerms) contra su sha256
# y baja solo los que falten o no coincidan. No están en el repositorio: la primera vez se bajan todos; después, solo para agregar o actualizar
# uno (editar fuentes.txt). Lo llama construir.sh antes de cada build.
set -euo pipefail
cd "$(dirname "$0")"

falla=0
while read -r sha ruta url; do
  [[ -z ${sha:-} || $sha == \#* ]] && continue
  echo "$sha  $ruta" | sha256sum -c --quiet >/dev/null 2>&1 && continue
  echo "$ruta: falta o no coincide; se baja de $url"
  mkdir -p "$(dirname "$ruta")"
  curl -fsSL -o "$ruta.tmp" "$url"
  if echo "$sha  $ruta.tmp" | sha256sum -c --quiet >/dev/null 2>&1; then mv "$ruta.tmp" "$ruta"
  else echo "$ruta: el hash no coincide; no se usa" >&2; rm -f "$ruta.tmp"; falla=1; fi
done < fuentes.txt

# Todo lo que está en plugins/ y luckperms-libs/ entra en la imagen: nada sin hash ni origen.
for f in velocity-*.jar plugins/* luckperms-libs/*; do
  grep -q "  $f  " fuentes.txt || { echo "$f no está en fuentes.txt" >&2; falla=1; }
done
exit $falla
