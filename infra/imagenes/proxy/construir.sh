#!/usr/bin/env bash
# Construye la imagen del proxy (Velocity) precargada.
#   construir.sh                 solo construir
#   construir.sh --k3d           y cargarla en el clúster local
#   construir.sh --ecr <url>     y subirla al repositorio de ECR (make -C infra imagen lo hace con el de compartido)
# La etiqueta está en el archivo "etiqueta": la lee también infra/equipo (en local, el proxy usa la imagen de itzg).
set -euo pipefail
cd "$(dirname "$0")"

etiqueta=$(<etiqueta)
imagen=mcnet/proxy:$etiqueta

# Velocity, plugins y librerías de LuckPerms: se bajan con su sha256. Solo baja lo que falte (archivos/fuentes.txt).
archivos/descargar.sh

DOCKER_BUILDKIT=1 docker build --platform linux/amd64 -t "$imagen" .
case ${1:-} in
  --k3d)
    k3d image import "$imagen" --cluster mcnet
    ;;
  --ecr)
    repo=${2:?Falta la URL del repositorio de ECR}
    registro=${repo%%/*}
    # Credenciales del perfil de AWS (las mismas que usa Terraform): el token de docker dura 12 h.
    aws --profile "${PERFIL:-${AWS_PROFILE:-default}}" --region "${REGION:-sa-east-1}" ecr get-login-password |
      docker login --username AWS --password-stdin "$registro"
    docker tag "$imagen" "$repo:$etiqueta"
    docker push "$repo:$etiqueta"
    imagen=$repo:$etiqueta
    ;;
esac
echo "$imagen"
