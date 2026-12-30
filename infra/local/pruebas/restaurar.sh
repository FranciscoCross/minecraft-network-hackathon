#!/usr/bin/env bash
# Restaura el mundo de un servidor desde uno de sus backups (sidecar mc-backup, un tar por hora).
# Uso: ./restaurar.sh <servidor>                 lista los backups, del más nuevo al más viejo
#      ./restaurar.sh <servidor> <archivo.tar.gz> restaura ese backup
# Sirve también en EKS: CTX=<contexto del equipo> ./restaurar.sh ... Ahí los respaldos están en S3 (rclone, ver
# infra/README.md, Respaldos del survival): el pod auxiliar los baja con la cuenta de servicio del servidor (Pod
# Identity), que es la única que puede leer ese prefijo del bucket.
#
# El mundo actual no se borra: queda como world.antes-<fecha> en el mismo disco (borrarlo a mano
# cuando el restaurado esté verificado). Solo se restauran las carpetas world*: la configuración
# la regenera la imagen al arrancar.
set -euo pipefail
source "$(dirname "$0")/comun.sh"

s=${1:?uso: $0 <servidor> [archivo.tar.gz]}
archivo=${2:-}
pod=$s-0
imagen=busybox:1.37.0
imagen_aws=amazon/aws-cli:2.37.1  # la misma que el módulo juego (imagen_aws)

# Destino de rclone del respaldo (bucket/prefijo) si los respaldos van a S3; vacío si van al volumen backupdir.
destino=$(k get statefulset "$s" -o json | jq -r --arg c "$s-mc-backup" '
  [.spec.template.spec.containers[] | select(.name == $c) | .env[]? | select(.name == "RCLONE_DEST_DIR") | .value][0] // ""')
region=$(k get nodes -o jsonpath='{.items[0].metadata.labels.topology\.kubernetes\.io/region}')

# Pod auxiliar con el disco del mundo y el de los backups. Corre donde pueda montar el disco del
# mundo (en EKS, la zona de su EBS), por eso va con la ubicación de los nodos de juego.
auxiliar() { # comando de shell [respaldo a bajar de S3]
  k run "restaurar-$s" -i --rm --quiet --restart=Never --image "$imagen" --overrides "$(jq -n \
    --arg s "$s" --arg img "$imagen" --arg cmd "$1" --arg aws "$imagen_aws" --arg region "$region" \
    --arg origen "${2:+s3://$destino/$2}" '{spec: ({
      nodeSelector: {"mcnet/pool": "juego"},
      tolerations: [{operator: "Exists"}],
      containers: [{name: "restaurar", image: $img, command: ["sh", "-ec", $cmd],
        volumeMounts: [{name: "datos", mountPath: "/data"}, {name: "respaldos", mountPath: "/backups"}]}],
      volumes: [{name: "datos", persistentVolumeClaim: {claimName: "datadir-\($s)-0"}},
                (if $origen == "" then {name: "respaldos", persistentVolumeClaim: {claimName: "backupdir-\($s)-0", readOnly: true}}
                 else {name: "respaldos", emptyDir: {}} end)]}
      + (if $origen == "" then {} else {serviceAccountName: $s, initContainers: [{name: "bajar", image: $aws,
          env: [{name: "AWS_REGION", value: $region}], command: ["aws", "s3", "cp", "--only-show-errors", $origen, "/backups/"],
          volumeMounts: [{name: "respaldos", mountPath: "/backups"}]}]} end))}')"
}

# Respaldos en S3: listarlos con la cuenta de servicio del servidor.
listar_s3() {
  k run "respaldos-$s" -i --rm --quiet --restart=Never --image "$imagen_aws" --overrides "$(jq -n \
    --arg s "$s" --arg img "$imagen_aws" --arg region "$region" --arg dest "s3://$destino/" '{spec: {
      serviceAccountName: $s, nodeSelector: {"mcnet/pool": "sistema"},
      containers: [{name: "listar", image: $img, env: [{name: "AWS_REGION", value: $region}],
        command: ["aws", "s3", "ls", $dest]}]}}')" | awk '$4 ~ /\.tar\.gz$/ {print $1" "$2" "$4}' | sort -r | awk '{print $3}'
}

if [[ -z $archivo ]]; then
  if [[ -n $destino ]]; then
    listar_s3
  elif k get pod "$pod" >/dev/null 2>&1; then
    k exec "$pod" -c "$s-mc-backup" -- ls -t /backups | grep '\.tar\.gz$'
  else
    auxiliar 'ls -t /backups | grep "\.tar\.gz$"'
  fi
  exit 0
fi
[[ $archivo =~ ^[A-Za-z0-9._-]+\.tar\.gz$ ]] || { echo "Nombre de backup inválido: $archivo" >&2; exit 1; }

replicas=$(k get statefulset "$s" -o jsonpath='{.spec.replicas}')
t0=$SECONDS
echo "$(date +%H:%M:%S) apago $s (guarda el mundo al recibir SIGTERM)"
k scale statefulset "$s" --replicas=0 >/dev/null
k wait --for=delete "pod/$pod" --timeout=180s >/dev/null 2>&1 || true

echo "$(date +%H:%M:%S) restauro $archivo"
auxiliar "
  test -f /backups/$archivo
  cd /data
  sufijo=antes-\$(date +%Y%m%d-%H%M%S)
  for d in world*; do case \$d in *.antes-*) ;; *) mv \"\$d\" \"\$d.\$sufijo\" ;; esac; done
  mkdir .restaurar
  tar xzf /backups/$archivo -C .restaurar
  for d in .restaurar/world*; do mv \"\$d\" .; done
  rm -r .restaurar
  chown -R 1000:3000 world*
  echo \"mundo anterior guardado como: \$(ls -d world*.\$sufijo | tr '\n' ' ')\"
" "${destino:+$archivo}"

echo "$(date +%H:%M:%S) vuelvo a $replicas réplica(s)"
k scale statefulset "$s" --replicas="$replicas" >/dev/null
k wait --for=condition=Ready "pod/$pod" --timeout=600s >/dev/null 2>&1 || {
  until k get pod "$pod" >/dev/null 2>&1; do sleep 2; done
  k wait --for=condition=Ready "pod/$pod" --timeout=600s >/dev/null
}
echo "$(date +%H:%M:%S) $s listo; sin servidor durante $((SECONDS - t0)) s"
