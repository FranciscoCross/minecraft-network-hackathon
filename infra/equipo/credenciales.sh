#!/usr/bin/env bash
# Genera (o renueva) la contraseña de consola del usuario de un equipo y la guarda en Secrets Manager.
# No la muestra: queda en el secreto mcnet/<equipo>/consola, que solo leen los organizadores.
# El usuario es compartido por todo el equipo: sin cambio obligatorio al primer ingreso (dejaría afuera al resto).
# Renovarla al terminar el evento, o destruir el equipo, invalida la que se repartió.
# Uso: make credenciales EQUIPO=<nombre>   (o EQUIPO=todos)
set -euo pipefail
# shellcheck source=../comun.sh
source "$(dirname "$0")/../comun.sh"

destino=${1:?Uso: credenciales.sh <equipo|todos>}
if [[ $destino == todos ]]; then mapfile -t lista < <(equipos); else lista=("$destino"); fi
cuenta=$(aws_ sts get-caller-identity --query Account --output text)
umask 077
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

for eq in "${lista[@]}"; do
  usuario="mc-$eq-equipo"
  secreto="mcnet/$eq/consola"
  aws_ iam get-user --user-name "$usuario" >/dev/null 2>&1 || { echo "FALLA: no existe $usuario (¿falta el apply de $eq?)"; continue; }

  # 24 caracteres con mayúsculas, minúsculas, números y símbolos (cumple la política de contraseñas por defecto).
  # Pasa por archivos temporales, nunca por la línea de comandos.
  python3 -I - "$usuario" "$tmp/perfil.json" "$tmp/secreto.json" "https://$cuenta.signin.aws.amazon.com/console" <<'EOF'
import json, secrets, string, sys
usuario, perfil, secreto, consola = sys.argv[1:]
clases = [string.ascii_uppercase, string.ascii_lowercase, string.digits, "!@#%^*-_=+"]
while True:
    pw = "".join(secrets.choice("".join(clases)) for _ in range(24))
    if all(any(c in k for c in pw) for k in clases):
        break
json.dump({"UserName": usuario, "Password": pw, "PasswordResetRequired": False}, open(perfil, "w"))
json.dump({"usuario": usuario, "contrasena": pw, "consola": consola}, open(secreto, "w"))
EOF

  if aws_ iam get-login-profile --user-name "$usuario" >/dev/null 2>&1; then
    aws_ iam update-login-profile --cli-input-json "file://$tmp/perfil.json"
  else
    aws_ iam create-login-profile --cli-input-json "file://$tmp/perfil.json" >/dev/null
  fi
  aws_ secretsmanager put-secret-value --secret-id "$secreto" --secret-string "file://$tmp/secreto.json" >/dev/null
  rm -f "$tmp"/*.json
  echo "OK: $eq → usuario $usuario, contraseña en el secreto $secreto"
done
echo "Consola: https://$cuenta.signin.aws.amazon.com/console"
echo "Para leerla: aws secretsmanager get-secret-value --secret-id mcnet/<equipo>/consola --query SecretString --output text"
