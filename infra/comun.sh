# shellcheck shell=bash
# Funciones comunes de los scripts de operación (source desde infra/*.sh y infra/equipo/*.sh).
# Cada equipo es un workspace de infra/equipo; se elige con TF_WORKSPACE para poder correr varios a la vez.

infra=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# Perfil de AWS: PERFIL, si no AWS_PROFILE, si no "default". Terraform lo recibe por TF_VAR_perfil_aws.
# SIN_PERFIL=1: las credenciales del entorno, sin perfil (el rol del panel en CodeBuild).
if [[ ${SIN_PERFIL:-} == 1 ]]; then perfil=""; else perfil=${PERFIL:-${AWS_PROFILE:-default}}; fi
# Región de los equipos y de compartido (el estado de Terraform y el registro de fallas están en us-east-1: backend.hcl).
region=${REGION:-sa-east-1}
region_estado=us-east-1
export AWS_REGION=$region TF_VAR_perfil_aws=$perfil TF_VAR_region=$region
if [[ -n $perfil ]]; then export AWS_PROFILE=$perfil; else unset AWS_PROFILE; fi

aws_() { aws ${perfil:+--profile "$perfil"} --region "$region" "$@"; }
aws_estado() { aws ${perfil:+--profile "$perfil"} --region "$region_estado" "$@"; }

# Candado: solo se opera en la cuenta de la hackatón (cuenta-aws). En ~/.aws/config conviven perfiles de clientes:
# con uno de ellos, el script corta acá antes de tocar nada. Una vez por perfil (los scripts anidados no repiten).
cuenta_hackaton=$(<"$infra/cuenta-aws")
if [[ ! $cuenta_hackaton =~ ^[0-9]{12}$ ]]; then
  echo "Completar infra/cuenta-aws con el ID (12 dígitos) de la cuenta de AWS de la hackatón." >&2
  exit 1
fi
if [[ ${CUENTA_VERIFICADA:-} != "${perfil:-(entorno)}" ]]; then
  cuenta_en_uso=$(aws_ sts get-caller-identity --query Account --output text 2>/dev/null)
  if [[ $cuenta_en_uso != "$cuenta_hackaton" ]]; then
    echo "El perfil ${perfil:-(credenciales del entorno)} apunta a la cuenta ${cuenta_en_uso:-desconocida (¿sesión vencida? aws sso login --profile $perfil)}," \
      "no a la de la hackatón ($cuenta_hackaton). No se hace nada." >&2
    exit 1
  fi
  export CUENTA_VERIFICADA=${perfil:-(entorno)}
fi

# Backend S3 del estado. El bucket lleva el ID de la cuenta en uso (lo crea bootstrap) y backend.hcl no admite
# variables: se lee de la cuenta al hacer init, así no hay que escribirlo en ningún lado.
# iniciar <carpeta de infra> <clave del estado>
iniciar() {
  local cuenta
  cuenta=$(aws_ sts get-caller-identity --query Account --output text) && [[ -n $cuenta ]] \
    || { echo "No se pudo leer la cuenta con el perfil $perfil" >&2; return 1; }
  terraform -chdir="$infra/$1" init -input=false -reconfigure -backend-config=../backend.hcl \
    -backend-config="bucket=craftech-hackaton-tfstate-$cuenta" ${perfil:+-backend-config="profile=$perfil"} -backend-config="key=$2"
}

# ¿Sigue existiendo? La API de etiquetas (y también ec2 describe-tags) muestra por un tiempo lo que ya se borró: en la
# primera prueba, 82 recursos minutos después del destroy. Se pregunta a cada servicio por el recurso.
existe_ec2() { aws_ ec2 "$1" "$2" "$3" >/dev/null 2>&1; } # existe_ec2 <describe-…> <--…-ids> <id>
vigente() { # vigente <ARN>: sale con 0 si el recurso sigue existiendo (lo usan residuos.sh y restos.sh)
  local arn=$1 id=${1##*/} tipo estado=""
  case $arn in
    arn:aws:ec2:*)
      tipo=${arn#arn:aws:ec2:*:*:}; tipo=${tipo%%/*}
      case $tipo in
        instance) estado=$(aws_ ec2 describe-instances --instance-ids "$id" --query 'Reservations[0].Instances[0].State.Name' --output text 2>/dev/null) ;;
        spot-instances-request) estado=$(aws_ ec2 describe-spot-instance-requests --spot-instance-request-ids "$id" --query 'SpotInstanceRequests[0].State' --output text 2>/dev/null) ;;
        # Flotas "instant": el registro de cada lanzamiento de Auto Mode; no mantienen capacidad ni cuestan.
        fleet) estado=$(aws_ ec2 describe-fleets --fleet-ids "$id" --query 'Fleets[0].[Type,FleetState]' --output text 2>/dev/null)
          [[ $estado == instant* ]] && estado=deleted ;;
        natgateway) estado=$(aws_ ec2 describe-nat-gateways --nat-gateway-ids "$id" --query 'NatGateways[0].State' --output text 2>/dev/null) ;;
        vpc-endpoint) estado=$(aws_ ec2 describe-vpc-endpoints --vpc-endpoint-ids "$id" --query 'VpcEndpoints[0].State' --output text 2>/dev/null) ;;
        volume) existe_ec2 describe-volumes --volume-ids "$id"; return ;;
        network-interface) existe_ec2 describe-network-interfaces --network-interface-ids "$id"; return ;;
        subnet) existe_ec2 describe-subnets --subnet-ids "$id"; return ;;
        vpc) existe_ec2 describe-vpcs --vpc-ids "$id"; return ;;
        security-group) existe_ec2 describe-security-groups --group-ids "$id"; return ;;
        security-group-rule) existe_ec2 describe-security-group-rules --security-group-rule-ids "$id"; return ;;
        route-table) existe_ec2 describe-route-tables --route-table-ids "$id"; return ;;
        network-acl) existe_ec2 describe-network-acls --network-acl-ids "$id"; return ;;
        internet-gateway) existe_ec2 describe-internet-gateways --internet-gateway-ids "$id"; return ;;
        elastic-ip) existe_ec2 describe-addresses --allocation-ids "$id"; return ;;
        launch-template) existe_ec2 describe-launch-templates --launch-template-ids "$id"; return ;;
        vpc-flow-log) [[ $(aws_ ec2 describe-flow-logs --flow-log-ids "$id" --query 'length(FlowLogs)' --output text 2>/dev/null) =~ ^[1-9] ]]; return ;;
        *) return 0 ;;
      esac
      [[ -n $estado && ! ${estado,,} =~ ^(none|terminated|closed|cancelled|deleted.*|failed)$ ]] ;;
    # Las claves en borrado programado no se cobran durante la espera:
    # https://aws.amazon.com/blogs/security/aws-key-management-service-now-supports-deletion-of-encryption-keys
    arn:aws:kms:*) [[ $(aws_ kms describe-key --key-id "$arn" --query KeyMetadata.KeyState --output text 2>/dev/null) =~ ^(Enabled|Disabled|PendingImport|Creating|Updating)$ ]] ;;
    arn:aws:elasticloadbalancing:*) aws_ elbv2 describe-tags --resource-arns "$arn" >/dev/null 2>&1 ;;
    arn:aws:eks:*:cluster/*) aws_ eks describe-cluster --name "$id" >/dev/null 2>&1 ;;
    arn:aws:rds:*:db:*) aws_ rds describe-db-instances --db-instance-identifier "${arn##*:}" >/dev/null 2>&1 ;;
    arn:aws:rds:*:subgrp:*) aws_ rds describe-db-subnet-groups --db-subnet-group-name "${arn##*:}" >/dev/null 2>&1 ;;
    arn:aws:elasticache:*:serverlesscache:*) aws_ elasticache describe-serverless-caches --serverless-cache-name "${arn##*:}" >/dev/null 2>&1 ;;
    arn:aws:elasticache:*:user:*) aws_ elasticache describe-users --user-id "${arn##*:}" >/dev/null 2>&1 ;;
    arn:aws:elasticache:*:usergroup:*) aws_ elasticache describe-user-groups --user-group-id "${arn##*:}" >/dev/null 2>&1 ;;
    # Un secreto con fecha de borrado ya no se puede leer; la espera la decide su recovery window.
    arn:aws:secretsmanager:*) [[ $(aws_ secretsmanager describe-secret --secret-id "$arn" --query 'DeletedDate' --output text 2>/dev/null) == None ]] ;;
    arn:aws:logs:*) [[ -n $(aws_ logs describe-log-groups --log-group-name-prefix "${arn#*:log-group:}" --query 'logGroups[0].logGroupName' --output text 2>/dev/null | grep -v None) ]] ;;
    *) true ;;
  esac
}

# Lista de equipos: s3://<bucket del estado>/equipos.txt (la escriben el panel y make equipo-alta; los equipos no leen
# S3), en el mismo formato que equipos.txt: uno por línea, # comenta, y "<equipo>  # baja" para uno dado de baja,
# que conserva su lugar (la posición fija la variante de cada falla: fallas.sh). Si S3 no tiene lista, la de
# infra/equipos.txt. EQUIPOS="a b" las reemplaza a las dos.
registro_equipos() { # una línea "<equipo> activo|baja" por equipo, en orden
  local texto err
  if [[ -n ${EQUIPOS:-} ]]; then tr ' ' '\n' <<<"$EQUIPOS" | grep -v '^$' | sed 's/$/ activo/'; return; fi
  if [[ -z ${_registro_equipos:-} ]]; then
    if texto=$(aws_estado s3 cp --quiet "s3://craftech-hackaton-tfstate-$cuenta_hackaton/equipos.txt" - 2>/dev/null); then
      _registro_equipos=$texto
    elif [[ -f $infra/equipos.txt ]]; then
      _registro_equipos=$(<"$infra/equipos.txt")
    else
      err="Sin lista de equipos: agregarlos desde el panel o con make equipo-alta EQUIPO=<nombre> (o EQUIPOS=\"a b\")"
      echo "$err" >&2; return 1
    fi
  fi
  awk '{ linea = $0; nombre = linea; sub(/#.*/, "", nombre); gsub(/[[:space:]]/, "", nombre)
         if (nombre != "") print nombre, (linea ~ /#[[:space:]]*baja/ ? "baja" : "activo") }' <<<"$_registro_equipos"
}
equipos() { local r; r=$(registro_equipos) || return 1; awk '$2 == "activo" { print $1 }' <<<"$r"; }
posicion_equipo() { registro_equipos 2>/dev/null | awk -v e="$1" '$1 == e { print NR - 1; exit }'; } # 0, 1, ... (cuenta las bajas)
# Alta (al final, o reactivar uno dado de baja en su lugar) y baja de un equipo en la lista de S3.
cambiar_equipo() { # cambiar_equipo alta|baja <equipo>
  local r nuevo destino="s3://craftech-hackaton-tfstate-$cuenta_hackaton/equipos.txt"
  [[ $2 =~ ^[a-z][a-z0-9-]{1,20}$ ]] || { echo "Nombre de equipo inválido: $2 (minúsculas, números y guiones)" >&2; return 1; }
  r=$(EQUIPOS="" registro_equipos 2>/dev/null) || r=""
  if [[ $1 == alta ]]; then
    if grep -q "^$2 " <<<"$r"; then nuevo=$(sed "s/^$2 baja\$/$2 activo/" <<<"$r"); else nuevo=$(printf '%s\n%s activo' "$r" "$2" | grep -v '^$'); fi
  else
    grep -q "^$2 " <<<"$r" || { echo "No existe el equipo $2" >&2; return 1; }
    nuevo=$(sed "s/^$2 activo\$/$2 baja/" <<<"$r")
  fi
  awk '{ print ($2 == "baja" ? $1 "  # baja" : $1) }' <<<"$nuevo" | aws_estado s3 cp --quiet --content-type text/plain - "$destino"
  unset _registro_equipos
}

# Fallas activas del equipo. El registro es s3://<bucket del estado>/fallas/<equipo>.tfvars.json: lo escriben
# fallas.sh (desde la terminal o desde el panel, en CodeBuild) y lo leen el panel y el validador. Los equipos no leen
# S3 (acceso.tf). Terraform usa la copia local, infra/equipo/fallas/<equipo>.tfvars.json (-var-file).
archivo_fallas() { echo "$infra/equipo/fallas/$1.tfvars.json"; }
args_fallas() { local f; f=$(archivo_fallas "$1"); [[ -f $f ]] && echo "-var-file=$f"; true; }
clave_fallas() { echo "fallas/$1.tfvars.json"; }
# Trae el registro del equipo a la copia local (sin registro: sin fallas). Si no puede leerlo, falla: seguir sin
# fallas haría que un apply completo las repare todas.
bajar_fallas() {
  local f err; f=$(archivo_fallas "$1"); mkdir -p "$(dirname "$f")"
  if err=$(aws_estado s3api get-object --bucket "craftech-hackaton-tfstate-$cuenta_hackaton" --key "$(clave_fallas "$1")" "$f.tmp" 2>&1 >/dev/null); then
    mv "$f.tmp" "$f"
  elif [[ $err == *NoSuchKey* ]]; then
    rm -f "$f" "$f.tmp"
  else
    rm -f "$f.tmp"; echo "No se pudo leer el registro de fallas de $1: $err" >&2; return 1
  fi
}
subir_fallas() { # copia local -> registro (sin copia local: lo borra)
  local f destino; f=$(archivo_fallas "$1"); destino="s3://craftech-hackaton-tfstate-$cuenta_hackaton/$(clave_fallas "$1")"
  if [[ -f $f ]]; then aws_estado s3 cp --quiet --content-type application/json "$f" "$destino"; else aws_estado s3 rm --quiet "$destino"; fi
}

# Terraform del equipo $1 con su workspace y caché de Helm propia (varios equipos en paralelo no se pisan).
tfe() {
  local eq=$1; shift
  TF_WORKSPACE=$eq HELM_CACHE_HOME="$infra/equipo/.helm/$eq/cache" HELM_CONFIG_HOME="$infra/equipo/.helm/$eq/config" \
    terraform -chdir="$infra/equipo" "$@"
}

asegurar_workspace() {
  terraform -chdir="$infra/equipo" workspace list | sed 's/^[* ]*//' | grep -qx "$1" \
    || terraform -chdir="$infra/equipo" workspace new "$1" >/dev/null
}

# Auto Mode crea instancias, discos e interfaces de red "administrados" que EC2 oculta por defecto en la consola y
# en los describe (cuentas nuevas desde el 22/04/2026). Para que los participantes vean los nodos y para que
# restos.sh y cuotas.sh los encuentren, la región tiene que estar en "visible".
# https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/amazon-ec2-managed-instances.html#managed-resource-visibility-settings
visibilidad() { aws_ ec2 get-managed-resource-visibility --query 'Visibility.DefaultVisibility' --output text 2>/dev/null || echo desconocida; }

confirmar() { # confirmar "<pregunta>"; SI=1 lo saltea
  [[ ${SI:-0} == 1 ]] && return 0
  local r; read -r -p "$1 Escribir 'si' para seguir: " r; [[ $r == si ]]
}

# Corre "$@" para cada equipo en paralelo (el equipo reemplaza a {}), con registro en equipo/registros/.
# Devuelve 1 si alguno falló y muestra cuáles.
en_paralelo() {
  local accion=$1; shift
  local dir="$infra/equipo/registros"; mkdir -p "$dir"
  local -A pids=()
  local eq
  for eq in $(equipos); do
    local cmd=("${@//\{\}/$eq}")
    ( "${cmd[@]}" ) >"$dir/$eq-$accion.log" 2>&1 &
    pids[$eq]=$!
    echo "  $eq: $accion en curso (registro: equipo/registros/$eq-$accion.log)"
  done
  local fallo=0
  for eq in "${!pids[@]}"; do
    if wait "${pids[$eq]}"; then echo "OK: $eq $accion"; else echo "FALLA: $eq $accion (ver equipo/registros/$eq-$accion.log)"; fallo=1; fi
    # MOSTRAR_REGISTROS=1 (CodeBuild): el registro va también a la salida, que es lo que muestra el panel.
    [[ ${MOSTRAR_REGISTROS:-} == 1 ]] && sed "s/^/  [$eq] /" "$dir/$eq-$accion.log"
  done
  return $fallo
}
