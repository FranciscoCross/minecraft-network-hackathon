# Operación de la infra de la hackatón (EKS Auto Mode, un clúster por equipo).
# Uso: make <objetivo> [EQUIPO=<nombre>]
# Antes de tocar AWS (y después de cada cambio): probar, sin credenciales.
# Orden la primera vez: requisitos → identidad → bootstrap → compartido → visibilidad → imagen → cuotas → panel → todos (o plan/apply por equipo).
# Durante el evento: romper / reparar / fallas. Al terminar: destruir-todos.
# Perfil de AWS: PERFIL=..., si no AWS_PROFILE, si no "default". Solo opera en la cuenta de cuenta-aws (comun.sh y
# allowed_account_ids de Terraform cortan con otra).
# SIN_PERFIL=1: las credenciales del entorno, sin perfil (el panel, en CodeBuild).
PERFIL ?= $(if $(SIN_PERFIL),,$(or $(AWS_PROFILE),default))
REGION ?= sa-east-1
AWS    := aws $(if $(PERFIL),--profile $(PERFIL)) --region $(REGION)
TFC    := terraform -chdir=compartido
TFE    := terraform -chdir=equipo
ETIQUETA := $(shell cat imagenes/paper/etiqueta)
ETIQUETA_PROXY := $(shell cat imagenes/proxy/etiqueta)
# Fallas sembradas del equipo: la copia local del registro de S3 (plan y destruir la bajan antes; la mira el shell al
# correr, no make al leer la receta).
FALLAS   = $$(test -f equipo/fallas/$(EQUIPO).tfvars.json && echo -var-file=fallas/$(EQUIPO).tfvars.json)
BAJAR_FALLAS = ./fallas.sh bajar $(EQUIPO)
TF_VAR_perfil_aws = $(PERFIL)
# La región llega también a Terraform (compartido y equipo). El estado queda en us-east-1 (backend.hcl, bootstrap).
TF_VAR_region = $(REGION)
export PERFIL REGION TF_VAR_perfil_aws TF_VAR_region SIN_PERFIL

.PHONY: equipos equipo-alta equipo-baja
.PHONY: help requisitos probar identidad bootstrap externos compartido visibilidad imagen imagen-en-ecr cuotas equipo-init delegacion residuos plan apply kubeconfig verificar simular-spot credenciales destruir todos verificar-todos destruir-todos romper reparar fallas validador panel panel-usuario panel-destruir

help: ## Lista los objetivos (lo que corre "make" sin argumentos)
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | sed 's/:.*## /\t/' | expand -t 18

requisitos: ## Herramientas y versiones que hacen falta en esta máquina
	@for h in terraform aws kubectl helm jq docker dig python3; do \
	  command -v $$h >/dev/null && echo "OK: $$h" || { echo "FALTA: $$h"; exit 1; }; done
	@terraform version -json | jq -e '.terraform_version | split(".") | (.[0]|tonumber) > 1 or (.[1]|tonumber) >= 10' >/dev/null \
	  && echo "OK: Terraform >= 1.10" || { echo "FALTA: Terraform >= 1.10"; exit 1; }
	@aws configure list-profiles | grep -qx '$(PERFIL)' && echo "OK: perfil $(PERFIL)" \
	  || { echo "FALTA: perfil $(PERFIL) en ~/.aws/config"; exit 1; }
	@aws ec2 modify-managed-resource-visibility help >/dev/null 2>&1 && echo "OK: AWS CLI con visibilidad de recursos administrados" \
	  || { echo "FALTA: AWS CLI más nuevo (sin el comando ec2 modify-managed-resource-visibility; lo usa make visibilidad)"; exit 1; }

probar: externos ## Plan de bootstrap, compartido, equipo y el módulo juego con proveedores simulados (sin AWS)
	./probar.sh

identidad: ## Muestra con qué cuenta y rol se está operando; corta si no es la cuenta de la hackatón
	@bash -c 'source ./comun.sh && aws_ sts get-caller-identity --output table && echo "OK: perfil $$perfil, cuenta de la hackatón ($$cuenta_hackaton)"'

bootstrap: identidad ## Bucket del estado y zona DNS del subdominio (una sola vez; no se destruye entre pruebas)
	terraform -chdir=bootstrap init
	terraform -chdir=bootstrap apply -var-file=../compartido/hackaton.auto.tfvars

externos: ## Verifica el mapa del lobby y el addon de skyblock ; los baja si faltan
	../stack/externos/descargar.sh

compartido: identidad externos ## Bucket de artefactos, ECR de las imágenes y presupuesto (busca la zona de bootstrap)
	bash -c 'source ./comun.sh && iniciar compartido compartido/terraform.tfstate'
	$(TFC) apply

delegacion: ## NS del subdominio para cargar en Cloudflare y si la delegación ya funciona (plan y todos la exigen)
	./delegacion.sh

visibilidad: identidad ## Muestra en EC2 los nodos, discos e interfaces de Auto Mode (una vez por cuenta y región)
	$(AWS) ec2 modify-managed-resource-visibility --default-visibility visible
	@test "$$($(AWS) ec2 get-managed-resource-visibility --query Visibility.DefaultVisibility --output text)" = visible \
	  && echo "OK: recursos administrados visibles en $(REGION)" || { echo "FALLA: siguen ocultos"; exit 1; }

imagen: identidad ## Construye las imágenes precargadas de Paper y del proxy y las sube al ECR de compartido
	PERFIL=$(PERFIL) REGION=$(REGION) imagenes/paper/construir.sh --ecr "$$($(TFC) output -raw repositorio_paper)"
	PERFIL=$(PERFIL) REGION=$(REGION) imagenes/proxy/construir.sh --ecr "$$($(TFC) output -raw repositorio_proxy)"

imagen-en-ecr: ## Falla si las etiquetas de imagenes/paper y imagenes/proxy no están en ECR
	@$(AWS) ecr describe-images --repository-name mcnet/paper --image-ids imageTag=$(ETIQUETA) >/dev/null 2>&1 \
	  && echo "OK: mcnet/paper:$(ETIQUETA) está en ECR" \
	  || { echo "FALTA: mcnet/paper:$(ETIQUETA) en ECR. Correr: make imagen"; exit 1; }
	@$(AWS) ecr describe-images --repository-name mcnet/proxy --image-ids imageTag=$(ETIQUETA_PROXY) >/dev/null 2>&1 \
	  && echo "OK: mcnet/proxy:$(ETIQUETA_PROXY) está en ECR" \
	  || { echo "FALTA: mcnet/proxy:$(ETIQUETA_PROXY) en ECR. Correr: make imagen"; exit 1; }

equipo-init: ## Prepara el workspace de un equipo
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	bash -c 'source ./comun.sh && iniciar equipo terraform.tfstate'
	$(TFE) workspace select -or-create $(EQUIPO)

equipos: ## Lista de equipos (en S3; la usan el panel, el validador y todos.sh): activos y dados de baja
	@bash -c 'source ./comun.sh && registro_equipos'

equipo-alta: ## Agrega un equipo a la lista (EQUIPO=<nombre>; al final, o reactiva uno dado de baja en su lugar)
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	@bash -c 'source ./comun.sh && cambiar_equipo alta $(EQUIPO) && registro_equipos'

equipo-baja: ## Da de baja un equipo de la lista (conserva su lugar: los demás no cambian de variante)
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	@bash -c 'source ./comun.sh && cambiar_equipo baja $(EQUIPO) && registro_equipos'

cuotas: ## ¿Entran los equipos de la lista en las cuotas de la cuenta?
	./cuotas.sh

plan: identidad imagen-en-ecr delegacion equipo-init ## Plan de un equipo (EQUIPO=<nombre>), guardado en equipo/planes
	@mkdir -p equipo/planes
	$(BAJAR_FALLAS)
	$(TFE) plan -out=planes/$(EQUIPO).tfplan $(FALLAS)

apply: ## Aplica el plan guardado de un equipo (EQUIPO=<nombre>)
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	$(TFE) workspace select $(EQUIPO)
	$(TFE) apply planes/$(EQUIPO).tfplan

kubeconfig: ## Configura kubectl para el clúster del equipo (contexto mc-<equipo>)
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	$(AWS) eks update-kubeconfig --name mc-$(EQUIPO) --alias mc-$(EQUIPO)

verificar: ## Comprueba un equipo desplegado: nodos, pods, balanceadores, ping Java/Bedrock, mapa, métricas
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	PERFIL=$(PERFIL) REGION=$(REGION) equipo/verificar.sh $(EQUIPO)

simular-spot: ## Ensaya una interrupción de spot y mide la vuelta: EQUIPO=<nombre> [SERVIDOR=survival|proxy|...]
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	PERFIL=$(PERFIL) REGION=$(REGION) equipo/simular-spot.sh $(EQUIPO) $(SERVIDOR)

credenciales: ## Contraseña de consola del equipo (EQUIPO=<nombre> o todos) en Secrets Manager
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre|todos>"; exit 1)
	equipo/credenciales.sh $(EQUIPO)

destruir: identidad equipo-init ## Vacía (nodos y discos de Kubernetes), destruye y busca restos
	$(BAJAR_FALLAS)
	equipo/vaciar.sh $(EQUIPO)
	@# -refresh=false: vaciar ya borró el NLB y el ALB, y leerlos (data.aws_lb) haría fallar el destroy.
	$(TFE) destroy -refresh=false $(FALLAS)
	equipo/restos.sh $(EQUIPO)

# Todos los equipos activos de la lista en paralelo (EQUIPOS="a b" para elegir). SI=1 no pide confirmación.
todos: requisitos identidad imagen-en-ecr delegacion cuotas ## Plan de todos, una confirmación, apply en paralelo y verificar
	./todos.sh desplegar

verificar-todos: ## verificar en todos los equipos activos de la lista
	./todos.sh verificar

panel: identidad ## Panel de la organización: sitio, API, Cognito con MFA, validador y CodeBuild (después de compartido)
	panel/construir.sh
	bash -c 'source ./comun.sh && iniciar panel panel/terraform.tfstate'
	terraform -chdir=panel apply

panel-usuario: ## Organizador nuevo en el panel: EMAIL=<correo> (Cognito le manda una contraseña temporal)
	@test -n "$(EMAIL)" || (echo "Falta EMAIL=<correo>"; exit 1)
	$(AWS) cognito-idp admin-create-user --user-pool-id "$$(terraform -chdir=panel output -raw grupo_usuarios)" \
	  --username "$(EMAIL)" --user-attributes Name=email,Value="$(EMAIL)" Name=email_verified,Value=true \
	  --desired-delivery-mediums EMAIL --query User.UserStatus --output text

panel-destruir: identidad ## Borra el panel (antes que compartido, que tiene sus roles)
	bash -c 'source ./comun.sh && iniciar panel panel/terraform.tfstate'
	terraform -chdir=panel destroy

residuos: identidad ## ¿Queda algo del proyecto en la cuenta? Etiqueta Proyecto=hackaton-minecraft (TODO=1: tampoco compartido, panel ni bootstrap)
	./residuos.sh $(if $(TODO),--todo)

destruir-todos: identidad ## Vacía, destruye y busca restos en todos los equipos (en paralelo)
	./todos.sh destruir

# Fallas (organizadores): make romper EQUIPO=<nombre|todos> FALLA=sg-nlb [VALOR=...]; make fallas para ver el estado.
romper: ## Siembra una falla: EQUIPO=<nombre|todos> FALLA=<falla> [VALOR=...]
	@test -n "$(EQUIPO)" -a -n "$(FALLA)" || (echo "Uso: make romper EQUIPO=<nombre|todos> FALLA=<falla> [VALOR=...]"; ./fallas.sh lista; exit 1)
	./fallas.sh romper $(EQUIPO) $(FALLA) $(VALOR)

reparar: ## FALLA=todo vuelve el equipo a sano con un apply completo
	@test -n "$(EQUIPO)" -a -n "$(FALLA)" || (echo "Uso: make reparar EQUIPO=<nombre|todos> FALLA=<falla|todo>"; exit 1)
	./fallas.sh reparar $(EQUIPO) $(FALLA)

fallas: ## Catálogo y fallas activas por equipo
	@./fallas.sh lista; echo; ./fallas.sh estado

validador: ## Validador y tablero (http://localhost:8090; detalle en /organizacion). Solo lee; dejarlo corriendo durante el evento
	AWS_PROFILE=$(PERFIL) AWS_REGION=$(REGION) python3 validador/validador.py
