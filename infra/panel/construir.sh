#!/usr/bin/env bash
# Arma en panel/build/ lo que el panel sube con Terraform (make panel lo corre antes del apply):
#   fuente.zip           infra/ y stack/plantillas como están (también lo nuevo sin commit; sin lo ignorado): lo que corre
#                        CodeBuild (panel/tarea.sh). Sin las imágenes (las construye make imagen), la
#                        alternativa EC2 ni el sitio del panel.
#   api/catalogo.json    catálogo de fallas.sh (fallas, valores por defecto y variantes) con el síntoma, la solución y
#                        el chequeo de cada una de docs/03-fallas-hackaton.md (catalogo.py), para el panel.
#   validador/bin/kubectl  kubectl para la Lambda del validador (arm64), con su sha256 verificado.
set -euo pipefail
aqui=$(cd "$(dirname "$0")" && pwd)
infra=$(cd "$aqui/.." && pwd)
raiz=$(git -C "$infra" rev-parse --show-toplevel)
build="$aqui/build"
kubectl_version=1.36.4
kubectl_sha256=0ecf44450ee6063bf19dd166a103ee6df4a9034455c2abce626e6eea657d73fb # linux/arm64, dl.k8s.io

mkdir -p "$build/api" "$build/validador/bin"

# Foto del árbol de trabajo con un índice temporal: los archivos de git y los nuevos, sin lo ignorado (estados,
# tfvars, kubeconfigs) y sin tocar el índice real.
indice=$(mktemp); trap 'rm -f "$indice"' EXIT
cp "$raiz/$(git -C "$raiz" rev-parse --git-path index)" "$indice"
GIT_INDEX_FILE=$indice git -C "$raiz" add -A -- infra stack/plantillas
ref=$(GIT_INDEX_FILE=$indice git -C "$raiz" write-tree)
git -C "$raiz" archive --format=zip -o "$build/fuente.zip" "$ref" -- infra stack/plantillas \
  ':(exclude,glob)infra/imagenes/*/archivos/**' ':(exclude,glob)infra/alternativa-ec2/**' \
  ':(exclude,glob)infra/panel/sitio/**' ':(exclude,glob)infra/panel/tests/**'
echo "OK: fuente.zip ($(du -h "$build/fuente.zip" | cut -f1)), árbol $ref"

# Con el síntoma, la solución y el chequeo de cada falla, de la guía de organizadores (catalogo.py).
"$infra/fallas.sh" catalogo | python3 -I "$aqui/catalogo.py" "$raiz/docs/03-fallas-hackaton.md" >"$build/api/catalogo.json"
echo "OK: catálogo de $(jq length "$build/api/catalogo.json") fallas"

k="$build/validador/bin/kubectl"
if ! echo "$kubectl_sha256  $k" | sha256sum -c --status - 2>/dev/null; then
  curl -fsSLo "$k.tmp" "https://dl.k8s.io/release/v$kubectl_version/bin/linux/arm64/kubectl"
  echo "$kubectl_sha256  $k.tmp" | sha256sum -c --status - || { rm -f "$k.tmp"; echo "FALLA: sha256 de kubectl" >&2; exit 1; }
  mv "$k.tmp" "$k"
fi
chmod 755 "$k"
echo "OK: kubectl $kubectl_version (arm64)"
