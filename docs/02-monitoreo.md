# Monitoreo completo de la red Minecraft

6 de octubre de 2026 · Craftech

El monitoreo cubre siete capas, desde sondas en 4 regiones de AWS y usuarios reales por ciudad hasta el TPS de cada servidor y los cambios de red en CloudTrail. Todo llega a CloudWatch o a Prometheus y termina en dos lugares: dashboards en Grafana y alertas a la guardia del MSP.

## Mapa del monitoreo

![Mapa del monitoreo](img/mapa-monitoreo.png)

Las fuentes de AWS van a CloudWatch y las del clúster a Prometheus; los logs se convierten en métricas con filtros. Grafana lee las tres fuentes, y las alertas salen de Alertmanager y de las alarmas de CloudWatch.

## Experiencia del jugador

El proxy Velocity es el mejor punto para medir usuarios: todos los jugadores pasan por él, y su API expone el ping estimado de cada jugador en milisegundos (`Player#getPing`) y el servidor al que está conectado (`getCurrentServer`) ([API de Velocity](https://jd.papermc.io/velocity/3.4.0/com/velocitypowered/api/proxy/Player.html)). Ningún exportador que encontramos publica el ping por jugador agrupado por país o región, así que la propuesta incluye un plugin propio y chico para eso.

| Indicador | Para qué sirve | Cómo se obtiene |
| --- | --- | --- |
| Jugadores en línea en toda la red | Carga real y picos | Plugin de métricas en Velocity (por ejemplo UnifiedMetrics, que soporta Velocity y Prometheus ([UnifiedMetrics](https://github.com/Cubxity/UnifiedMetrics)); verificar que siga mantenido) |
| Jugadores por servidor y por mundo | Reparto entre lobbies y partidas | `mc_players_online_total` del exporter de Paper ([exporter](https://github.com/sladkoff/minecraft-prometheus-exporter)); `minecraft_status_players_online_count` de `mc-monitor` ([mc-monitor](https://github.com/itzg/mc-monitor)) |
| Entradas, salidas y logins por minuto | Detectar caídas masivas de jugadores o picos de entrada | Eventos de login, join y quit de UnifiedMetrics; como respaldo, filtros de métricas sobre los logs del proxy |
| Duración de sesión | Saber si la gente se va antes de lo normal | Diferencia entre join y quit por jugador, calculada desde los logs |
| Jugadores únicos por día | Crecimiento del cliente | `mc_players_total` (online más offline) por servidor, o conteo de cuentas distintas en los logs del proxy |
| Ping por jugador, agrupado por país | Latencia que siente cada jugador dentro del juego | Plugin propio en Velocity: lee `getPing()` y la IP remota, geolocaliza el país y publica un histograma en Prometheus |
| Ocupación de la red | Margen antes del límite | Jugadores en línea contra `show-max-players` del proxy y contra la capacidad de las flotas (`agones_gameserver_player_capacity_total`, si se activa el seguimiento de jugadores) ([métricas de Agones](https://agones.dev/site/docs/guides/metrics/)) |
| Rechazos y expulsiones | Errores que el jugador ve como "no puedo entrar" | Logs de Velocity y de Paper: fallas de autenticación, servidor lleno, conexión rechazada por el backend; los textos exactos se relevan en laboratorio |

Para el ping por país hay que guardar la IP real del jugador, que llega gracias al proxy protocol del NLB. Conviene publicar solo agregados por país y no IP ni nombres de jugador en las métricas.

## Métricas de juego y negocio

"Jugadores totales" se mide de tres formas: conectados ahora (y pico del día), únicos por día o mes, y jugadores que alguna vez entraron a un servidor (`mc_players_total`, en línea más fuera de línea). La mayoría de estas métricas sale de herramientas existentes; las marcadas como propias requieren un plugin nuestro.

**Red y negocio**

| Métrica | Origen |
| --- | --- |
| Jugadores conectados en la red y pico diario | UnifiedMetrics en Velocity ([UnifiedMetrics](https://github.com/Cubxity/UnifiedMetrics)) |
| Logins, entradas y salidas por minuto | Eventos de login, join y quit de UnifiedMetrics |
| Únicos por día y por mes, nuevos contra recurrentes, retención a 1 y 7 días | Logs del proxy procesados fuera de Prometheus |
| Duración de sesión y horas jugadas en total | Logs: diferencia entre join y quit |
| Jugadores por país y por versión del cliente | Propio: la API de Velocity da IP y versión de protocolo ([API](https://jd.papermc.io/velocity/3.4.0/com/velocitypowered/api/proxy/Player.html)) |
| Tráfico por jugador | `BytesOut` del NLB dividido por jugadores conectados; sirve para estimar el costo de transferencia |

**Servidores y modos de juego**

| Métrica | Origen |
| --- | --- |
| Servidores por estado (listos, asignados, no saludables) y por flota | `agones_gameservers_count`, `agones_fleets_replicas_count` ([Agones](https://agones.dev/site/docs/guides/metrics/)) |
| Jugadores por modo (lobby, cada minijuego, survival) | `mc_players_online_total` agrupado por flota |
| Ocupación de cada servidor | Conectados sobre máximo, desde `mc-monitor` ([mc-monitor](https://github.com/itzg/mc-monitor)) |
| Partidas iniciadas por hora y tiempo para conseguir una | `agones_gameserver_allocations_duration_seconds`; su contador da la cantidad de asignaciones |
| Duración de partida y abandonos a mitad de partida | Propio: evento desde el plugin del minijuego |
| Cola de espera, si se suma matchmaking | Propio |

**Dentro del juego (siempre sumado por servidor o por modo)**

| Métrica | Origen |
| --- | --- |
| Muertes, mobs eliminados, muertes en PvP, bloques minados, distancia y tiempo jugado | Estadísticas nativas de Minecraft (`deaths`, `mob_kills`, `player_kills`, `play_time`, `walk_one_cm`) ([estadísticas](https://minecraft.wiki/w/Statistics)), leídas por `mc_player_statistic` y sumadas antes de guardarlas |
| Mensajes de chat por minuto | Evento de chat de UnifiedMetrics; también sirve para moderación |
| Entidades, chunks cargados, aldeanos y tamaño del mundo | `mc_entities_total`, `mc_loaded_chunks_total`, `mc_villagers_total`, `mc_world_size` ([exporter](https://github.com/sladkoff/minecraft-prometheus-exporter)); el tamaño del mundo sirve para dimensionar el disco del survival |
| Memoria, pausas del recolector de basura, threads y CPU de la JVM | Colector de JVM de UnifiedMetrics |

**Cuidado con las métricas por jugador.** `mc_player_statistic` y `mc_player_online` crean una serie por cada jugador que alguna vez entró; el propio proyecto advierte que va contra las buenas prácticas de Prometheus, que puede afectar el rendimiento y que conviene solo en servidores chicos. Con 5.000 jugadores concurrentes, Prometheus guarda solo totales por servidor o por modo, y el detalle por jugador va a logs o a una base de analítica aparte.

## Latencia desde distintas regiones

La latencia se mide en tres capas que se complementan: sondas desde regiones de AWS (qué tan rápido responde la red vista desde afuera), medición de usuarios reales por ciudad y proveedor de internet, y el ping dentro del juego. Las sondas de AWS no reemplazan a las otras dos, porque miden desde centros de datos y no desde la casa del jugador.

| Capa | Qué mide | Desde dónde | Métricas |
| --- | --- | --- | --- |
| Health check TCP de Route 53 | Si el puerto 25565 del NLB acepta conexiones y cuánto tarda la conexión TCP | Al menos 3 de estas regiones: us-east-1, us-west-1, us-west-2, eu-west-1, ap-southeast-1, ap-southeast-2, ap-northeast-1, sa-east-1 ([HealthCheckConfig](https://docs.aws.amazon.com/Route53/latest/APIReference/API_HealthCheckConfig.html)) | `HealthCheckStatus`, `HealthCheckPercentageHealthy` y tiempo de conexión TCP, con dimensión opcional por región; se publican solo en us-east-1 ([métricas](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/monitoring-health-checks.html)) |
| Sonda del protocolo Minecraft | Que el servidor responda al ping de la lista de servidores (no solo que el puerto abra), con tiempo de respuesta y jugadores | `mc-monitor status` como tarea programada en 4 regiones: sa-east-1 (LatAm), us-east-1, eu-west-1 y ap-northeast-1 | `minecraft_status_healthy`, `minecraft_status_response_time_seconds` ([mc-monitor](https://github.com/itzg/mc-monitor)), etiquetadas por región de origen |
| Sonda de DNS | Que `_minecraft._tcp.<dominio>` y `play.<dominio>` resuelvan al destino correcto | `blackbox_exporter` con módulo DNS en las mismas regiones | `probe_success`, `probe_dns_lookup_time_seconds` ([blackbox_exporter](https://github.com/prometheus/blackbox_exporter)) |
| Usuarios reales por ciudad y proveedor | Tiempo de ida y vuelta, y si el tráfico está degradado, por ciudad y ASN | CloudWatch Internet Monitor sobre el NLB, a partir del tráfico real ([soporte de NLB](https://aws.amazon.com/about-aws/whats-new/2023/07/amazon-cloudwatch-internet-monitor-load-balancers/)) | `PerformanceScore`, `AvailabilityScore`, tiempo de ida y vuelta, `BytesIn`, `BytesOut` en `AWS/InternetMonitor` ([métricas](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-IM-view-cw-tools-metrics-dashboard.html)) |
| Ping dentro del juego | Lo que siente el jugador conectado | Plugin propio en Velocity (sección anterior) | Histograma de ping por país |

**Cómo se programan las sondas.** Los canaries de CloudWatch Synthetics corren en todas las regiones comerciales, hasta una vez por minuto, y aceptan scripts propios en Node.js, Python o Java ([Synthetics](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Canaries.html)); es la opción gestionada para correr la sonda de protocolo en cada región. La alternativa es una tarea programada en Fargate por región con la imagen de `mc-monitor`.

**Eventos de internet.** Internet Monitor crea un evento de salud cuando el puntaje de rendimiento o disponibilidad baja del umbral (95 % por defecto) e indica qué ciudades y proveedores están afectados; el evento llega por EventBridge ([conceptos](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-IM-components.html)). Así se distingue "se cayó nuestro servidor" de "tiene problemas un proveedor en una ciudad".

## Endpoints y chequeos de salud

Ninguna pieza de Minecraft expone un endpoint HTTP de salud. El chequeo equivalente es el ping de la lista de servidores, que hace `mc-monitor status`; la imagen `itzg/minecraft-server` lo trae empaquetado como `mc-health` ([healthcheck](https://docker-minecraft-server.readthedocs.io/en/latest/misc/healthcheck/)). En Kubernetes se usa como probe de tipo `exec`, o como `tcpSocket` en el proxy; la probe de arranque evita reinicios mientras el servidor genera el mundo ([probes](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/)).

| Componente | Chequeo | Cómo | Sano si |
| --- | --- | --- | --- |
| DNS | Resolución de `play.<dominio>` y del SRV | Sonda DNS de `blackbox_exporter` desde 4 regiones | Responde y apunta al NLB y al puerto esperado |
| Entrada pública | TCP 25565 del NLB | Health check TCP de Route 53 desde al menos 3 regiones, cada 30 s (o 10 s con costo extra) | `HealthCheckPercentageHealthy` en 100 % |
| NLB hacia proxies | Health check TCP del target group | Configuración del target group | `UnHealthyHostCount` en 0 |
| Proxy Velocity | Puerto abierto y respuesta al ping de lista | Probe `tcpSocket` 25565 en Kubernetes; `mc-monitor status` contra el servicio interno | Responde en menos de 1 s (umbral propuesto) |
| Autenticación | Salida hacia los servidores de sesión de Mojang | Sonda HTTPS desde la subred del proxy | Responde; si falla, nadie con cuenta original puede entrar |
| Servidores Paper | Ping de lista y estado del juego | Probe `exec` con `mc-health`; probe de arranque con margen para generar el mundo | Responde y `mc_tps` mayor o igual a 18 |
| Ciclo de vida en Agones | Estado de cada GameServer | `agones_gameservers_count` por estado ([métricas de Agones](https://agones.dev/site/docs/guides/metrics/)) | Sin servidores en `Unhealthy`; buffer de `Ready` mayor a 0 |
| RCON | Que la consola remota responda | `rcon-cli list` desde el pod de operación | Devuelve la lista de jugadores |
| Base de datos | Conexión y carga | Métricas de RDS más una conexión de prueba desde un pod | Conecta; CPU y conexiones bajo umbral |
| Redis | Respuesta del motor | `PING` desde un pod; métricas de ElastiCache | Responde `PONG`; sin desalojos |
| NAT Gateway | Salida a internet | `ErrorPortAllocation` y `PacketsDropCount` ([métricas NAT](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway-cloudwatch.html)) | Ambas en 0 |
| Respaldos | Antigüedad de la última copia | Job que lee la fecha del último objeto en S3 y la publica como métrica | Menos de 2 horas |

## Catálogo de métricas por capa

Estas son las métricas que se recolectan desde el primer día, con su nombre exacto en la fuente. Las de AWS llegan a CloudWatch; el resto, a Prometheus.

| Capa | Métrica | Fuente | Para qué |
| --- | --- | --- | --- |
| Entrada | `ActiveFlowCount_TCP`, `NewFlowCount_TCP` | NLB ([métricas NLB](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-cloudwatch-metrics.html)) | Conexiones abiertas y nuevas: un proxy de jugadores conectados |
| Entrada | `HealthyHostCount`, `UnHealthyHostCount` | NLB | Proxies disponibles detrás del balanceador |
| Entrada | `TCP_Target_Reset_Count`, `TCP_Client_Reset_Count`, `TCP_ELB_Reset_Count` | NLB | Conexiones cortadas por el proxy, por el jugador o por el balanceador |
| Entrada | `SecurityGroupBlockedFlowCount_Inbound` | NLB ([security groups](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html)) | Tráfico rechazado por el security group del NLB |
| Entrada | `HealthCheckPercentageHealthy`, tiempo de conexión TCP por región | Route 53 ([métricas](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/monitoring-health-checks.html)) | Disponibilidad y latencia vistas desde afuera |
| Internet | `PerformanceScore`, `AvailabilityScore`, tiempo de ida y vuelta | Internet Monitor | Experiencia de red de usuarios reales por ciudad y proveedor |
| Salida | `ActiveConnectionCount`, `ErrorPortAllocation`, `PacketsDropCount` | NAT Gateway ([métricas NAT](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway-cloudwatch.html)) | Autenticación y descargas que fallan por la salida |
| Proxy | Jugadores en línea, logins, ping por país, memoria y GC de la JVM | Plugin de métricas y plugin propio en Velocity | Carga y experiencia en la puerta de entrada |
| Juego | `mc_tps`, `mc_tick_duration_median`, `mc_tick_duration_max` | Exporter de Paper ([exporter](https://github.com/sladkoff/minecraft-prometheus-exporter)) | Si el servidor llega a 20 ticks por segundo y qué tan largos son los peores ticks |
| Juego | `mc_players_online_total`, `mc_loaded_chunks_total`, `mc_entities_total` | Exporter de Paper | Carga del mundo: más chunks y entidades suelen explicar un TPS bajo |
| Juego | `mc_jvm_memory`, `mc_jvm_threads` | Exporter de Paper | Memoria del heap y cantidad de threads |
| Juego | `minecraft_status_healthy`, `minecraft_status_response_time_seconds` | `mc-monitor` ([mc-monitor](https://github.com/itzg/mc-monitor)) | Responde o no, y en cuánto tiempo |
| Orquestación | `agones_gameservers_count`, `agones_fleets_replicas_count` | Agones ([métricas](https://agones.dev/site/docs/guides/metrics/)) | Servidores por estado y réplicas por flota (listas, asignadas, deseadas) |
| Orquestación | `agones_fleet_autoscalers_buffer_size`, `agones_fleet_autoscalers_limited` | Agones | Si el autoescalado llegó a su máximo |
| Orquestación | `agones_gameserver_allocations_duration_seconds` | Agones | Cuánto tarda conseguir una partida nueva |
| Orquestación | `kube_pod_container_status_restarts_total`, `kube_pod_container_status_last_terminated_reason` | kube-state-metrics ([reinicios](https://github.com/kubernetes/kube-state-metrics/issues/2666), [motivo de salida](https://github.com/kubernetes/kube-state-metrics/pull/535)) | Reinicios y salidas por falta de memoria (`OOMKilled`) |
| Nodos | CPU, memoria, red y disco por nodo | node-exporter | Saturación de los nodos EC2 |
| Datos | `CPUUtilization`, `DatabaseConnections`, `FreeStorageSpace`, `FreeableMemory`, `ReadLatency`, `WriteLatency` | RDS ([métricas RDS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-metrics.html)) | Salud de la base de permisos |
| Datos | `EngineCPUUtilization`, `DatabaseMemoryUsagePercentage`, `CurrConnections`, `Evictions` | ElastiCache ([métricas](https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/CacheMetrics.Redis.html)) | Salud del canal de sincronización |
| Respaldos | Antigüedad de la última copia por servidor | Job propio que lee S3 | Cumplimiento del RPO de 1 hora |

**TPS en Paper.** Paper no muestra el aviso clásico de "Can't keep up! Is the server overloaded?" en el log, así que no sirve como señal: hay que medir TPS y duración de ticks con el exporter ([explicación](https://www.gameserverkings.com/knowledge-base/minecraft/error-cant-keep-up/)). Para investigar un servidor lento, Paper trae spark desde la versión 1.21 (`/spark profiler`) ([profiling](https://docs.papermc.io/paper/profiling/)).

## Logs y eventos

Fluent Bit manda los logs de todos los pods a CloudWatch Logs, y los filtros de métricas convierten patrones del log en métricas que se pueden graficar o usar en alarmas ([filtros de métricas](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/MonitoringLogData.html)). Los textos exactos de cada patrón se relevan en el laboratorio con las versiones de Velocity y Paper que se usen.

| Origen | Qué se busca | Se convierte en |
| --- | --- | --- |
| Velocity | Conexiones, desconexiones, fallas de autenticación, backend inalcanzable | Logins por minuto, fallas de login por motivo, sesiones |
| Paper | Errores y excepciones de plugins, expulsiones, guardado del mundo | Errores por servidor y por plugin |
| `mc-backup` | Inicio, fin y errores de cada copia | Copias exitosas y fallidas por servidor |
| Kubernetes | Eventos de pods: reinicios, falta de memoria, probes fallidas | Alertas de estabilidad |
| VPC Flow Logs | Tráfico con `action` en `REJECT`, que indica bloqueo por security group o NACL, con `srcaddr` y `dstport` ([registros](https://docs.aws.amazon.com/vpc/latest/userguide/flow-log-records.html)) | Rechazos por puerto: muestra rápido un security group o una NACL mal configurados |
| CloudTrail | Cambios en security groups, NACL, rutas, target groups y registros DNS | Auditoría de quién cambió qué y cuándo: CloudTrail registra como eventos las acciones de usuarios, roles y servicios ([CloudTrail](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-user-guide.html)) |

VPC Flow Logs y CloudTrail también le sirven al equipo de la hackatón: con ellos se puede encontrar un error sembrado sin adivinar, y el validador puede detectar en qué momento se corrigió.

## Objetivos de servicio y alertas

Los objetivos se miden desde el lado del jugador y no desde los servidores: un servidor con buen TPS no sirve si nadie puede entrar. Todos los valores son propuestas para validar con el cliente.

| Objetivo | Cómo se mide | Meta propuesta |
| --- | --- | --- |
| Disponibilidad de la entrada | Porcentaje de sondas del protocolo Minecraft exitosas, sumando las 4 regiones | 99,9 % mensual (unos 43 minutos de margen de error por mes) |
| Logins exitosos | Logins completados sobre intentos, desde el proxy | 99 % por día |
| Fluidez del juego | Porcentaje del tiempo con TPS mayor o igual a 19, por servidor | 99 % por semana |
| Latencia del jugador | Percentil 95 del ping por país | A fijar después de dos semanas de medición |
| Respaldos | Servidores survival con copia de menos de 2 horas | 100 % |

| Alerta | Condición | Severidad | Destino |
| --- | --- | --- | --- |
| Red inaccesible desde afuera | Sonda de protocolo falla en 2 o más regiones durante 2 minutos | Crítica | Guardia MSP |
| Entrada caída | `HealthyHostCount` del NLB en 0 durante 1 minuto | Crítica | Guardia MSP |
| Logins fallando | Más del 5 % de logins fallidos durante 5 minutos | Crítica | Guardia MSP |
| Problema regional | Sonda falla en una sola región, o evento de salud de Internet Monitor | Alta | Guardia MSP |
| Salida a internet con errores | `ErrorPortAllocation` o `PacketsDropCount` mayores a 0 en el NAT Gateway | Alta | Guardia MSP |
| Servidor no saludable | GameServer en `Unhealthy` o `minecraft_status_healthy` en 0 durante 2 minutos | Alta | Guardia MSP |
| Sin partidas disponibles | Buffer de servidores `Ready` en 0, o autoescalado en su límite | Alta | Guardia MSP |
| Falta de memoria | Contenedor terminado con `OOMKilled` | Media | Canal de revisión |
| Servidor lento | TPS menor a 18 durante 5 minutos | Media | Canal de revisión |
| Respaldo atrasado | Copia de más de 2 horas | Media | Canal de revisión |
| Base o Redis bajo presión | CPU sobre 80 % durante 10 minutos, o desalojos en Redis | Media | Canal de revisión |
| Cambio manual de red | CloudTrail registra un cambio en security groups, NACL o rutas fuera del pipeline de Terraform | Media | Canal de revisión |

## Dashboards

Seis tableros en Grafana, de lo general a lo particular. El primero es el que se proyecta en la guardia.

1. **Estado de la red:** jugadores en línea, logins por minuto, resultado de las sondas por región, puntajes de Internet Monitor, conexiones del NLB y servidores por estado.
2. **Experiencia del jugador:** ping p50 y p95 por país, duración de sesión, fallas de login por motivo y ocupación de la red.
3. **Juego y negocio:** únicos por día y mes, retención, horas jugadas, jugadores por modo, partidas por hora, duración de partida y tráfico por jugador.
4. **Servidor:** TPS, duración de ticks, memoria, chunks, entidades y jugadores, con selector de servidor.
5. **Plataforma:** nodos por tipo de capacidad, reinicios de pods, flotas y autoescalado de Agones, salida por NAT.
6. **Datos y respaldos:** RDS, Redis y antigüedad de la última copia por servidor.

Queda por estimar el costo del propio monitoreo: health checks de Route 53 con medición de latencia, canaries de Synthetics en 4 regiones, Internet Monitor y retención de logs.

## Fuentes

- Jugadores y juego: [Minecraft Wiki: estadísticas](https://minecraft.wiki/w/Statistics) · [API de Velocity](https://jd.papermc.io/velocity/3.4.0/com/velocitypowered/api/proxy/Player.html) · [UnifiedMetrics](https://github.com/Cubxity/UnifiedMetrics) · [minecraft-prometheus-exporter](https://github.com/sladkoff/minecraft-prometheus-exporter) · [mc-monitor](https://github.com/itzg/mc-monitor) · [healthcheck de itzg](https://docker-minecraft-server.readthedocs.io/en/latest/misc/healthcheck/) · [Paper: profiling](https://docs.papermc.io/paper/profiling/) · ["Can't keep up" en Paper](https://www.gameserverkings.com/knowledge-base/minecraft/error-cant-keep-up/)
- Latencia y red: [Route 53: HealthCheckConfig](https://docs.aws.amazon.com/Route53/latest/APIReference/API_HealthCheckConfig.html) · [Route 53: métricas](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/monitoring-health-checks.html) · [Internet Monitor: conceptos](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-IM-components.html) · [Internet Monitor: métricas](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-IM-view-cw-tools-metrics-dashboard.html) · [Internet Monitor con NLB](https://aws.amazon.com/about-aws/whats-new/2023/07/amazon-cloudwatch-internet-monitor-load-balancers/) · [Synthetics](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Canaries.html) · [blackbox_exporter](https://github.com/prometheus/blackbox_exporter)
- Plataforma y AWS: [Agones: métricas](https://agones.dev/site/docs/guides/metrics/) · [Kubernetes: probes](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/) · [kube-state-metrics: reinicios](https://github.com/kubernetes/kube-state-metrics/issues/2666) · [kube-state-metrics: motivo de salida](https://github.com/kubernetes/kube-state-metrics/pull/535) · [NLB: métricas](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-cloudwatch-metrics.html) · [NLB: security groups](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html) · [NAT Gateway: métricas](https://docs.aws.amazon.com/vpc/latest/userguide/vpc-nat-gateway-cloudwatch.html) · [RDS: métricas](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-metrics.html) · [ElastiCache: métricas](https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/CacheMetrics.Redis.html) · [VPC Flow Logs](https://docs.aws.amazon.com/vpc/latest/userguide/flow-log-records.html) · [filtros de métricas](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/MonitoringLogData.html) · [CloudTrail](https://docs.aws.amazon.com/awscloudtrail/latest/userguide/cloudtrail-user-guide.html)
