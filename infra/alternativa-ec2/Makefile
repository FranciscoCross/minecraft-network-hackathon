# Operación de la infra de la hackatón. Uso: make <objetivo> [EQUIPO=<nombre>]
PERFIL ?= default
REGION ?= us-east-1
TF     := terraform -chdir=hackaton
AWS    := aws --profile $(PERFIL) --region $(REGION)

.PHONY: identidad bootstrap init plan apply desplegar sesion grafana verificar destruir

identidad: ## Muestra con qué cuenta y rol se está operando
	$(AWS) sts get-caller-identity

bootstrap: identidad ## Crea el bucket de estado (una sola vez)
	terraform -chdir=../bootstrap init
	terraform -chdir=../bootstrap apply

init:
	$(TF) init -backend-config=backend.hcl

plan: identidad
	$(TF) plan -out=hackaton.tfplan

apply:
	$(TF) apply hackaton.tfplan

_instancia = $(shell $(TF) output -json equipos | jq -r '."$(EQUIPO)".instancia')

desplegar: ## Vuelve a desplegar el stack de un equipo (aplica fallas B y C, reinicia)
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	$(AWS) ssm send-command --document-name mcnet-deploy \
	  --instance-ids $(_instancia) --query Command.CommandId --output text

sesion: ## Abre una sesión de Session Manager en la instancia del equipo
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	$(AWS) ssm start-session --target $(_instancia)

grafana: ## Reenvía Grafana del equipo a http://localhost:3000
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	$(AWS) ssm start-session --target $(_instancia) \
	  --document-name AWS-StartPortForwardingSession \
	  --parameters '{"portNumber":["3000"],"localPortNumber":["3000"]}'

verificar: ## Ping de protocolo Minecraft contra la entrada pública del equipo
	@test -n "$(EQUIPO)" || (echo "Falta EQUIPO=<nombre>"; exit 1)
	../stack/verificar.sh $$($(TF) output -json equipos | jq -r '."$(EQUIPO)".direccion_juego')

destruir: identidad
	$(TF) destroy
