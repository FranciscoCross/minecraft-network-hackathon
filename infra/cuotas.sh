#!/usr/bin/env bash
# ¿Entran todos los equipos en la cuenta? Compara cuotas de la región con lo que ya se usa más lo que piden
# los equipos de la lista (comun.sh: registro_equipos) que todavía no están desplegados. Sale con 1 si alguna no alcanza.
# Las cuotas por defecto (5 VPC y 5 IP elásticas por región) no alcanzan para más de 4 equipos:
# https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html
# La de spot (5 vCPU por región) no alcanza ni para uno:
# https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-spot-limits.html
# El aumento se pide en Service Quotas y puede tardar días.
set -uo pipefail
# shellcheck source=comun.sh
source "$(dirname "$0")/comun.sh"

# Por equipo: 1 VPC con su internet gateway, 3 IP elásticas, 1 NAT (un solo NAT, zona a), 1 NLB, 1 ALB y unas 16 vCPU (2 nodos de sistema y
# 6 de juego, de 2 vCPU); se reserva margen para el nodo temporal al renovar el proxy y por si Auto Mode elige
# instancias más grandes. IP elásticas: la del NAT y dos del ALB (una por zona), que AWS le asigna sola y aparecen en la
# cuenta como "administradas por el servicio" (ServiceManaged=alb; ensayo del 16/10/2026). No encontramos si cuentan
# en la cuota: se cuentan, para que un despliegue no se corte a la mitad.
# https://docs.aws.amazon.com/boto3/latest/reference/services/ec2/vpcaddress/service_managed.html
VCPU_POR_EQUIPO=${VCPU_POR_EQUIPO:-20}

nuevos=0
for eq in $(equipos); do aws_ eks describe-cluster --name "mc-$eq" >/dev/null 2>&1 || nuevos=$((nuevos + 1)); done
echo "Equipos sin desplegar: $nuevos"

cuota() { # cuota <servicio> <código>: la aplicada a la cuenta, o la de AWS por defecto
  aws_ service-quotas get-service-quota --service-code "$1" --quota-code "$2" --query 'Quota.Value' --output text 2>/dev/null \
    || aws_ service-quotas get-aws-default-service-quota --service-code "$1" --quota-code "$2" --query 'Quota.Value' --output text
}

falla=0
revisar() { # revisar <nombre> <cuota> <en uso> <por equipo>
  local libre=$(( ${2%.*} - $3 )) pide=$(( nuevos * $4 ))
  if (( pide <= libre )); then printf 'OK:    %-34s cuota %5s, en uso %4s, piden %4s\n' "$1" "${2%.*}" "$3" "$pide"
  else printf 'FALTA: %-34s cuota %5s, en uso %4s, piden %4s → pedir %s en Service Quotas\n' "$1" "${2%.*}" "$3" "$pide" "$(( $3 + pide ))"; falla=1; fi
}

# Los nodos de Auto Mode no aparecen en describe-instances si la región los oculta: se contarían de menos.
[[ $(visibilidad) == visible ]] || echo "AVISO: recursos administrados ocultos (make visibilidad): las vCPU en uso pueden estar subestimadas"
vpcs=$(aws_ ec2 describe-vpcs --query 'length(Vpcs)')
igws=$(aws_ ec2 describe-internet-gateways --query 'length(InternetGateways)')
eips=$(aws_ ec2 describe-addresses --query 'length(Addresses)')
nat_a=$(aws_ ec2 describe-nat-gateways --filter "Name=state,Values=pending,available" --query 'length(NatGateways)')
nlbs=$(aws_ elbv2 describe-load-balancers --query "length(LoadBalancers[?Type=='network'])")
albs=$(aws_ elbv2 describe-load-balancers --query "length(LoadBalancers[?Type=='application'])")
# vCPU de instancias estándar (A, C, D, H, I, M, R, T, Z) encendidas, on-demand y spot por separado.
read -r vcpus vcpus_spot < <(aws_ ec2 describe-instances --filters Name=instance-state-name,Values=pending,running \
  --query 'Reservations[].Instances[].[InstanceType, CpuOptions.CoreCount, CpuOptions.ThreadsPerCore, InstanceLifecycle]' --output text \
  | awk '$1 ~ /^[acdhimrtz]/ { if ($4 == "spot") s += $2 * $3; else o += $2 * $3 } END { print o + 0, s + 0 }')

revisar "VPC por región"                      "$(cuota vpc L-F678F1CE)" "$vpcs" 1
# Sube junto con la de VPC (https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html): pedir la de VPC.
revisar "Internet gateways por región"        "$(cuota vpc L-A4707A72)" "$igws" 1
revisar "IP elásticas (NAT y ALB)"            "$(cuota ec2 L-0263D0A3)" "$eips" 3
revisar "NAT gateways por zona (aprox.)"      "$(cuota vpc L-FE5A380F)" "$nat_a" 1
revisar "Network Load Balancers"              "$(cuota elasticloadbalancing L-69A177A2)" "$nlbs" 1
revisar "Application Load Balancers"          "$(cuota elasticloadbalancing L-53DA6B97)" "$albs" 1
revisar "vCPU spot estándar"                  "$(cuota ec2 L-34B43A08)" "$vcpus_spot" "$VCPU_POR_EQUIPO"
# Si no hay capacidad spot, Auto Mode usa on-demand: esa cuota también tiene que alcanzar.
revisar "vCPU on-demand estándar (respaldo)"   "$(cuota ec2 L-1216C47A)" "$vcpus" "$VCPU_POR_EQUIPO"

# CloudShell: consolas abiertas a la vez por región, para toda la cuenta (10 por defecto); todos los
# equipos la comparten. https://docs.aws.amazon.com/cloudshell/latest/userguide/limits.html
# El código de la cuota no está documentado: se busca por nombre. CONSOLAS_POR_EQUIPO es una estimación.
CONSOLAS_POR_EQUIPO=${CONSOLAS_POR_EQUIPO:-2}
total=$(equipos | wc -l)
consulta="Quotas[?contains(QuotaName, 'oncurrent')].Value | [0]"
consolas=$(aws_ service-quotas list-service-quotas --service-code cloudshell --query "$consulta" --output text 2>/dev/null)
[[ $consolas =~ ^[0-9] ]] || consolas=$(aws_ service-quotas list-aws-default-service-quotas --service-code cloudshell --query "$consulta" --output text 2>/dev/null)
if [[ $consolas =~ ^[0-9] ]]; then
  pide=$(( total * CONSOLAS_POR_EQUIPO ))
  if (( pide <= ${consolas%.*} )); then printf 'OK:    %-34s cuota %5s, piden %4s (%s equipos × %s)\n' "CloudShell a la vez en $region" "${consolas%.*}" "$pide" "$total" "$CONSOLAS_POR_EQUIPO"
  else printf 'FALTA: %-34s cuota %5s, piden %4s (%s equipos × %s) → pedir aumento, o abrir CloudShell en otras regiones\n' "CloudShell a la vez en $region" "${consolas%.*}" "$pide" "$total" "$CONSOLAS_POR_EQUIPO"; falla=1; fi
else
  echo "AVISO: no se pudo leer la cuota de CloudShell (10 consolas a la vez por región según la documentación)"
fi
exit $falla
