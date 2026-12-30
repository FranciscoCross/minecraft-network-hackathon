# Entorno local (k3d). Uso: make -C infra/local <objetivo>
K := kubectl --context k3d-mcnet

.PHONY: cluster imagen apply estado grafana destruir

cluster: ## Crea el clúster k3d (1 nodo de sistema + 6 de juego chicos + 1 grande)
	../../stack/externos/descargar.sh
	./cluster.sh
	../imagenes/paper/construir.sh --k3d

imagen: ## Reconstruye la imagen de Paper y la carga en el clúster
	../imagenes/paper/construir.sh --k3d

apply: ## Despliega monitoreo y juego con los mismos módulos que EKS
	terraform init -input=false
	terraform apply

estado: ## Pods y en qué nodo corre cada uno
	$(K) -n juego get pods -o wide

grafana: ## Grafana en http://localhost:3000
	$(K) -n monitoreo port-forward svc/kube-prometheus-stack-grafana 3000:80

destruir: ## Borra el clúster local entero (los mundos de /tmp/mcnet-k3d quedan: los crearon los nodos como root)
	k3d cluster delete mcnet
	rm -f terraform.tfstate terraform.tfstate.backup
