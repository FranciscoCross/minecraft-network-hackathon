#!/usr/bin/env bash
# Crea el clúster local k3d con la misma forma que EKS: un nodo de sistema y un nodo de juego
# por servidor, con las mismas etiquetas y taints. Kubernetes 1.36, como en EKS.
#
# Para practicar escalado vertical:
# - Los nodos de juego tienen 2 GB disponibles (entra un servidor "chico"), salvo el último, que
#   tiene 4 GB y un taint "grande": solo van ahí los perfiles que lo toleran. En EKS, Auto Mode crea
#   un nodo a medida y esto no hace falta.
# - Los discos de los mundos se pueden mover entre nodos, como EBS: un directorio de la máquina
#   montado en todos los nodos y el provisionador local-path en modo sharedFileSystemPath. Con el
#   local-path normal el disco queda atado a un nodo y el servidor no puede mudarse.
set -euo pipefail
cd "$(dirname "$0")"

nombre=mcnet
chicos=${NODOS_JUEGO:-6}  # uno por réplica de servidor: lobby (2) + minijuego + survival + skyblock + pvp
grande=$chicos            # índice del nodo grande (el último agente)
externos=$(realpath ../../stack/externos)
volumenes=${VOLUMENES:-/tmp/mcnet-k3d/volumenes}

if k3d cluster list -o json | jq -e --arg n "$nombre" '.[] | select(.name == $n)' >/dev/null; then
  echo "El clúster $nombre ya existe"; exit 0
fi
[[ -f "$externos/lobby.zip" && -f "$externos/BSkyBlock.jar" ]] || {
  echo "Faltan los archivos externos: correr stack/externos/descargar.sh" >&2; exit 1; }
mkdir -p "$volumenes"

k3d cluster create "$nombre" \
  --image rancher/k3s:v1.36.4-k3s1 \
  --servers 1 --agents $(( chicos + 1 )) \
  --agents-memory 4g \
  --k3s-arg "--disable=traefik@server:0" \
  --k3s-node-label "mcnet/pool=sistema@server:0" \
  --k3s-node-label "mcnet/pool=juego@agent:*" \
  --k3s-node-label "mcnet/tamano=grande@agent:$grande" \
  --k3s-arg "--node-taint=mcnet/juego=true:NoSchedule@agent:*" \
  --k3s-arg "--node-taint=mcnet/tamano=grande:NoSchedule@agent:$grande" \
  --k3s-arg "--kubelet-arg=system-reserved=memory=2Gi@agent:0-$(( chicos - 1 ))" \
  --volume "$externos:/externos@all" \
  --volume "$volumenes:/var/lib/mcnet-volumenes@all" \
  --port "25565:25565@server:0:proxy" \
  --port "19132:19132/udp@server:0:proxy" \
  --port "8100:8100@server:0:proxy" \
  --port "8804:8804@server:0:proxy" \
  --kubeconfig-switch-context=false \
  --wait

# Puertos publicados: el balanceador de k3d los manda solo a server-0, que es donde corre el
# receptor de los Services LoadBalancer (svclb; los nodos de juego tienen taint). Con UDP es
# obligatorio: nginx no detecta un nodo que no responde y repartiría los datagramas entre todos.
# 8100: mapa del survival; 8804: web de Plan (lobby). En un clúster ya creado, un puerto nuevo se suma con
# k3d cluster edit mcnet --port-add "<puerto>:<puerto>@loadbalancer" (reparte entre todos los nodos: sirve para TCP).
# --kubeconfig-switch-context=false: suma el contexto k3d-mcnet sin cambiar el actual (todo lo de acá lo nombra).

# Volúmenes que no quedan atados a un nodo (la ruta es la misma en todos).
command kubectl --context "k3d-$nombre" -n kube-system patch configmap local-path-config --type merge \
  -p '{"data":{"config.json":"{\"sharedFileSystemPath\":\"/var/lib/mcnet-volumenes\"}"}}'
command kubectl --context "k3d-$nombre" -n kube-system rollout restart deploy/local-path-provisioner
command kubectl --context "k3d-$nombre" -n kube-system rollout status deploy/local-path-provisioner --timeout=120s
# Con volumeType local, Kubernetes exige afinidad de nodo aunque el directorio sea compartido:
# una clase propia con hostPath, y que sea la predeterminada.
command kubectl --context "k3d-$nombre" apply -f - <<'YAML'
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata:
  name: compartido
  annotations:
    storageclass.kubernetes.io/is-default-class: "true"
provisioner: rancher.io/local-path
parameters:
  volumeType: hostPath
volumeBindingMode: WaitForFirstConsumer
reclaimPolicy: Delete
YAML
command kubectl --context "k3d-$nombre" annotate storageclass local-path --overwrite storageclass.kubernetes.io/is-default-class=false

command kubectl --context "k3d-$nombre" get nodes \
  -o custom-columns='NODO:.metadata.name,POOL:.metadata.labels.mcnet/pool,TAMANO:.metadata.labels.mcnet/tamano,DISPONIBLE:.status.allocatable.memory'
