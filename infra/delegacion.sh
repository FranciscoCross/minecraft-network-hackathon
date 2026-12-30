#!/usr/bin/env bash
# ¿El subdominio de la hackatón ya delega en su zona de Route 53 (la crea bootstrap; compartido la publica en sus
# salidas)? Muestra los NS que hay que cargar en el DNS del dominio padre (example.com está en Cloudflare) y los
# compara con lo que responde internet. Sin la delegación, el certificado del mapa no se valida y el apply de los
# equipos queda esperando: plan y todos lo comprueban antes. Sale con 1 si falta.
# https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/CreatingNewSubdomain.html
set -uo pipefail
# shellcheck source=comun.sh
source "$(dirname "$0")/comun.sh"
tfc() { terraform -chdir="$infra/compartido" "$@"; }

iniciar compartido compartido/terraform.tfstate >/dev/null || exit 1
# Todas las salidas: una salida null (sin dominio) no queda en el estado y "output dominio" fallaría.
salidas=$(tfc output -json 2>/dev/null) && [[ $(jq length <<<"$salidas") -gt 0 ]] \
  || { echo "No se pudo leer el estado de compartido: correr make compartido" >&2; exit 1; }
dominio=$(jq -r '.dominio.value // empty' <<<"$salidas")
[[ -n $dominio ]] || { echo "compartido no tiene dominio: sin DNS, se entra por el nombre del NLB"; exit 0; }

esperados=$(tfc output -json zona_ns | jq -r '.[]' | sed 's/\.$//' | sort)
echo "En el DNS de ${dominio#*.} (Cloudflare): un registro NS por línea, nombre ${dominio%%.*}, solo DNS:"
sed 's/^/  /' <<<"$esperados"
publicos=$(dig +short NS "$dominio" @1.1.1.1 | sed 's/\.$//' | sort)
if [[ $publicos == "$esperados" ]]; then
  echo "OK: $dominio delega en Route 53"
else
  echo "FALTA: $dominio no delega todavía en esa zona (internet responde: ${publicos:-nada})."
  echo "Cargar los NS de arriba; suele verse en unos minutos. Si la zona se recreó (bootstrap), los NS cambiaron: actualizarlos."
  exit 1
fi
