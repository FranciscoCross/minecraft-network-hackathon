#!/usr/bin/env bash
# Corre las pruebas de resiliencia en orden e informa cuáles pasaron. Uso: ./todas.sh [números...]
# (sin argumentos corre todas; ej.: ./todas.sh 1 2 3)
set -uo pipefail
cd "$(dirname "$0")" || exit 1
pruebas=("$@"); [[ ${#pruebas[@]} -eq 0 ]] && pruebas=(1 2 3 4 5 6 7 8)
declare -A res
for n in "${pruebas[@]}"; do
  f=$(ls 0"$n"-*.sh); echo "=================== $f"
  if ./"$f"; then res[$f]=OK; else res[$f]=FALLA; fi
done
echo "=================== resumen"
for f in "${!res[@]}"; do echo "${res[$f]}  $f"; done | sort -k2
