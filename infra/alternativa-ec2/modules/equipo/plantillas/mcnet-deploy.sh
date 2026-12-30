#!/usr/bin/env bash
# Baja el stack y su entorno, genera la configuración y levanta los contenedores.
# Correrlo de nuevo vuelve la instancia al estado definido en S3 (los mundos se conservan).
set -euo pipefail

# shellcheck source=/dev/null
source /etc/mcnet/origen.env
export AWS_DEFAULT_REGION
PATH="$PATH:/snap/bin"

dir=/opt/mcnet
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
umask 077

aws s3 cp --only-show-errors "s3://$MCNET_BUCKET/$MCNET_PAQUETE" "$tmp/stack.tar.gz"
aws s3 cp --only-show-errors "s3://$MCNET_BUCKET/$MCNET_ENTORNO" "$tmp/entorno.env"
aws secretsmanager get-secret-value --secret-id "$MCNET_SECRETO" \
  --query SecretString --output text \
  | jq -r 'to_entries[] | "\(.key)=\(.value)"' > "$tmp/secretos.env"

mkdir -p "$dir"
rm -rf "$dir/plantillas"
tar -xzf "$tmp/stack.tar.gz" -C "$dir"
cat "$tmp/entorno.env" <(echo) "$tmp/secretos.env" > "$dir/.env"

cd "$dir"
./render.sh
# Recrear: las imágenes copian la configuración al arrancar.
docker compose up -d --force-recreate --remove-orphans
