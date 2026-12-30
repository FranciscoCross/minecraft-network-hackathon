# modules/juego/

El juego de un equipo, en el namespace `juego`: lo que ven los jugadores y los servicios que lo sostienen.
Lo común se arma acá; lo propio de cada servidor (plugins, variables, archivos, puertos) está en
`valores/<servidor>.yaml`.

| Archivo | Qué hace |
| --- | --- |
| `main.tf` | Contraseñas generadas (forwarding de Velocity, RCON, base, Redis); base del namespace (secretos, cuenta de servicio, configuración común, PodDisruptionBudget); proxy Velocity con Geyser, LuckPerms, TAB y Maintenance (chart `itzg/minecraft-proxy`); un servidor Paper por entrada de `servidores`, cada uno en su nodo (chart `itzg/minecraft`), con Plan en todos y su web donde se declare el puerto `plan` (el lobby); MariaDB y Redis internos (solo en local; en EKS, RDS y ElastiCache con `base_datos`, `redis` y `secretos_externos`); monitoreo del juego (mc-monitor, PodMonitor, reglas de alerta, dashboard y VPA en modo recomendación); arranque rápido opcional (kube-startup-cpu-boost); fallas B, C y D de la hackatón (`var.fallas`, ver abajo) |
| `variables.tf` | Entradas: servidores y perfiles de tamaño, heap de Java, PROXY protocol, artefactos (S3 o local), dónde corren los pods (incluido si las réplicas del proxy van obligatoriamente en nodos distintos), despertador (mundos que duermen sin jugadores; ver `../../plugins/despertador`), tipo de Service del proxy y del mapa, réplicas del proxy, imágenes precargadas de Paper y del proxy (`imagen_paper`, `imagen_proxy`), respaldos a S3 (`respaldo_s3`), fallas sembradas (`fallas`), arranque rápido, base de datos y Redis internos o externos (con TLS y la CA de la base, en PEM y PKCS12) y sus contraseñas (`secretos_externos`) |
| `outputs.tf` | `namespace`, `servicio_proxy` (Service del proxy) y `servicio_plan` (Service de la web de Plan, para el Ingress de `equipo/mapa.tf`) |
| `versions.tf`, `.terraform.lock.hcl` | Versiones de Terraform y proveedores (helm, random) |
| [`valores/`](valores/README.md) | Un YAML por servidor: lobby, minijuego, survival, skyblock y pvp |
| [`dashboards/`](dashboards/README.md) | Dashboard de Grafana "Red Minecraft" |
| `sonda/` | Sonda de Bedrock para Prometheus (`sonda_bedrock.py`): ping de RakNet a Geyser, con PROXY protocol si Geyser lo espera; corre al lado de mc-monitor |
| [`tests/`](tests/README.md) | Pruebas del módulo sin clúster (`make probar`): plugins, Plan, TAB, rendimiento, fallas, respaldos e imagen del proxy |

La configuración de TAB, HuskHomes, BentoBox y la traducción de Maintenance se leen de `../../../stack/plantillas/`,
la misma que usa el Compose.

**Fallas** (`var.fallas`; catálogo y soluciones en `docs/03-fallas-hackaton.md`, solo organizadores). Todo vacío =
juego sano. Cada falla cambia el release de un servidor o uno propio (`helm_release.falla`, con nombre inocente), así
`fallas.sh` puede sembrar y reparar una sin reaplicar las demás. Los archivos de cada servidor (`archivos` y el
exportador de métricas) van en su propio ConfigMap, dentro del release del servidor (`extraDeploy` del chart), por la
misma razón: reaplicar `juego_base` desharía lo que un equipo arregló. Agregar un mundo: ver "Agregar un mundo"
en [`../../README.md`](../../README.md#agregar-un-mundo).
