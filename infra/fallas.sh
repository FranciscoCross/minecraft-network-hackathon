#!/usr/bin/env bash
# Romper y reparar la infraestructura de los equipos (solo organizadores).
#
#   fallas.sh lista                              catálogo de fallas
#   fallas.sh estado                             fallas activas por equipo
#   fallas.sh romper  <equipo|todos> <falla> [valor]   sin valor: la variante del equipo (VARIANTE=0: la de siempre)
#   fallas.sh reparar <equipo|todos> <falla>
#   fallas.sh reparar <equipo|todos> todo        sin fallas y apply completo (deshace también lo que tocaron)
#   fallas.sh bajar   <equipo|todos>             trae el registro de S3 a equipo/fallas/ (lo usa make plan)
#   fallas.sh catalogo                           catálogo en JSON (lo usa el panel)
#
# Las fallas activas de cada equipo quedan en el registro de S3 (comun.sh: bajar_fallas), con copia en
# equipo/fallas/<equipo>.tfvars.json (variable "fallas"). Las mismas desde la terminal y desde el panel.
# romper y reparar aplican solo los recursos de esa falla (-target): lo que un equipo ya arregló a mano no se
# vuelve a romper. Por eso, durante el evento, nada de apply completos salvo "reparar ... todo".
# "todos" = los equipos activos de la lista (comun.sh: registro_equipos; o EQUIPOS="a b"). SI=1 no pide confirmación.
set -euo pipefail
# shellcheck source=comun.sh
source "$(dirname "$0")/comun.sh"

# falla -> clave de var.fallas | valor por defecto | recursos que toca | descripción
declare -A clave valor objetivos descripcion
clave[dns-srv]=dns_srv_puerto;    valor[dns-srv]=25566
objetivos[dns-srv]="module.dns.aws_route53_record.this[\"srv\"]"
descripcion[dns-srv]="La dirección habitual del juego no funciona (SRV: el registro DNS que le dice a Minecraft Java a qué máquina y puerto conectarse; apunta a otro puerto. Necesita dominio)"
# dns-play: play.<equipo> (y con él el SRV, que apunta a play.) manda al ALB de la web, que no escucha el juego.
clave[dns-play]=dns_play_web;     valor[dns-play]=true
objetivos[dns-play]="module.dns.aws_route53_record.this[\"play\"]"
descripcion[dns-play]="Nadie puede entrar al juego (el registro DNS play.<equipo> apunta al ALB de la web en lugar del NLB del juego)"
# sg-db: la regla del SG de MariaDB abre otro puerto. Las conexiones abiertas siguen (el SG las sigue); las nuevas no.
clave[sg-db]=sg_db_puerto;   valor[sg-db]=3307
objetivos[sg-db]="aws_vpc_security_group_ingress_rule.mariadb"
descripcion[sg-db]="Los servidores no llegan a la base de datos (la regla del SG de MariaDB abre otro puerto que el 3306)"
# host-grafana: el Ingress de Grafana pide otro nombre; el ALB no tiene regla para grafana.<equipo> y responde 404.
clave[host-grafana]=grafana_host; valor[host-grafana]=grafna
objetivos[host-grafana]="helm_release.entrada_web"
descripcion[host-grafana]="Grafana responde 404 (el Ingress de Grafana pide un nombre mal escrito: el ALB, que separa los sitios por nombre, no tiene regla para grafana.<equipo>)"
# sg-nlb: el acceso queda abierto solo a la IP pública de la organización (ip-organizacion), como quien lo cerró para
# probar desde su conexión. Las sondas del cliente salen de AWS, así que para él no entra nadie.
ip_organizacion=$( (grep -v "^[[:space:]]*#" "$infra/ip-organizacion" 2>/dev/null || true) | tr -d "[:space:]")
clave[sg-nlb]=sg_nlb_origen;      valor[sg-nlb]=${ip_organizacion:-192.0.2.10}/32
objetivos[sg-nlb]="helm_release.entrada_juego"
descripcion[sg-nlb]="Nadie puede entrar al juego (SG = security group, el firewall del NLB, el balanceador del juego: solo acepta una IP; sale de loadBalancerSourceRanges del Service juego)"
clave[nacl-udp]=nacl_udp_bloqueado; valor[nacl-udp]=true
objetivos[nacl-udp]="module.vpc.aws_network_acl_rule.private_inbound"
descripcion[nacl-udp]="Los jugadores de Bedrock (UDP) no entran; los de Java (TCP) sí (NACL = Network Access Control List, el filtro de tráfico de cada subred: una regla DENY de UDP 19132 se evalúa antes que las que lo permiten)"
clave[ruta-nat]=a5_sin_ruta_nat;   valor[ruta-nat]=true
objetivos[ruta-nat]="module.vpc.aws_route.private_nat_gateway"
descripcion[ruta-nat]="Los mundos dormidos no pueden despertar (las subredes privadas no tienen la ruta 0.0.0.0/0 al NAT Gateway: los nodos no salen a internet y uno nuevo no baja su imagen)"
# Dentro del clúster (modules/juego, variable fallas): aplica solo el release del servidor (con su ConfigMap de
# archivos). Nunca juego_base: reaplicarlo desharía lo que los equipos ya arreglaron.
J=module.juego.helm_release
clave[http-mapa]=http_mapa_puerto; valor[http-mapa]=8101
objetivos[http-mapa]="$J.servidor[\"survival\"]"
descripcion[http-mapa]="El mapa web devuelve 502 (HTTP: el Service survival-mapa manda las peticiones a un puerto del pod donde no escucha nadie; el bueno es 8100)"

# Variante por equipo (docs/03: "misma falla, distinto valor"): sale de la posición del equipo en la lista (las bajas
# conservan su lugar; o de
# su nombre si no está), así es la misma en cada corrida y, con hasta 5 equipos seguidos en la lista (creeper, enderman,
# zombie, skeleton y wither), la solución de un equipo no sirve en el de al lado. VARIANTE=0 usa el valor por defecto.
declare -A variantes
variantes[dns-srv]="25566 25567 25568 25569 25570"
variantes[sg-nlb]="${valor[sg-nlb]}" # la misma para todos los equipos: la solución (abrir a internet) no cambia
variantes[sg-db]="3307 3360 3316 3036 3366"
variantes[host-grafana]="grafna graphana grafanna grafan garfana"
variantes[http-mapa]="8101 8110 8180 8200 8120"
variante() { # variante <equipo> <falla>
  local -a opciones=()
  local n
  read -ra opciones <<<"${variantes[$2]:-}"
  if [[ ${VARIANTE:-1} == 0 || ${#opciones[@]} -eq 0 ]]; then echo "${valor[$2]}"; return; fi
  n=$(posicion_equipo "$1")
  [[ -n $n ]] || n=$(printf '%s' "$1" | cksum | cut -d' ' -f1)
  echo "${opciones[$((n % ${#opciones[@]}))]}"
}

uso() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

equipos_de() { if [[ $1 == todos ]]; then equipos; else echo "$1"; fi; }

leer() { local f; bajar_fallas "$1" || exit 1; f=$(archivo_fallas "$1"); if [[ -f $f ]]; then jq -c '.fallas' "$f"; else echo '{}'; fi; }

escribir() { # escribir <equipo> <json de fallas>: copia local y registro de S3
  local f; f=$(archivo_fallas "$1"); mkdir -p "$(dirname "$f")"
  if [[ $2 == '{}' ]]; then rm -f "$f"; else jq -n --argjson x "$2" '{fallas: $x}' >"$f"; fi
  subir_fallas "$1"
}

# Valor JSON: números y true/false tal cual; el resto como texto.
json_de() { if [[ $1 =~ ^[0-9]+$|^(true|false)$ ]]; then echo "$1"; else jq -Rn --arg v "$1" '$v'; fi; }

# ruta-nat arreglada desde la consola: la ruta 0.0.0.0/0 al NAT existe, pero no está en el estado (la falla la sacó), y
# el apply que la vuelve a declarar falla con RouteAlreadyExists (reparar todo de wither, 30/10/2026). Se importa antes
# del plan, así el apply la toma como propia.
adoptar_ruta_nat() {
  local eq=$1 estado rt i rtb
  estado=$(tfe "$eq" state list 2>/dev/null) || return 0
  for rt in $(grep -E '^module\.vpc\.aws_route_table\.private\[[0-9]+\]$' <<<"$estado"); do
    i=${rt##*[}; i=${i%]}
    grep -qxF "module.vpc.aws_route.private_nat_gateway[$i]" <<<"$estado" && continue
    rtb=$(tfe "$eq" state show -no-color "$rt" | awk '$1 == "id" { gsub(/"/, "", $3); print $3; exit }')
    [[ -n $rtb ]] || continue
    if [[ $(aws_ ec2 describe-route-tables --route-table-ids "$rtb" --output text \
      --query "length(RouteTables[0].Routes[?DestinationCidrBlock=='0.0.0.0/0'])") != 0 ]]; then
      echo "  [$eq] la ruta 0.0.0.0/0 de la tabla privada se creó a mano: se importa al estado"
      # shellcheck disable=SC2046 # args_fallas: cero o un argumento
      tfe "$eq" import -input=false $(args_fallas "$eq") "module.vpc.aws_route.private_nat_gateway[$i]" "${rtb}_0.0.0.0/0" >/dev/null
    fi
  done
}

aplicar() { # aplicar <falla|todo> <equipos...>: plan por equipo, una confirmación, apply en paralelo
  local falla=$1; shift
  local targets=()
  # printf %q: los objetivos con índice (servidor["lobby"]) pasan por un bash -c y perderían las comillas.
  if [[ $falla != todo ]]; then for o in ${objetivos[$falla]}; do targets+=("$(printf '%q' "-target=$o")"); done; fi
  mkdir -p "$infra/equipo/planes"
  echo "== Plan"
  # Dentro de un if (abajo) set -e no corta: cada paso devuelve su error.
  EQUIPOS="$*" en_paralelo "plan-falla" bash -c "source '$infra/comun.sh'; tfe {} plan -input=false -out='$infra/equipo/planes/{}-falla.tfplan' \$(args_fallas {}) ${targets[*]}" || return 1
  for eq in "$@"; do
    printf '  %-12s %s\n' "$eq" "$(tfe "$eq" show -json "$infra/equipo/planes/$eq-falla.tfplan" | jq -r '[.resource_changes[]? | .change.actions | select(. != ["no-op"] and . != ["read"]) | join("/")] | group_by(.) | map("\(length) \(.[0])") | join(", ") | if . == "" then "sin cambios" else . end')"
  done
  confirmar "¿Aplicar en: $*?" || { echo "Cancelado."; return 1; }
  echo "== Apply"
  EQUIPOS="$*" en_paralelo "apply-falla" bash -c "source '$infra/comun.sh'; tfe {} apply -input=false '$infra/equipo/planes/{}-falla.tfplan'"
}

accion=${1:-}; [[ -n $accion ]] || uso
case $accion in
  lista)
    for f in $(printf '%s\n' "${!clave[@]}" | sort); do printf '%-8s %s (por defecto: %s)\n' "$f" "${descripcion[$f]}" "${valor[$f]}"; done ;;
  estado)
    for eq in $(equipos); do printf '%-12s %s\n' "$eq" "$(leer "$eq" | jq -r 'to_entries | map("\(.key)=\(.value)") | join(" ") | if . == "" then "sana" else . end')"; done ;;
  bajar)
    [[ $# -ge 2 ]] || uso
    for eq in $(equipos_de "$2"); do bajar_fallas "$eq"; done ;;
  catalogo)
    for f in $(printf '%s\n' "${!clave[@]}" | sort); do
      jq -n --arg id "$f" --arg clave "${clave[$f]}" --arg valor "${valor[$f]}" --arg descripcion "${descripcion[$f]}" \
        --arg variantes "${variantes[$f]:-}" '{id: $id, clave: $clave, valor: $valor, descripcion: $descripcion,
        variantes: ($variantes | split(" ") | map(select(. != "")))}'
    done | jq -s . ;;
  romper|reparar)
    [[ $# -ge 3 ]] || uso
    destino=$2; falla=$3
    [[ $falla == todo && $accion == reparar ]] || [[ -n ${clave[$falla]:-} ]] || { echo "No existe la falla $falla (ver: fallas.sh lista)"; exit 1; }
    mapfile -t lista < <(equipos_de "$destino")
    # Sin init (una copia nueva, como la de CodeBuild en el panel): el backend del estado de los equipos.
    [[ -f $infra/equipo/.terraform/terraform.tfstate ]] || iniciar equipo terraform.tfstate >/dev/null
    declare -A previo=()
    for eq in "${lista[@]}"; do
      asegurar_workspace "$eq"
      actual=$(leer "$eq")
      previo[$eq]=$actual
      # QUITAR (la secuencia del panel: secuencia.py): fallas ya resueltas que salen del registro al sembrar la que sigue.
      # El -target incluye las dependencias del recurso y, con ellas registradas, desharía lo que el equipo arregló.
      if [[ $accion == romper ]]; then
        for q in ${QUITAR:-}; do
          if [[ -n ${clave[$q]:-} ]]; then actual=$(jq -c --arg k "${clave[$q]}" 'del(.[$k])' <<<"$actual"); fi
        done
      fi
      case $accion/$falla in
        reparar/todo) nuevo='{}' ;;
        reparar/*)    nuevo=$(jq -c --arg k "${clave[$falla]}" 'del(.[$k])' <<<"$actual") ;;
        romper/*)     nuevo=$(jq -c --arg k "${clave[$falla]}" --argjson v "$(json_de "${4:-$(variante "$eq" "$falla")}")" '.[$k] = $v' <<<"$actual") ;;
      esac
      escribir "$eq" "$nuevo"
      if [[ $accion == reparar && ($falla == todo || $falla == ruta-nat) ]]; then adoptar_ruta_nat "$eq"; fi
    done
    # Si el plan o el apply fallan, el registro vuelve a lo que había: si no, diría sembrada una falla que no está.
    # (Con un apply a medias, lo que haya quedado aplicado lo muestra el validador; correr de nuevo lo completa.)
    if ! aplicar "$falla" "${lista[@]}"; then
      for eq in "${lista[@]}"; do escribir "$eq" "${previo[$eq]}"; done
      echo "FALLA: $accion $falla no se aplicó; el registro de fallas quedó como estaba" >&2
      exit 1
    fi
    # A5 se nota cuando un mundo tiene que arrancar en un nodo nuevo (sin la imagen) o el proxy se reinicia: al
    # sembrarla se duermen los mundos (el despertador los levanta cuando alguien los elige, y ahí falla). El survival
    # no: no duerme nunca (su mapa web tiene que responder).
    # Para que se vea enseguida, sin esperar a que alguien elija un mundo: con la ruta ya sacada (el apply de arriba), se
    # saca el nodo de PvP, que tiene la imagen, y se lo despierta. Auto Mode crea un nodo nuevo que no puede bajar la
    # imagen de ECR (su API sale por el NAT): pvp-0 queda en ErrImagePull y el cliente simulado se queja solo. El
    # despertador no lo vuelve a dormir: solo duerme mundos que responden y están vacíos.
    if [[ $accion == romper && $falla == ruta-nat ]]; then
      for eq in "${lista[@]}"; do
        kc="$infra/equipo/.kube/$eq"
        aws_ eks update-kubeconfig --name "mc-$eq" --alias "mc-$eq" --kubeconfig "$kc" >/dev/null
        k() { kubectl --kubeconfig "$kc" --context "mc-$eq" "$@"; }
        k -n juego scale statefulset skyblock pvp minijuego --replicas=0
        k -n juego wait --for=delete pod/pvp-0 --timeout=180s 2>/dev/null || true
        for nodo in $(k get nodes -l mcnet/servidor=pvp -o jsonpath='{.items[*].metadata.name}'); do
          claim=$(k get nodeclaims -o jsonpath="{range .items[?(@.status.nodeName==\"$nodo\")]}{.metadata.name}{end}")
          [[ -z $claim ]] || k delete nodeclaim "$claim" --wait=true --timeout=300s >/dev/null || true
        done
        k -n juego scale statefulset pvp --replicas=1
        echo "  $eq: PvP despertado en un nodo nuevo, sin salida a internet (queda en ErrImagePull)"
      done
    fi
    "$0" estado ;;
  *) uso ;;
esac
