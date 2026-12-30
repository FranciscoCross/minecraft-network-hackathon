#!/usr/bin/env bash
# Todos los equipos activos de la lista a la vez (en S3: make equipos; o EQUIPOS="a b").
#
#   todos.sh desplegar   plan de cada equipo en paralelo, resumen, una confirmación, apply en paralelo, verificar
#   todos.sh verificar   equipo/verificar.sh de cada uno
#   todos.sh destruir    vaciar, destroy en paralelo y búsqueda de restos
#
# Cada equipo usa su workspace (TF_WORKSPACE) y su archivo de fallas si existe. SI=1 no pide confirmación.
set -euo pipefail
# shellcheck source=comun.sh
source "$(dirname "$0")/comun.sh"

mapfile -t lista < <(equipos)
[[ ${#lista[@]} -gt 0 ]] || { echo "No hay equipos"; exit 1; }
echo "Equipos: ${lista[*]}"
planes="$infra/equipo/planes"; mkdir -p "$planes"

resumen() { # resumen <equipo> <plan>
  printf '  %-12s %s\n' "$1" "$(tfe "$1" show -json "$2" | jq -r '[.resource_changes[]? | .change.actions | select(. != ["no-op"] and . != ["read"]) | join("/")] | group_by(.) | map("\(length) \(.[0])") | join(", ") | if . == "" then "sin cambios" else . end')"
}

verificar_todos() {
  local fallo=0
  for eq in "${lista[@]}"; do
    echo; echo "######## $eq"
    "$infra/equipo/verificar.sh" "$eq" || fallo=1
  done
  return $fallo
}

case ${1:-} in
  desplegar)
    iniciar equipo terraform.tfstate >/dev/null
    for eq in "${lista[@]}"; do asegurar_workspace "$eq"; done
    echo "== Plan"
    en_paralelo plan bash -c "source '$infra/comun.sh'; bajar_fallas {} && tfe {} plan -input=false -out='$planes/{}.tfplan' \$(args_fallas {})"
    for eq in "${lista[@]}"; do resumen "$eq" "$planes/$eq.tfplan"; done
    for eq in "${lista[@]}"; do
      borra=$(tfe "$eq" show -json "$planes/$eq.tfplan" | jq '[.resource_changes[]? | select(.change.actions | index("delete"))] | length')
      [[ $borra -gt 0 ]] && echo "  AVISO: $eq borra o reemplaza $borra recursos (ver: terraform -chdir=equipo show planes/$eq.tfplan)"
    done
    confirmar "¿Aplicar los ${#lista[@]} planes?" || { echo "Cancelado."; exit 1; }
    echo "== Apply (~20 min)"
    en_paralelo apply bash -c "source '$infra/comun.sh'; tfe {} apply -input=false '$planes/{}.tfplan'"
    echo "== Verificar"
    verificar_todos ;;
  verificar)
    verificar_todos ;;
  destruir)
    confirmar "Se destruyen TODOS estos equipos: ${lista[*]}." || { echo "Cancelado."; exit 1; }
    iniciar equipo terraform.tfstate >/dev/null
    en_paralelo destruir bash -c "source '$infra/comun.sh'; bajar_fallas {} && '$infra/equipo/vaciar.sh' {} && tfe {} destroy -input=false -auto-approve -refresh=false \$(args_fallas {})"
    echo "== Restos"
    fallo=0
    for eq in "${lista[@]}"; do "$infra/equipo/restos.sh" "$eq" || fallo=1; done
    echo "== Residuos del proyecto en la cuenta (etiqueta Proyecto)"
    "$infra/residuos.sh" || fallo=1
    exit $fallo ;;
  *) sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
