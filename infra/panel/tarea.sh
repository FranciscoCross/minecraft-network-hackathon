#!/usr/bin/env bash
# Un trabajo del panel en CodeBuild (lo llama buildspec.yml): ACCION, EQUIPO, FALLA y VALOR vienen del pedido.
#   romper | reparar   fallas.sh, como en la terminal
#   desplegar          cuotas para un equipo más (si no está desplegado), plan y apply completos, contraseña de
#                      consola si no tiene
#   verificar          make verificar
#   credenciales       contraseña de consola nueva (Secrets Manager; el panel la muestra a organizadores)
#   destruir           make destruir (vaciar, destroy y restos), registro de fallas vacío y baja en la lista
# Corre con el rol del panel (SIN_PERFIL=1) y sin confirmaciones (SI=1).
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=../comun.sh
source ./comun.sh
: "${ACCION:?}" "${EQUIPO:?}"
echo "== $ACCION en $EQUIPO, pedido por ${SOLICITANTE:-?}"
equipos | grep -qx "$EQUIPO" || { echo "FALLA: $EQUIPO no está activo en la lista de equipos" >&2; exit 1; }

case $ACCION in
  romper | reparar)
    if [[ -n ${VALOR:-} ]]; then ./fallas.sh "$ACCION" "$EQUIPO" "${FALLA:?}" "$VALOR"; else ./fallas.sh "$ACCION" "$EQUIPO" "${FALLA:?}"; fi ;;
  desplegar)
    # Un equipo nuevo tiene que entrar en las cuotas (VPC, IP elásticas, balanceadores, vCPU); uno ya desplegado
    # no pide nada más. Volver a desplegar es un apply completo: deshace fallas y arreglos (el panel lo advierte).
    EQUIPOS=$EQUIPO ./cuotas.sh
    make plan EQUIPO="$EQUIPO"
    make apply EQUIPO="$EQUIPO"
    # Contraseña de consola solo si no tiene: al volver a desplegar, la que ya se repartió sigue valiendo.
    aws_ iam get-login-profile --user-name "mc-$EQUIPO-equipo" >/dev/null 2>&1 || equipo/credenciales.sh "$EQUIPO"
    echo "OK: $EQUIPO desplegado. Verificarlo desde el panel (unos minutos después: los servidores tardan en arrancar)." ;;
  verificar)
    make equipo-init EQUIPO="$EQUIPO" >/dev/null
    iniciar compartido compartido/terraform.tfstate >/dev/null # verificar lee el dominio de compartido
    make verificar EQUIPO="$EQUIPO" ;;
  credenciales)
    equipo/credenciales.sh "$EQUIPO" ;;
  destruir)
    TF_CLI_ARGS_destroy=-auto-approve make destruir EQUIPO="$EQUIPO"
    rm -f "$(archivo_fallas "$EQUIPO")" && subir_fallas "$EQUIPO"
    cambiar_equipo baja "$EQUIPO"
    echo "OK: $EQUIPO destruido y dado de baja (conserva su lugar en la lista)" ;;
  *)
    echo "FALLA: acción desconocida $ACCION" >&2; exit 1 ;;
esac
