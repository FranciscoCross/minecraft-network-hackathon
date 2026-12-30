#!/usr/bin/env bash
# Verifica el clúster de un equipo ya desplegado, desde afuera (como un jugador) y desde adentro.
# Uso: make verificar EQUIPO=<nombre>   (o: equipo/verificar.sh <nombre>)
# Sale con 1 si algo falla. No cambia nada.
set -uo pipefail

equipo=${1:?Uso: verificar.sh <equipo>}
# SIN_PERFIL=1: las credenciales del entorno (el panel, en CodeBuild).
if [[ ${SIN_PERFIL:-} == 1 ]]; then perfil=""; else perfil=${PERFIL:-${AWS_PROFILE:-default}}; fi
region=${REGION:-sa-east-1}
aqui=$(cd "$(dirname "$0")" && pwd)
pruebas=$aqui/../local/pruebas
ctx=mc-$equipo
nombre=mc-$equipo

falla=0
ok() { echo "OK: $*"; }
mal() { echo "FALLA: $*"; falla=1; }
# Kubeconfig propio del equipo: no toca ~/.kube/config (make todos verifica varios equipos).
kc="$aqui/.kube/$equipo"
k() { command kubectl --kubeconfig "$kc" --context "$ctx" "$@"; }
aws_() { aws ${perfil:+--profile "$perfil"} --region "$region" "$@"; }
# Salidas de Terraform por JSON: con -raw, si el apply no terminó, el aviso "No outputs found" sale mezclado con el valor.
tf() { terraform -chdir="$aqui" output -json 2>/dev/null | jq -r --arg k "$1" '.[$k].value // empty'; }

# TF_WORKSPACE en lugar de "workspace select": se puede verificar un equipo mientras se aplica otro.
export TF_WORKSPACE=$equipo
terraform -chdir="$aqui" workspace list | sed 's/^[* ]*//' | grep -qx "$equipo" || { echo "No existe el workspace $equipo"; exit 1; }
aws_ eks update-kubeconfig --name "$nombre" --alias "$ctx" --kubeconfig "$kc" >/dev/null || { echo "No se pudo configurar kubectl"; exit 1; }

echo "== Nodos y pods"
sistema=$(k get nodes -l mcnet/pool=sistema --no-headers 2>/dev/null | grep -c ' Ready')
juego=$(k get nodes -l mcnet/pool=juego --no-headers 2>/dev/null | grep -c ' Ready')
# Solo los servidores de juego (StatefulSets con mcnet/rol=servidor).
servidores=$(k -n juego get statefulsets -o json | jq '[.items[] | select(.spec.template.metadata.labels["mcnet/rol"] == "servidor") | .spec.replicas] | add // 0')
# Dos como mínimo: las réplicas del proxy van en nodos distintos (Auto Mode puede agregar más).
[[ $sistema -ge 2 ]] && ok "nodos de sistema listos: $sistema" || mal "nodos de sistema listos: $sistema (se esperan 2 o más)"
# Nodos sin servidor: los de mundos que el despertador acaba de dormir (Auto Mode los saca a los 2 min).
con_servidor=$(k get pods -n juego -l mcnet/rol=servidor -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort -u | grep -c .)
vacios=$(( juego - con_servidor ))
nota=""; ((vacios > 0)) && nota=" (más $vacios vacíos que Auto Mode está sacando)"
[[ $con_servidor -eq $servidores ]] && ok "nodos de juego: $con_servidor, uno por servidor$nota" \
  || mal "nodos de juego: $juego ($con_servidor con servidor) para $servidores servidores"
visible=$(aws_ ec2 get-managed-resource-visibility --query Visibility.DefaultVisibility --output text 2>/dev/null)
[[ $visible == visible ]] && ok "los nodos de Auto Mode se ven en la consola de EC2" || mal "los nodos de Auto Mode están ocultos en EC2 (${visible:-sin dato}): make visibilidad"
for pool in sistema juego; do
  # Tipo y capacidad (spot, u on-demand si no había spot) de cada nodo.
  tipos=$(k get nodes -l mcnet/pool=$pool -o jsonpath='{range .items[*]}{.metadata.labels.node\.kubernetes\.io/instance-type} {.metadata.labels.karpenter\.sh/capacity-type}{"\n"}{end}' | sort | uniq -c | tr -s ' ' | tr '\n' ',')
  echo "     tipos de instancia de $pool:${tipos%,}"
done
pods_proxy=$(k -n juego get pods -l app=proxy-minecraft-proxy -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | grep -c .)
nodos_proxy=$(k -n juego get pods -l app=proxy-minecraft-proxy -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort -u | grep -c .)
[[ $pods_proxy -ge 2 && $nodos_proxy -eq $pods_proxy ]] && ok "réplicas del proxy en nodos distintos: $pods_proxy" || mal "réplicas del proxy: $pods_proxy en $nodos_proxy nodo(s)"
for ns in juego monitoreo kube-system; do
  no_listos=$(k -n "$ns" get pods --no-headers 2>/dev/null | awk '$3 != "Completed" { split($2, r, "/"); if (r[1] != r[2] || $3 != "Running") print $1 " (" $3 ")" }')
  [[ -z $no_listos ]] && ok "pods de $ns listos" || mal "pods de $ns sin terminar de arrancar: $(echo $no_listos)"
done

echo "== Balanceadores (los crea Auto Mode desde el Service juego y los Ingress mapa y grafana)"
# Por nombre (fijo en entrada.tf y mapa.tf); los target groups, por balanceador: sus nombres los elige Auto Mode.
lb_arn() { aws_ elbv2 describe-load-balancers --names "$1" --query 'LoadBalancers[0].LoadBalancerArn' --output text 2>/dev/null; }
tg_arn() { # tg_arn <balanceador> <consulta JMESPath sobre TargetGroups[]>
  aws_ elbv2 describe-target-groups --load-balancer-arn "$1" --query "TargetGroups[?$2] | [0].TargetGroupArn" --output text 2>/dev/null
}
nlb_arn=$(lb_arn "$nombre-juego"); alb_arn=$(lb_arn "$nombre-web")
[[ -n $nlb_arn && $nlb_arn != None ]] && ok "NLB $nombre-juego" || mal "no existe el NLB $nombre-juego (¿el Service juego tiene su dirección?)"
[[ -n $alb_arn && $alb_arn != None ]] && ok "ALB $nombre-web" || mal "no existe el ALB $nombre-web (¿los Ingress mapa y grafana?)"
# El mapa lo sirve el survival: si duerme (despertador), el target group y el mapa web quedan sin destinos a propósito.
survival_duerme=$([[ $(k -n juego get statefulset survival -o jsonpath='{.spec.replicas}' 2>/dev/null) == 0 ]] && echo si)
declare -A tgs=(
  [proxy]="$(tg_arn "$nlb_arn" "Protocol=='TCP'")"
  [bedrock]="$(tg_arn "$nlb_arn" "Protocol=='UDP'")"
  # Por nombre (k8s-<namespace>-<Service>-<hash>, cortados a 8 letras: Service survival-mapa): con destinos IP, Auto Mode
  # crea el target group con puerto 1, no con el del pod.
  [mapa]="$(tg_arn "$alb_arn" "starts_with(TargetGroupName, 'k8s-juego-survival-')")"
)
for tg in proxy bedrock mapa; do
  if [[ $tg == mapa && -n $survival_duerme ]]; then ok "target group mapa: sin destinos (el survival duerme)"; continue; fi
  sanos=$(aws_ elbv2 describe-target-health --target-group-arn "${tgs[$tg]}" --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text 2>/dev/null)
  [[ ${sanos:-0} -ge 1 ]] && ok "target group $tg: $sanos destinos sanos" || mal "target group $tg sin destinos sanos"
done

# Las capas de las imágenes de ECR están en S3: sin el endpoint, pasan por el NAT (que cobra por GB).
s3=$(aws_ ec2 describe-vpc-endpoints --filters "Name=tag:Equipo,Values=$equipo" "Name=service-name,Values=com.amazonaws.$region.s3" \
  --query 'VpcEndpoints[0].State' --output text 2>/dev/null)
[[ ${s3,,} == available ]] && ok "endpoint de S3 disponible" || mal "endpoint de S3: ${s3:-no existe}"

echo "== Como un jugador (desde esta máquina)"
nlb=$(aws_ elbv2 describe-load-balancers --names "$nombre-juego" --query 'LoadBalancers[0].DNSName' --output text 2>/dev/null)
# Sin NLB no hay a quién hacer ping: con la dirección vacía, el ping iría a esta máquina (y podría responder k3d).
if [[ -z $nlb || $nlb == None ]]; then
  mal "no existe el NLB $nombre-juego"
else
  if r=$(python3 -I "$pruebas/mcping.py" "$nlb:25565" 2>&1); then ok "Java por el NLB: $r"; else mal "Java por el NLB no responde: $r"; fi
  if r=$(python3 -I "$pruebas/bedrockping.py" "$nlb:19132" --intentos 3 2>&1); then ok "Bedrock por el NLB: $r"; else mal "Bedrock por el NLB no responde: $r"; fi
fi
# compartido está en el workspace default (TF_WORKSPACE apunta al equipo).
dominio=$(TF_WORKSPACE=default terraform -chdir="$aqui/../compartido" output -json 2>/dev/null | jq -r '.dominio.value // empty')
if [[ -n $dominio && $dominio != null ]]; then
  srv=$(dig +short SRV "_minecraft._tcp.$equipo.$dominio")
  [[ -n $srv ]] && ok "SRV de $equipo.$dominio: $srv" || mal "no resuelve el SRV _minecraft._tcp.$equipo.$dominio"
  if r=$(python3 -I "$pruebas/mcping.py" "play.$equipo.$dominio:25565" 2>&1); then ok "Java por play.$equipo.$dominio: $r"; else mal "Java por el nombre no responde: $r"; fi
fi
mapa=$(tf mapa)
if [[ -n $survival_duerme ]]; then
  ok "mapa web: no responde mientras el survival duerme (se despierta al entrar al survival)"
elif [[ -z $mapa ]]; then
  mal "sin la salida mapa de Terraform (¿el apply no terminó?)"
else
  codigo=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$mapa/")
  [[ $codigo == 200 ]] && ok "mapa web $mapa: HTTP $codigo" || mal "mapa web $mapa: HTTP $codigo"
fi
# Grafana por el ALB (solo con subdominio; sin él, por port-forward). Desde una IP fuera de cidrs_grafana da 403.
grafana=$(tf grafana)
if [[ $grafana == https://* ]]; then
  codigo=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$grafana/api/health")
  [[ $codigo == 200 ]] && ok "Grafana $grafana: HTTP $codigo" || mal "Grafana $grafana: HTTP $codigo"
fi
# Plan por el ALB (solo con cidrs_admin). La raíz redirige a la página del lobby (302). Desde una IP fuera de
# cidrs_admin da 403: correr verificar desde la oficina.
plan=$(tf plan)
if [[ $plan == https://* ]]; then
  codigo=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$plan/")
  [[ $codigo == 302 || $codigo == 200 ]] && ok "Plan $plan: HTTP $codigo" || mal "Plan $plan: HTTP $codigo (403: esta IP no está en cidrs_admin)"
fi

echo "== Desde adentro (Prometheus)"
consulta() { # PromQL -> JSON de resultados
  k get --raw "/api/v1/namespaces/monitoreo/services/kube-prometheus-stack-prometheus:9090/proxy/api/v1/query?query=$(jq -rn --arg q "$1" '$q|@uri')" | jq -c '.data.result'
}
caidos=$(consulta 'up == 0' | jq -r '[.[].metric | "\(.job)/\(.pod // .instance)"] | join(" ")')
[[ -z $caidos ]] && ok "Prometheus lee todos sus destinos" || mal "destinos caídos en Prometheus: $caidos"
# Los mundos dormidos a propósito (despertador: StatefulSet en 0) no cuentan como caídos.
dormidos_q='label_replace(kube_statefulset_replicas{namespace="juego"} == 0, "server_host", "$1", "statefulset", "(.*)")'
estados=$(consulta "minecraft_status_healthy unless on (server_host) $dormidos_q" | jq -r '[.[] | "\(.metric.server_host)=\(.value[1])"] | sort | join(" ")')
dormidos=$(consulta "$dormidos_q" | jq -r '[.[].metric.server_host] | sort | join(" ")')
[[ -n $estados && $estados != *=0* ]] && ok "mc-monitor: $estados${dormidos:+ (dormidos: $dormidos)}" || mal "mc-monitor ve servidores caídos: ${estados:-sin datos}"
# NodoReemplazadoPorAWS es una interrupción spot: un aviso, no una falla del equipo (queda activa 15 min).
alertas=$(consulta 'ALERTS{alertstate="firing", severity!="none", alertname!="NodoReemplazadoPorAWS"}' | jq -r '[.[].metric.alertname] | unique | join(" ")')
[[ -z $alertas ]] && ok "sin alertas disparando" || mal "alertas disparando: $alertas"
spot=$(consulta 'ALERTS{alertstate="firing", alertname="NodoReemplazadoPorAWS"}' | jq -r '[.[].metric.node] | unique | join(" ")')
[[ -n $spot ]] && echo "     aviso: AWS reemplazó nodos spot en los últimos 15 min: $spot"

echo "== Servicios compartidos (RDS y ElastiCache)"
# A RDS y a ElastiCache no hay pod donde entrar: un pod que corre el cliente y se borra, en un nodo de sistema,
# con las contraseñas del Secret mcnet-secretos y la CA de RDS. Prueba también el camino de red desde el clúster.
efimero() { # efimero <imagen> <comando de sh>
  local pod=verificar-$$-$RANDOM spec
  spec=$(jq -cn --arg pod "$pod" --arg img "$1" --arg cmd "$2" '{spec: {
    nodeSelector: {"mcnet/pool": "sistema"},
    containers: [{name: $pod, image: $img, command: ["sh", "-c", $cmd],
      env: [{name: "MYSQL_PWD", valueFrom: {secretKeyRef: {name: "mcnet-secretos", key: "db-password"}}},
            {name: "REDISCLI_AUTH", valueFrom: {secretKeyRef: {name: "mcnet-secretos", key: "redis-password"}}}],
      volumeMounts: [{name: "ca", mountPath: "/certs", readOnly: true}]}],
    volumes: [{name: "ca", configMap: {name: "mcnet-db-ca", optional: true}}]}}')
  # Sin --rm -i: si el pod termina antes de que kubectl se conecte, kubectl lee los logs de respaldo y la salida
  # sale dos veces ("5" y "5" se leían como 55). Se espera a que termine y se leen los logs una vez.
  k -n juego run "$pod" --restart=Never --image="$1" --overrides="$spec" >/dev/null 2>&1 || return
  local fase=""
  for _ in $(seq 90); do
    fase=$(k -n juego get pod "$pod" -o jsonpath='{.status.phase}' 2>/dev/null)
    [[ $fase == Succeeded || $fase == Failed ]] && break
    sleep 2
  done
  k -n juego logs "$pod" 2>/dev/null
  k -n juego delete pod "$pod" --wait=false >/dev/null 2>&1
}
estado_db=$(aws_ rds describe-db-instances --db-instance-identifier "$nombre" --query 'DBInstances[0].DBInstanceStatus' --output text 2>/dev/null)
[[ $estado_db == available ]] && ok "RDS $nombre: available" || mal "RDS $nombre: ${estado_db:-no existe}"
estado_cache=$(aws_ elasticache describe-serverless-caches --serverless-cache-name "$nombre" --query 'ServerlessCaches[0].Status' --output text 2>/dev/null)
[[ $estado_cache == available ]] && ok "ElastiCache $nombre: available" || mal "ElastiCache $nombre: ${estado_cache:-no existe}"

db=$(tf mariadb)
proxies=$(k -n juego get deploy proxy-minecraft-proxy -o jsonpath='{.spec.replicas}')
esperados=$(( servidores + proxies ))
# Pods distintos conectados con el usuario del juego (mcnet_app, el de LuckPerms y Plan; sin contar esta consulta),
# por TLS verificando la CA. La contraseña del Secret es la de mcnet_app: sin el permiso PROCESS, ve solo sus conexiones.
ips_db=$(efimero mariadb:12.3.3 "mariadb -N -h ${db%:*} -P ${db##*:} -u mcnet_app --ssl-ca=/certs/ca.pem --ssl-verify-server-cert mcnet -e \"select count(distinct substring_index(host, ':', 1)) from information_schema.processlist where user = 'mcnet_app' and id <> connection_id()\"" | tr -dc '0-9')
[[ ${ips_db:-0} -ge $esperados ]] && ok "LuckPerms: $ips_db pods conectados a RDS (TLS)" || mal "LuckPerms: ${ips_db:-0} de $esperados pods conectados a RDS"

valkey=$(tf valkey)
# Camino de red, TLS y contraseña desde el clúster: PING con el usuario de TAB.
pong=$(efimero valkey/valkey:8.1.10-alpine "valkey-cli --tls -h ${valkey%:*} -p ${valkey##*:} --user mcnet PING")
[[ $pong == *PONG* ]] && ok "Valkey responde desde el clúster (TLS, usuario mcnet)" || mal "Valkey no responde desde el clúster: ${pong:-sin respuesta}"
# TAB suscripto en cada réplica (su log). PUBSUB NUMSUB de ElastiCache Serverless no sirve para contarlas: dio 11 y
# después 1 con las mismas 2 réplicas suscriptas (13/10/2026), y CLIENT LIST no existe en serverless.
sin_tab=""
for p in $(k -n juego get pods -l app=proxy-minecraft-proxy -o name); do
  # grep -c y no -q: con pipefail, -q corta la lectura y kubectl termina con SIGPIPE (falso negativo).
  k -n juego logs "$p" 2>/dev/null | grep -c "Redis subscribed to channel" >/dev/null || sin_tab+=" ${p#pod/}"
done
[[ -z $sin_tab ]] && ok "TAB: las $proxies réplicas del proxy suscriptas en Valkey" || mal "TAB sin suscribirse a Valkey en:$sin_tab"
# Maintenance: cada réplica conectada a Valkey (su log). Sin eso, el mantenimiento no se comparte entre réplicas.
sin_mant=""
for p in $(k -n juego get pods -l app=proxy-minecraft-proxy -o name); do
  k -n juego logs "$p" 2>/dev/null | grep -c "\[maintenance\]: Connected to Redis" >/dev/null || sin_mant+=" ${p#pod/}"
done
[[ -z $sin_mant ]] && ok "Maintenance: las $proxies réplicas del proxy conectadas a Valkey" || mal "Maintenance sin Valkey en:$sin_mant"
# Plan: conectado a la base en cada servidor despierto (su log; los dormidos no tienen pod). Después de conectar
# todavía se puede apagar (un parche de las tablas que falla): eso también cuenta como sin base.
sin_plan=""
for p in $(k -n juego get pods -l mcnet/rol=servidor --field-selector=status.phase=Running -o name); do
  log_plan=$(k -n juego logs "$p" -c "$(k -n juego get "$p" -o jsonpath='{.metadata.labels.mcnet/servidor}')" 2>/dev/null | grep "\[Plan\]")
  { grep -cE "MySQL-(conexión a la base de datos establecida|connection established)" <<<"$log_plan" >/dev/null &&
    ! grep -cE "CRITICAL error triggered a plugin shutdown|Database failed to open" <<<"$log_plan" >/dev/null; } || sin_plan+=" ${p#pod/}"
done
[[ -z $sin_plan ]] && ok "Plan: conectado a la base en los servidores despiertos" || mal "Plan sin base en:$sin_plan"
# HuskHomes (/spawn, casas, /tpa) en survival, si está despierto. El spawn lo fija un admin con /setspawn.
if [[ $(k -n juego get pod survival-0 -o jsonpath='{.status.phase}' 2>/dev/null) == Running ]]; then
  k -n juego logs survival-0 -c survival 2>/dev/null | grep -c "\[HuskHomes\] Successfully enabled" >/dev/null \
    && ok "HuskHomes activo en survival$(k -n juego exec survival-0 -c survival -- test -f /data/plugins/HuskHomes/spawn.yml 2>/dev/null || echo ' (falta /setspawn)')" \
    || mal "HuskHomes no arrancó en survival (k -n juego logs survival-0 -c survival | grep HuskHomes)"
fi

echo "== Red de los pods, imágenes, usuario de la base y respaldos"
# Sin SNAT, la respuesta de Bedrock (UDP, con la IP del jugador) vuelve por el NLB (plataforma.tf, local.red_nodos).
snat=$(k get nodeclass mcnet -o jsonpath='{.spec.snatPolicy}' 2>/dev/null)
[[ $snat == Disabled ]] && ok "NodeClass sin SNAT (Bedrock por el NLB)" || mal "NodeClass mcnet con snatPolicy ${snat:-por defecto (Random)}: Bedrock no vuelve por el NLB"
# Las NetworkPolicy solo se aplican con el agente encendido.
[[ $(k -n kube-system get configmap amazon-vpc-cni -o jsonpath='{.data.enable-network-policy-controller}' 2>/dev/null) == true ]] \
  && ok "agente de NetworkPolicy encendido" || mal "agente de NetworkPolicy apagado: las NetworkPolicy no harían nada (ConfigMap amazon-vpc-cni)"
imagen_proxy=$(k -n juego get deploy proxy-minecraft-proxy -o jsonpath='{.spec.template.spec.containers[0].image}')
[[ $imagen_proxy == */mcnet/proxy:* ]] && ok "proxy con la imagen precargada: ${imagen_proxy##*/}" \
  || mal "el proxy no usa la imagen precargada (${imagen_proxy:-sin pod}): baja todo de internet al arrancar"
# El Job que crea mcnet_app (datos.tf): sin él, LuckPerms y Plan no entran a la base.
job_ok=$(k -n datos get jobs -o json 2>/dev/null | jq '[.items[] | select(.metadata.name | startswith("mariadb-usuario-")) | .status.succeeded // 0] | max // 0')
[[ ${job_ok:-0} -ge 1 ]] && ok "usuario mcnet_app creado (Job de datos)" || mal "el Job que crea mcnet_app no terminó bien (k -n datos get jobs,pods)"
# Respaldos del survival en S3 (el primero sale a los 5 min del arranque y después cada hora).
cuenta_aws=$(aws_ sts get-caller-identity --query Account --output text 2>/dev/null)
respaldos=$(aws_ s3 ls "s3://craftech-hackaton-artefactos-$cuenta_aws/respaldos/$equipo/survival/" 2>/dev/null | grep -c '\.tar\.gz$')
# Segundos desde que arrancó el survival (jq: sin depender del date de GNU); vacío si está dormido.
edad=$(k -n juego get pod survival-0 -o json 2>/dev/null | jq -r '(now - (.status.startTime | fromdateiso8601)) | floor')
if [[ ${respaldos:-0} -ge 1 ]]; then
  ok "respaldos del survival en S3: $respaldos"
elif [[ -z $edad || $edad -lt 600 ]]; then
  echo "     aviso: todavía no hay respaldos del survival en S3 (el primero sale a los 5 min de que arranca)"
else
  mal "sin respaldos del survival en S3 y el survival lleva $((edad / 60)) min (k -n juego logs survival-0 -c survival-mc-backup)"
fi

echo "== Acceso del equipo (simulador de políticas de IAM)"
usuario_arn=$(aws_ iam get-user --user-name "$nombre-equipo" --query User.Arn --output text 2>/dev/null)
cuenta=$(aws_ sts get-caller-identity --query Account --output text 2>/dev/null)
# El SG del NLB lo crea Auto Mode (k8s-juego-juego-…); el otro que lleva el NLB (k8s-traffic-…) es el compartido
# que usa para llegar a los pods.
sg_id=$(aws_ elbv2 describe-load-balancers --names "$nombre-juego" --query 'LoadBalancers[0].SecurityGroups' --output text 2>/dev/null \
  | tr '\t' '\n' | while read -r g; do aws_ ec2 describe-security-groups --group-ids "$g" --query 'SecurityGroups[0].[GroupId,GroupName]' --output text; done \
  | awk '$2 !~ /^k8s-traffic-/ {print $1; exit}')
sg_nlb=$([[ -n $sg_id ]] && aws_ ec2 describe-security-groups --group-ids "$sg_id" --query 'SecurityGroups[0].SecurityGroupArn' --output text 2>/dev/null)
simular() { # simular <acción> <recurso> <valor de la etiqueta Equipo> -> allowed | implicitDeny | explicitDeny
  aws_ iam simulate-principal-policy --policy-source-arn "$usuario_arn" --action-names "$1" --resource-arns "$2" \
    --context-entries "ContextKeyName=aws:ResourceTag/Equipo,ContextKeyValues=$3,ContextKeyType=string" \
    --query 'EvaluationResults[0].EvalDecision' --output text 2>/dev/null
}
if [[ -z $usuario_arn || $usuario_arn == None ]]; then
  mal "no existe el usuario $nombre-equipo"
elif [[ -z $sg_nlb || $sg_nlb == None ]]; then
  mal "no se encontró el security group del NLB $nombre-juego: no se pueden simular los permisos"
else
  [[ $(simular ec2:RevokeSecurityGroupIngress "$sg_nlb" "$equipo") == allowed ]] && ok "puede arreglar el SG de su NLB" || mal "no puede modificar el SG de su NLB"
  [[ $(simular ec2:RevokeSecurityGroupIngress "$sg_nlb" "otro-equipo") != allowed ]] && ok "no puede tocar recursos de otro equipo" || mal "puede modificar recursos de otro equipo"
  [[ $(simular ec2:CreateTags "$sg_nlb" "$equipo") != allowed ]] && ok "no puede cambiar etiquetas" || mal "puede cambiar etiquetas (escalaría a otros equipos)"
  [[ $(simular s3:GetObject "arn:aws:s3:::craftech-hackaton-tfstate-$cuenta/equipos/$equipo/terraform.tfstate" "$equipo") != allowed ]] && ok "no lee el estado de Terraform" || mal "puede leer el estado de Terraform"
  perfil_consola=$(aws_ iam get-login-profile --user-name "$nombre-equipo" >/dev/null 2>&1 && echo si || echo no)
  [[ $perfil_consola == si ]] && ok "tiene contraseña de consola" || mal "sin contraseña de consola: make credenciales EQUIPO=$equipo"
fi
grupos=$(aws_ eks describe-access-entry --cluster-name "$nombre" --principal-arn "$usuario_arn" --query 'accessEntry.kubernetesGroups' --output text 2>/dev/null)
[[ $grupos == *mcnet:participantes* ]] && ok "access entry de EKS con el grupo mcnet:participantes" || mal "falta el access entry del equipo en EKS"

echo
[[ $falla == 0 ]] && echo "TODO OK: $equipo listo para jugar." || echo "Hay fallas: revisar arriba."
exit $falla
