# equipo/

Raíz de Terraform que levanta **la infraestructura completa de un equipo**: red, balanceadores, DNS, clúster
EKS Auto Mode, juego, monitoreo y el acceso de los participantes. Cada equipo es un **workspace** de esta
carpeta (`terraform workspace` o `TF_WORKSPACE=<equipo>`); el nombre del workspace es el nombre del equipo
y aparece en todos los recursos (`mc-<equipo>-…`). El estado va al bucket de `../bootstrap`, bajo
`equipos/<equipo>/`.

**No hay una carpeta por equipo**: N equipos son N workspaces de esta misma carpeta, cada uno con su estado
y sus recursos. `make todos` los crea y despliega en paralelo (ver
[Desplegar N equipos](../README.md#desplegar-n-equipos)).

No se opera a mano: se usa desde `../Makefile` (`make plan apply EQUIPO=<equipo>`, `make todos`,
`make romper`, …). Ver [`../README.md`](../README.md).

## Archivos de Terraform

| Archivo | Qué crea |
| --- | --- |
| `versions.tf` | Versiones de Terraform y proveedores (aws, helm, random), backend S3 por workspace y etiquetas comunes (`Equipo=<equipo>` en todo lo de AWS) |
| `variables.tf` | Entradas: perfil y región, CIDR de la VPC, versión de Kubernetes, `cidrs_api`, `cidrs_grafana`, `cidrs_admin` (desde dónde se abre Plan; vacío, no se publica), `online_mode`, `servidores` (perfil, disco y réplicas de cada uno) y `fallas` |
| `red.tf` | VPC de dos zonas: subredes públicas (NAT y balanceadores), privadas (nodos y pods, con NACL propia), intra (plano de control) y de datos (RDS y ElastiCache, sin internet), un NAT, Flow Logs y un endpoint de gateway de S3 (las imágenes de ECR no pasan por el NAT). Valida el nombre del equipo |
| `entrada.tf` | Service `juego` de tipo LoadBalancer: Auto Mode crea el NLB `mc-<equipo>-juego` (TCP 25565 Java con PROXY protocol, UDP 19132 Bedrock), su SG (orígenes: falla sg-nlb) y target groups de destino IP |
| `mapa.tf` | IngressClass `web` (con IngressClassParams: nombre, grupo, certificado y etiquetas) e Ingress `mapa`, `grafana` y `plan` (este solo con `cidrs_admin`): Auto Mode crea el ALB `mc-<equipo>-web`; con subdominio, el certificado de ACM |
| `dns.tf` | Registros en la zona de `../compartido`: `play.<equipo>`, `mapa.<equipo>`, `grafana.<equipo>`, `plan.<equipo>` (si se publica) y el SRV `_minecraft._tcp.<equipo>` |
| `eks.tf` | Clúster EKS en Auto Mode (con solo el log de auditoría del plano de control), reglas del SG de los nodos (NLB y ALB hacia los pods), permisos de pods para leer artefactos y para que el respaldo del survival escriba en `respaldos/<equipo>/` del bucket, y lectura del estado de `compartido` |
| `plataforma.tf` | NodeClass `mcnet`, NodePool `sistema` y uno `juego-<servidor>` por servidor (capacidad spot u on-demand, vCPU del perfil y tope de CPU), StorageClass `gp3`, agente de NetworkPolicy de Auto Mode (ConfigMap `amazon-vpc-cni`), add-on `metrics-server` (una réplica) y el monitoreo (`../modules/monitoreo`) |
| `datos.tf` | Base de LuckPerms y Plan en RDS for MariaDB (`db.t4g.small`, contraseña de RDS en Secrets Manager) y canal de TAB y estado de Maintenance en ElastiCache Serverless for Valkey (usuario de ACL con pub/sub y solo las claves `maintenance:*`), cada uno con su SG; los dos solo por TLS. Un Job crea el usuario `mcnet_app` del juego, con permisos solo sobre la base `mcnet` ([detalle](../README.md#base-y-valkey-en-aws)) |
| `juego.tf` | El juego (`../modules/juego`, con la base y Valkey de `datos.tf`, cada servidor en su NodePool, las imágenes precargadas de Paper y del proxy, los respaldos a S3 y las fallas B, C y D) |
| `acceso.tf` | Usuario de IAM del equipo con su política (ver la red, arreglar lo propio), secretos de la contraseña de consola y del admin de Grafana (`mcnet/<equipo>/consola` y `mcnet/<equipo>/grafana`, que muestra el panel), access entries de EKS (organizadores y participantes) y RBAC de lectura |
| `outputs.tf` | Clúster, comando de kubeconfig, direcciones de Java, Bedrock y mapa, cómo abrir Grafana y Plan, dirección de la base y de Valkey, usuario y enlace de consola del equipo |
| `.terraform.lock.hcl` | Versiones exactas de los proveedores (lo mantiene `terraform init`) |

## Scripts

| Script | Para qué |
| --- | --- |
| `credenciales.sh` | Genera la contraseña de consola del usuario del equipo y la guarda en Secrets Manager (`make credenciales`) |
| `verificar.sh` | Comprueba un equipo desplegado: nodos (y réplicas del proxy en nodos distintos), pods, target groups, endpoint de S3, conexión Java y Bedrock, DNS, mapa, Grafana y Plan, Prometheus, RDS y Valkey (conexiones de LuckPerms, suscripciones de TAB y Maintenance, desde un pod efímero y los logs), Plan conectado a la base, permisos de IAM y visibilidad de los nodos (`make verificar`). No cambia nada |
| `vaciar.sh` | Antes de destruir: borra el Service y los Ingress de los balanceadores (y espera a que AWS los borre), cargas, discos y NodePools para que Auto Mode libere instancias y volúmenes (lo llama `make destruir`) |
| `simular-spot.sh` | Ensaya una interrupción de spot en el nodo de un servidor (borra su NodeClaim) y mide cuánto tarda en volver (`make simular-spot`). No usar durante el evento |
| `restos.sh` | Después de destruir: busca recursos del equipo que sigan existiendo y cobrando. Para todo el proyecto, `../residuos.sh` |

## Carpetas

| Carpeta | Qué hay | ¿En git? |
| --- | --- | --- |
| `tests/` | Pruebas sin AWS con proveedores simulados ([README](tests/README.md)) | Sí |
| `certificados/` | Paquete público de CA de RDS de la región, para que LuckPerms verifique el certificado de la base ([AWS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/UsingWithRDS.SSL.html)), y el mismo paquete en PKCS12 sin contraseña para Plan (`generar-p12.sh`) | Sí |
| `fallas/` | Fallas activas de cada equipo (`<equipo>.tfvars.json`); las escribe `../fallas.sh` | No |
| `planes/` | Planes guardados por `make plan`, `make todos` y `fallas.sh` | No |
| `registros/` | Salida de cada equipo cuando se corre en paralelo (`make todos`, `fallas.sh`) | No |
| `.helm/`, `.kube/` | Caché de Helm y kubeconfig propios de cada equipo, para correr varios a la vez sin pisarse | No |
