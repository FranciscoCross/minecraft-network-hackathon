# compartido/

Raíz de Terraform con **lo que comparten todos los equipos**. Se aplica una vez, después de `bootstrap` y
antes de los equipos: `make compartido`. Los equipos leen sus outputs con `terraform_remote_state`.

| Archivo | Qué hace |
| --- | --- |
| `versions.tf` | Versiones, backend S3 (clave `compartido/terraform.tfstate`) y etiquetas comunes |
| `main.tf` | Bucket de artefactos con el mapa del lobby y el addon de skyblock (salen de `../../stack/externos/`, los baja `make externos`; origen y licencia en su `LICENCIAS.md`); repositorios de ECR `mcnet/paper` y `mcnet/proxy` para las imágenes precargadas; los respaldos del survival de cada equipo, en el mismo bucket de artefactos (`respaldos/<equipo>/`); presupuesto de AWS Budgets con avisos al 50, 80 y 100 % (solo con tope y correos). La zona de Route 53 del subdominio la crea `../bootstrap` (no se destruye entre pruebas); acá solo se la busca por nombre (con `dominio`) |
| `hackaton.auto.tfvars` | Configuración que no es secreta, versionada: el subdominio `minecraft.example.com` |
| `terraform.tfvars.ejemplo` | Plantilla de `terraform.tfvars` (no se versiona): `dominio`, `presupuesto_usd`, `avisos_presupuesto` y `organizadores` (ARN que serán admin en todos los clústeres) |
| `.terraform.lock.hcl` | Versiones exactas de los proveedores |
| `tests/` | Pruebas sin AWS del plan ([README](tests/README.md)) |

También crea los dos roles del panel (`mcnet-panel-ejecutor`, de CodeBuild, y `mcnet-panel-validador`, de la Lambda):
existen antes que los clústeres, que les dan admin, y sus permisos los agrega `../panel` (sin el panel no pueden
nada). `organizadores` suma a quien aplica `compartido` y a esos roles: los admins de cada clúster no dependen de
quién aplique después.

Outputs que usan los equipos: `bucket_artefactos`, `bucket_artefactos_arn`, `clave_mapa_lobby`,
`clave_addon_bskyblock`, `zona_id`, `dominio`, `repositorio_paper` y `organizadores`. `zona_ns` son los
servidores de nombres que hay que cargar en el dominio padre para delegar el subdominio (los de la zona de
`bootstrap`; no cambian al recrear `compartido`).
