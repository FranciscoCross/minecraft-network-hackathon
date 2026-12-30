# equipo/tests/

`simulado.tftest.hcl`: `terraform test` con los proveedores de AWS, Helm y random simulados
(`mock_provider`) y el estado de `compartido` reemplazado por valores fijos. No necesita credenciales ni un
clúster. Encuentra errores que `terraform validate` no ve: valores nulos, `count` y `for_each` con claves
desconocidas, argumentos que faltan.

| Prueba | Qué comprueba |
| --- | --- |
| `sano_plan` | El plan del equipo sin fallas, con subdominio |
| `accesos` | Access entries de EKS: los organizadores menos quien aplica (ya es admin), más el usuario de participantes |
| `todas_las_fallas` | El plan con las cinco fallas activas a la vez |
| `fallas_aplicadas` | A2 cambia el origen del SG del NLB; A5 quita solo las reglas de efímeros de la NACL (Bedrock sigue entrando) |
| `sin_dominio` | El plan sin subdominio (sin DNS ni certificado) |
| `auto_mode` | El clúster es EKS Auto Mode y la StorageClass y los NodePools usan las claves de Auto Mode, no las de Karpenter |
| `nodepools_por_servidor` | Un NodePool `juego-<servidor>` por servidor, con nodos de 2 vCPU para el perfil `chico`, survival y skyblock en on-demand y el tope de CPU al doble de lo que usa |
| `costos` | Endpoint de gateway de S3, solo el log de auditoría del plano de control y nodos spot con on-demand de respaldo |
| `etiquetas` | Etiquetas del proyecto en el equipo y en los discos que crea la StorageClass (las buscan `residuos.sh` y `restos.sh`) |
| `grafana` | Con subdominio, Grafana tiene nombre propio en el ALB y la salida `grafana` es su URL |
| `balanceadores_por_manifiesto` | El NLB sale de un Service con la clase de Auto Mode, PROXY protocol, origen de A2, nombre fijo, health check y etiquetas; el ALB tiene nombre fijo |
| `datos_administrados` | MariaDB y Redis van en RDS y ElastiCache (Valkey con TLS), con la CA de RDS de la región en PEM y PKCS12, el usuario de Valkey limitado a pub/sub y a las claves `maintenance:*` y un SG por servicio |
| `plan_sin_publicar` | Sin `cidrs_admin`, Plan no va en el ALB ni en el DNS y la salida `plan` es el port-forward |
| `plan_publicado` | Con `cidrs_admin`, Plan tiene nombre, registro DNS y una regla del ALB por origen hacia `lobby-plan:8804` |
| `plan_nunca_publico` | `cidrs_admin` rechaza `0.0.0.0/0` (Plan no tiene login) |

Se corre con `make probar` desde `infra/`, en una copia temporal con `TF_WORKSPACE=prueba`. Las del módulo `juego`
(lo que arma para cada servidor) están en [`modules/juego/tests`](../../modules/juego/tests/README.md).
