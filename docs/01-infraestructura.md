# Infra Minecraft a gran escala en AWS · Cliente ficticio de la hackatón

6 de octubre de 2026 · Craftech

La propuesta es una red con proxy Velocity sobre EKS con Agones, detrás de un NLB, con Prometheus y Grafana para el monitoreo; cuesta del orden de USD 5.500 por mes. Para la hackatón, cada equipo recibe una copia reducida en su propio clúster EKS, con fallas en distintas capas que se siembran de a una.

## Contexto y supuestos

El cliente ficticio es una red de servidores de Minecraft Java en AWS, con lobbies, minijuegos y mundos persistentes. Todas las cifras de esta sección son una propuesta para el escenario de la hackatón, no datos de un cliente real.

| Supuesto | Valor propuesto |
| --- | --- |
| Nombre del cliente | Leaf Craft |
| Edición | Minecraft Java (TCP 25565) |
| Jugadores concurrentes en pico | 5.000 |
| Tipos de servidor | Lobby, minijuegos por sesión, survival persistente |
| Servidores backend en pico | ~150 (lobbies + partidas + survival) |
| Región principal | us-east-1, con evaluación de sa-east-1 para LatAm |
| Disponibilidad objetivo | Ningún incidente deja a todos sin entrar; una partida caída afecta solo a sus jugadores |
| Pérdida máxima de datos (RPO) en survival | 1 hora |
| Tiempo máximo de recuperación (RTO) de un survival | 30 minutos |

El problema operativo que se le contrata a Craftech (MSP): el cliente crece, se le caen servidores sin aviso y no sabe si el problema es la red, el proxy, la JVM o la base de datos. Pide visibilidad, escalado automático y runbooks.

## Patrones de referencia en AWS

No hay una arquitectura oficial de AWS para Minecraft, pero hay cinco patrones públicos que combinados cubren una red grande. La propuesta toma el proxy Velocity como entrada, EC2 o EKS para cómputo y el monitoreo con Prometheus que ya existe para Paper.

| Patrón | Cómo funciona | Qué le sirve al cliente | Fuente |
| --- | --- | --- | --- |
| Minecraft bajo demanda en Fargate | Una consulta DNS en Route 53 queda en CloudWatch, dispara una Lambda que sube el servicio ECS de 0 a 1 tarea; el mundo vive en EFS y un watchdog apaga todo tras 10 o 20 minutos sin jugadores | Survival privados con costo casi cero cuando nadie juega; declara unos USD 1,50 por mes para 20 horas de juego | [minecraft-ondemand](https://github.com/doctorray117/minecraft-ondemand) |
| Flota de servidores en Fargate con asignación por API | API Gateway y Lambda asignan jugadores a tareas libres; el estado de cada servidor vive en ElastiCache Redis; un Lambda escalador lanza tareas en lotes | Minijuegos por sesión; el repo declara unos 600 servidores iniciados por minuto (archivado en febrero de 2026) | [aws-samples/fargate-game-servers](https://github.com/aws-samples/fargate-game-servers) |
| Agones + Open Match en EKS | Agones maneja el ciclo de vida de los servidores de juego en Kubernetes; Open Match arma partidas; Global Accelerator da una entrada única multirregión | Escala grande y multirregión con un modelo que el equipo ya conoce (EKS) | [Guía de AWS](https://aws.amazon.com/solutions/guidance/game-server-hosting-using-agones-and-open-match-on-amazon-eks/) |
| Amazon GameLift Servers | Flotas gestionadas en EC2 o contenedores, o Anywhere en hardware propio | Escalado y salud gestionados por AWS, pero exige integrar el servidor con su SDK: poco natural para un servidor Java como Paper | [Opciones de hosting](https://docs.aws.amazon.com/gameliftservers/latest/developerguide/gamelift-intro-flavors.html) |
| Red con proxy Velocity | Un proxy recibe a los jugadores en 25565 y los reparte entre servidores backend (lobby, minijuegos) según la lista `try` o el hostname | Es como funcionan las redes grandes de Minecraft Java: un solo punto de entrada y backends intercambiables | [Velocity](https://docs.papermc.io/velocity/configuration/) |

GameLift queda descartado como base: el resto de los patrones usa la imagen `itzg/minecraft-server` o servidores Paper sin modificar, y eso simplifica tanto la operación real como la hackatón.

## Topología propuesta

![Topología simplificada](img/topologia-simplificada.png)

Versión con íconos de AWS, zonas de disponibilidad y servicios regionales: [arquitectura-aws-minecraft.png](img/arquitectura-aws-minecraft.png) (editable en [SVG](img/arquitectura-aws-minecraft.svg)). Lo que se construyó para cada equipo de la hackatón está en [arquitectura-equipo-eks.png](img/arquitectura-equipo-eks.png).

El jugador resuelve `play.<dominio>` en Route 53, abre TCP 25565 contra el NLB y llega a un proxy Velocity. El proxy autentica la cuenta contra Mojang a través del NAT Gateway y lo manda al lobby; desde ahí salta a minijuegos o survival. Los servidores leen permisos de RDS, se avisan cambios por Redis y los survival copian sus mundos a S3. El monitoreo consulta las métricas de cada servidor sin pasar por el proxy.

## Red y entrada

Los jugadores entran por un solo nombre DNS que apunta a un Network Load Balancer TCP. Detrás hay una capa de proxies Velocity, y los servidores de juego quedan en subredes privadas a las que solo llega el proxy.

**DNS (Route 53).** Zona pública con `play.<dominio>` como alias del NLB. Además, un registro SRV `_minecraft._tcp.<dominio>` con valor `0 5 25565 play.<dominio>`, para que los jugadores escriban solo `<dominio>`: el cliente Java busca el SRV solo en `_minecraft._tcp.<dominio>` ([Minecraft Wiki](https://minecraft.wiki/w/Tutorial:Setting_up_a_Java_Edition_server)) y Route 53 pide prioridad, peso, puerto y destino ([formato SRV](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/ResourceRecordTypes.html)). El SRV también permite mover el puerto público sin que los jugadores cambien nada.

**Network Load Balancer.** Listener TCP 25565 en tres zonas de disponibilidad, con target group de los proxies y health check TCP. El NLB se crea con su propio security group: si se crea sin ninguno, después no se le puede agregar ([security groups del NLB](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html)). Para que el proxy vea la IP real del jugador hay dos caminos: `preserve_client_ip.enabled`, que viene habilitado en targets de tipo instancia y deshabilitado en targets de tipo IP con TCP, o `proxy_protocol_v2.enabled` ([atributos de target group](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html)). En EKS los proxies quedan registrados como targets de tipo IP, así que la opción natural es proxy protocol: Velocity necesita `haproxy-protocol = true` ([config por defecto](https://github.com/PaperMC/Velocity/blob/dev/3.0.0/proxy/src/main/resources/default-velocity.toml)), y si uno de los dos lados no lo tiene, los health checks fallan. El retiro de proxies usa `deregistration_delay` (300 s por defecto) con cierre de conexiones habilitado.

**Proxy Velocity.** Escucha en 25565 y reparte jugadores según la lista `try` (por ejemplo, primero `lobby`) o según el hostname con `forced-hosts` ([configuración](https://docs.papermc.io/velocity/configuration/)). Usa reenvío de jugadores en modo moderno, que firma los datos con un secreto compartido ([forwarding](https://docs.papermc.io/velocity/player-information-forwarding/)); el secreto vive en Secrets Manager. Con `online-mode` activo, el proxy necesita salida a internet para autenticar contra los servidores de Mojang.

**VPC.** Un CIDR /16 (rango a definir) en tres zonas, con cuatro tipos de subred:

| Subred | Qué vive ahí | Salida a internet |
| --- | --- | --- |
| Pública | NLB, NAT Gateway | Directa |
| Privada proxy | Proxies Velocity | NAT (autenticación Mojang) |
| Privada juego | Lobbies, minijuegos, survival | NAT (descarga de plugins y actualizaciones) |
| Privada datos | Base de datos, Redis | Ninguna |

**Security groups.** El proyecto Velocity insiste en que solo el proxy pueda conectarse a los backends ([seguridad](https://docs.papermc.io/velocity/security/)).

| Security group | Entra desde | Puertos |
| --- | --- | --- |
| sg-nlb | Internet (0.0.0.0/0) | TCP 25565 |
| sg-proxy | sg-nlb | TCP 25565 (tráfico y health check) |
| sg-juego | sg-proxy | TCP del juego (25565 o rango dinámico de Agones) |
| sg-juego | sg-monitoreo | TCP 9940 y 8080 (métricas), TCP 25575 (RCON) |
| sg-datos | sg-juego, sg-proxy | Puertos de la base y de Redis |

Referenciar el security group del NLB, en lugar de rangos de IP, deja pasar solo lo que viene por el balanceador y funciona igual con o sin preservación de la IP del cliente. El tráfico que bloquea ese security group se ve en `SecurityGroupBlockedFlowCount_Inbound`.

Las NACL quedan en el valor por defecto (todo permitido) y el control fino lo hacen los security groups. Como las NACL no tienen estado, cualquier regla restrictiva tiene que dejar pasar los puertos efímeros de respuesta.

**Fase 2, multirregión.** AWS Global Accelerator da dos IP anycast estáticas, lleva el tráfico al punto de AWS más cercano y pasa a otra región si falla la principal ([casos de uso](https://docs.aws.amazon.com/global-accelerator/latest/dg/introduction-benefits-of-migrating.html)).

## Cómputo de servidores de juego

La recomendación es un clúster EKS con Karpenter: proxies como Deployment, lobbies y minijuegos como flotas de Agones, y survival como StatefulSet con disco propio. Un servidor de Minecraft usa sobre todo un núcleo ([Minecraft Wiki](https://minecraft.wiki/w/Tutorial:Setting_up_a_Java_Edition_server)), así que importa más la velocidad por núcleo que la cantidad de núcleos: conviene usar familias optimizadas para cómputo de última generación.

| Opción | A favor | En contra | Uso en la propuesta |
| --- | --- | --- | --- |
| EC2 + Auto Scaling Group | Simple, sin Kubernetes, fácil de explicar | Escalar por partida y repartir jugadores queda a cargo de scripts propios | Alternativa para la versión de la hackatón |
| ECS Fargate | Sin nodos que administrar; hay patrones públicos para Minecraft | Cuotas de IP públicas y de tareas por región; escala limitada por la API de ECS ([fargate-game-servers](https://github.com/aws-samples/fargate-game-servers)) | Survival privados bajo demanda |
| EKS + Agones | Ciclo de vida por partida (Ready, Allocated, Shutdown), flotas con autoescalado y protección de sesiones activas ([guía de AWS](https://aws.amazon.com/blogs/gametech/developers-guide-to-operate-game-servers-on-kubernetes-part-2/)) | Más piezas: CRDs, controladores, sidecar de salud | Base recomendada |
| GameLift Servers | Escalado y salud gestionados por AWS | Requiere integrar el SDK de GameLift en el servidor | Descartada |

**Perfiles de servidor.** La imagen `itzg/minecraft-server` arranca con 1 GB de heap por defecto (`MEMORY`) y su documentación recomienda sumar un 25 % al límite del contenedor por la memoria fuera del heap; `USE_AIKAR_FLAGS=true` aplica el ajuste de recolector de basura para servidores con muchos jugadores ([opciones JVM](https://docker-minecraft-server.readthedocs.io/en/latest/configuration/jvm-options/)). La wiki pide al menos 2 GB para 4 a 8 jugadores y 4 GB o más para servidores más grandes.

| Perfil | Tipo | Heap propuesto | Estado |
| --- | --- | --- | --- |
| Proxy Velocity | Deployment, 3 réplicas mínimo | A dimensionar en prueba de carga | Sin estado |
| Lobby | Flota Agones con mínimo fijo | 2 GB | Sin estado, mapa en la imagen |
| Minijuego | Flota Agones con buffer de servidores listos | 2 a 4 GB | Se descarta al terminar la partida |
| Survival | StatefulSet con volumen EBS | 4 GB o más | Persistente |

**Salud y asignación.** Agones marca un servidor como no saludable si no recibe la señal de salud dentro de `periodSeconds` (5 s por defecto) durante `failureThreshold` intentos (3) ([GameServer](https://agones.dev/site/docs/reference/gameserver/)). Como Paper no integra el SDK de Agones, hace falta un sidecar que haga ping al servidor y reporte por él; hay un ejemplo público para Minecraft en GKE con sidecars de salud, backup y DNS ([agones-minecraft](https://github.com/saulmaldonado/agones-minecraft)).

**Autoescalado.** Dos niveles que trabajan juntos:

- **Servidores.** Cada flota de Agones tiene un FleetAutoscaler con política Buffer: `bufferSize` es la cantidad de servidores listos y sin asignar que se mantienen, entre `minReplicas` y `maxReplicas` ([FleetAutoscaler](https://agones.dev/site/docs/getting-started/create-fleetautoscaler/)). Las flotas usan la estrategia Packed, pensada para nubes que escalan: llena primero los nodos que ya tienen partidas y evita que el autoscaler desaloje servidores con jugadores ([scheduling](https://agones.dev/site/docs/advanced/scheduling-and-autoscaling/)).
- **Nodos.** Karpenter con dos NodePools separados por `karpenter.sh/capacity-type`: `on-demand` para proxies y survival, y `spot` para minijuegos y lobbies. Una interrupción de Spot corta esas partidas y Velocity manda al jugador al siguiente servidor de la lista `try`. La consolidación respeta los PodDisruptionBudgets y la anotación `do-not-disrupt` ([NodePools](https://karpenter.sh/docs/concepts/nodepools/)).

**Pieza a resolver.** Velocity declara los backends de forma estática en `velocity.toml`. Para que una partida nueva de Agones se sume sola al proxy hace falta un plugin de descubrimiento o un servicio propio; queda como decisión abierta.

## Datos y persistencia

Solo dos cosas tienen estado: los mundos survival y los datos compartidos de la red (permisos, rangos, economía). Lobbies y minijuegos se reconstruyen desde la imagen.

| Dato | Dónde vive | Respaldo |
| --- | --- | --- |
| Mundos survival | Volumen EBS gp3 por servidor, montado en `/data` | Copias con `itzg/mc-backup` a S3, más snapshots de EBS con Data Lifecycle Manager |
| Mapas de lobby y minijuegos | Dentro de la imagen de contenedor, en ECR | No hace falta: se reconstruyen |
| Permisos y rangos | Amazon RDS (MySQL o PostgreSQL), Multi-AZ | Backups automáticos de RDS |
| Sincronización entre servidores | ElastiCache Redis | Sin respaldo: solo transporta avisos |
| Configuración de plugins y `velocity.toml` | Repositorio Git, desplegado con ArgoCD | Historial de Git |

**Respaldo de mundos.** `itzg/mc-backup` usa RCON para guardar y pausar la escritura durante la copia (`save-off` y `save-on`), soporta tar, rsync, restic y rclone, y se programa con `BACKUP_INTERVAL` o `CRON_SCHEDULE`; `PRUNE_BACKUPS_DAYS` borra copias viejas ([docker-mc-backup](https://github.com/itzg/docker-mc-backup)). Los snapshots de EBS se automatizan con Data Lifecycle Manager, que no tiene costo adicional ([Data Lifecycle Manager](https://docs.aws.amazon.com/ebs/latest/userguide/snapshot-lifecycle.html)).

**Política propuesta.** Copia con `mc-backup` cada hora a S3, retenida 7 días, para cumplir el RPO de 1 hora; snapshot diario de EBS retenido 30 días como segunda línea. Una restauración se prueba al menos una vez por mes, porque un respaldo que nunca se restauró no garantiza el RTO de 30 minutos.

**Datos compartidos.** Si se usa LuckPerms para permisos, todos los servidores tienen que apuntar a la misma base remota; los cambios se avisan entre servidores por un servicio de mensajería, que puede ser SQL o Redis, entre otros ([sincronización](https://github.com/LuckPerms/LuckPerms/wiki/Syncing-data-between-servers/2e93ec9daa72553c135b0a900a06030197238008)). Ese servicio solo transmite avisos, no guarda datos: si Redis cae, los permisos siguen en la base pero tardan en propagarse.

## Observabilidad y monitoreo

La métrica que mejor resume la salud de un servidor de Minecraft son los ticks por segundo (TPS). El juego corre a 20 ticks por segundo, uno cada 50 ms; si un tick tarda más (MSPT por encima de 50), el TPS baja de 20 y el juego se pone lento para todos ([Minecraft Wiki](https://minecraft.wiki/w/Tick)).

El detalle completo (usuarios, latencia por región, chequeos de salud y catálogo de métricas) está en [02-monitoreo.md](02-monitoreo.md).

**Stack propuesto.** Prometheus recolecta métricas del clúster y de cada servidor, Grafana las muestra, Alertmanager avisa y Fluent Bit manda los logs a CloudWatch Logs. Prometheus y Grafana pueden ser gestionados por AWS (Amazon Managed Service for Prometheus y Amazon Managed Grafana) o correr dentro del clúster; queda como decisión abierta según el costo.

| Capa | Qué se mide | De dónde sale |
| --- | --- | --- |
| Entrada | Conexiones activas y nuevas, destinos sanos y no sanos, resets TCP | Métricas del NLB en CloudWatch: `ActiveFlowCount_TCP`, `NewFlowCount_TCP`, `HealthyHostCount`, `UnHealthyHostCount`, `TCP_Target_Reset_Count` ([métricas NLB](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-cloudwatch-metrics.html)) |
| Disponibilidad | Si el servidor responde al ping del protocolo, tiempo de respuesta, jugadores en línea | `itzg/mc-monitor` con `export-for-prometheus` (puerto 8080): `minecraft_status_healthy`, `minecraft_status_response_time_seconds`, `minecraft_status_players_online_count` ([mc-monitor](https://github.com/itzg/mc-monitor)) |
| Dentro del juego | TPS, duración de ticks, chunks cargados, entidades, memoria de la JVM | Plugin `minecraft-prometheus-exporter` en Paper (puerto 9940): `mc_tps`, `mc_tick_duration_*`, `mc_loaded_chunks_total`, `mc_entities_total`, `mc_jvm_memory` ([exporter](https://github.com/sladkoff/minecraft-prometheus-exporter)) |
| Plataforma | CPU, memoria, reinicios de pods, estado de Agones, nodos de Karpenter | kube-state-metrics, node-exporter, métricas de Agones |
| Datos | Conexiones, latencia y CPU de RDS; memoria y desalojos de Redis | CloudWatch |
| Operación manual | Comandos de consola (`list`, `tps`, `save-all`) | RCON en el puerto 25575, habilitado por defecto en la imagen ([comandos](https://docker-minecraft-server.readthedocs.io/en/latest/commands/)) |

**Alertas iniciales (umbrales propuestos, a calibrar).**

| Alerta | Condición | Severidad |
| --- | --- | --- |
| Entrada caída | `HealthyHostCount` del NLB en 0 durante 1 minuto | Crítica |
| Proxy degradado | Menos de 2 proxies sanos | Alta |
| Servidor sin respuesta | `minecraft_status_healthy` en 0 durante 2 minutos | Alta |
| Servidor lento | TPS menor a 18 durante 5 minutos | Media |
| Memoria al límite | Heap de la JVM sobre el 90 % durante 10 minutos | Media |
| Respaldo atrasado | Sin copia nueva en S3 en 2 horas (RPO de 1 hora) | Media |
| Caída de jugadores | Jugadores en línea bajan más del 50 % en 5 minutos | Alta |

Las alertas críticas y altas van a la guardia del MSP; las medias, a un canal de revisión en horario laboral. Cada alerta enlaza a su runbook (sección de seguridad y operación).

**Dashboards.** Uno de red completa (jugadores, conexiones, proxies, servidores por estado), uno por servidor (TPS, MSPT, memoria, chunks, entidades) y uno de plataforma (nodos, pods, costos).

## Seguridad y operación

El único puerto expuesto a internet es el 25565 del NLB; todo lo demás (RCON, métricas, bases) queda en subredes privadas detrás de security groups.

**DDoS.** Shield Standard viene incluido sin costo para ELB, CloudFront y Route 53 y cubre los ataques más comunes de red y transporte. Shield Advanced cuesta USD 3.000 por mes con compromiso de un año, más transferencia ([precios de Shield](https://aws.amazon.com/shield/pricing)). Para el tamaño del cliente alcanza Standard; Advanced se evalúa si aparecen ataques dirigidos.

**Accesos y secretos.**

- Contraseña de RCON y secreto de reenvío de Velocity en Secrets Manager, inyectados al pod; nunca en el repositorio ni en equipos locales.
- Permisos de AWS para los pods con roles de IAM por cuenta de servicio, sin claves de acceso.
- Acceso a nodos por SSM Session Manager, sin SSH abierto.
- RCON solo accesible desde el security group de monitoreo y operación.
- `online-mode` activo en el proxy, para que solo entren cuentas verificadas.

**Runbooks mínimos.**

1. Nadie puede entrar: revisar DNS, NLB, destinos sanos y salida del proxy hacia Mojang.
2. Un servidor no responde: estado del pod en Agones, logs, memoria y reinicio controlado.
3. Servidor lento: TPS y MSPT, entidades y chunks cargados, y luego la causa (granjas, redstone, mobs).
4. Restaurar un mundo survival desde S3 o desde un snapshot de EBS.
5. Rotar la contraseña de RCON y el secreto de Velocity sin cortar partidas.
6. Actualizar Paper o un plugin: primero un servidor canario y después la flota.

## Despliegue e infraestructura como código

Nada se crea a mano: Terraform levanta la base de AWS y ArgoCD despliega todo lo que corre dentro del clúster desde Git. Así, la copia de cada equipo de la hackatón sale del mismo código que la versión grande.

| Capa | Herramienta | Qué incluye |
| --- | --- | --- |
| Base de AWS | Terraform, con estado remoto en S3 | VPC, subredes, NAT, EKS, NLB, RDS, ElastiCache, buckets, roles de IAM, zona de Route 53 |
| Plataforma en el clúster | ArgoCD | Agones, Karpenter, controlador de balanceadores, Prometheus, Grafana, Fluent Bit |
| Servidores de juego | ArgoCD | Flotas de Agones, FleetAutoscalers, Deployment de Velocity, StatefulSets de survival |
| Imágenes | Pipeline de CI que publica en ECR | Imagen base `itzg/minecraft-server` con versión de Paper y plugins fijadas, mapas de lobby y minijuegos |
| Secretos | Secrets Manager | Contraseña de RCON, secreto de Velocity, credenciales de la base; se sincronizan al clúster sin pasar por Git |

**Ambientes.** Un ambiente de staging con la misma topología en pequeño, donde se prueba primero cada versión de Paper o de plugin antes de pasar a producción. Para la hackatón se usa la misma idea en chico: Terraform con módulos de la comunidad levanta todo, también lo que corre dentro del clúster (charts de Helm desde Terraform, sin ArgoCD), una vez por equipo (un workspace por equipo). Ver [`infra/README.md`](../infra/README.md).

## Costos de referencia

El orden de magnitud para el cliente ficticio es de unos USD 5.500 por mes en us-east-1, y el 94 % se va en los nodos donde corren los servidores. Es una estimación con precios on-demand a 730 horas; falta validarla con la [calculadora de AWS](https://calculator.aws/).

Supuesto de dimensionamiento: 150 servidores en pico con unos 3,2 GB cada uno (2,5 GB de heap promedio más 25 % fuera del heap), cuatro servidores por nodo c7i.2xlarge (8 vCPU, 16 GiB) y un promedio de 20 nodos a lo largo del mes (38 en pico).

| Componente | Precio unitario | Cantidad | USD por mes |
| --- | --- | --- | --- |
| Nodos c7i.2xlarge | 0,357 por hora ([Vantage](https://instances.vantage.sh/aws/ec2/c7i.2xlarge)) | 20 promedio | 5.212 |
| Base de datos RDS db.m7g.large | 0,168 por hora ([Vantage](https://instances.vantage.sh/aws/rds/db.m7g.large)) | 1, una sola zona | 123 |
| NAT Gateway | 0,045 por hora + 0,045 por GB ([precios VPC](https://aws.amazon.com/vpc/pricing/)) | 3, uno por zona | 99 + tráfico |
| Clúster EKS | 0,10 por hora ([precios EKS](https://aws.amazon.com/eks/pricing/)) | 1 | 73 |
| ElastiCache cache.t4g.small | 0,032 por hora ([Vantage](https://instances.vantage.sh/aws/elasticache/cache.t4g.small)) | 1 | 23 |
| Network Load Balancer | 0,0225 por hora + 0,006 por NLCU-hora ([precios ELB](https://aws.amazon.com/elasticloadbalancing/pricing/)) | 1 | 16 + NLCU |
| Shield Standard | Incluido ([precios Shield](https://aws.amazon.com/shield/pricing)) | — | 0 |

Quedan afuera: transferencia de datos a internet (puede pesar mucho y depende del ancho de banda por jugador, que hay que medir en la prueba de carga), EBS de los survival, S3 de backups, CloudWatch Logs y el recargo de RDS Multi-AZ. La palanca más grande es el cómputo: los minijuegos no tienen estado y podrían correr en Spot (c7i.2xlarge figura a 0,197 por hora en Spot), mientras que proxies y survival se quedan en on-demand o reservadas.

## Cómo se traduce a la hackatón

Cada equipo recibe una copia reducida de la misma topología (DNS, NLB, proxy, lobby, minijuego, survival, base y monitoreo) con fallas sembradas de a una, y cada falla resuelta es un logro. Todo es más chico, pero el recorrido de una conexión es el mismo que en la versión grande.

El diseño detallado de las fallas, su orden y cómo se valida cada arreglo está en [03-fallas-hackaton.md](03-fallas-hackaton.md).

**Versión por equipo (construida, 2026-10).** Un clúster EKS por equipo en su propia VPC: NLB para Java (TCP 25565) y Bedrock (UDP 19132), ALB para el mapa web, proxy Velocity con dos réplicas, lobby (dos réplicas), minijuego, survival, skyblock y pvp, MariaDB en RDS y Redis en ElastiCache Serverless for Valkey, y Prometheus, Grafana y Loki. El clúster es **EKS Auto Mode**: AWS opera los nodos, los add-ons y el registro en los balanceadores, sin Karpenter ni controlador propios. Cada servidor corre en su propio nodo, que crea Auto Mode. Cada servidor tiene su NodePool: spot (con on-demand si no hay capacidad), salvo survival y skyblock, en on-demand. Costo estimado: ≈ USD 0,90 a 0,93 por hora por equipo más el tráfico, y ≈ USD 10 a 12 para probar todo (detalle en [`infra/README.md`](../infra/README.md#costo)); lo que más pesa es cuántas horas queda encendido. La versión con Docker Compose queda como plan B en `infra/alternativa-ec2/`.

## Preguntas de diseño

Las que quedaron abiertas al diseñar la primera edición; sirven como lista para adaptar el kit.

- [ ] ¿Hay una cuenta de AWS aislada (sandbox) para la hackatón, con presupuesto y límites de servicio? Con las cuotas por defecto entra un solo equipo (IP elásticas); `make cuotas` dice qué pedir.
- [ ] ¿Cuántos equipos y de cuántas personas? Define cuántas copias de la topología hay que levantar y si alcanzan las consolas de CloudShell por región de la cuenta (el límite por defecto es 10 por región; se puede pedir más).
- [x] ~~¿Los participantes acceden por consola de AWS, por SSM o solo por SSH?~~ Por consola de AWS, con un usuario por equipo, y CloudShell para `kubectl` y `aws` (el archivo de acceso de cada equipo, que genera el panel).
- [ ] ¿Cómo ven Grafana los participantes en el navegador? CloudShell no publica puertos; se resolvió exponiéndolo por el ALB del mapa (`grafana.<equipo>.<dominio>`, visor sin contraseña).
- [ ] ¿Se usa Minecraft Java original (requiere cuenta por participante para `online-mode`) o se apaga la autenticación en la hackatón? Si se apaga, la ruta al NAT (ruta-nat) deja de romper la autenticación, pero en EKS sigue cortando las descargas de imágenes y plugins.
- [ ] ¿Prometheus y Grafana gestionados por AWS o dentro del clúster, en la versión grande?
- [ ] ¿Cómo se registran en Velocity los servidores nuevos de Agones (plugin de descubrimiento o servicio propio)?
- [ ] Confirmar RPO de 1 hora y RTO de 30 minutos para survival, y medir ancho de banda por jugador en una prueba de carga.
- [ ] Nombre y dominio del cliente ficticio.

## Fuentes

- [minecraft-ondemand](https://github.com/doctorray117/minecraft-ondemand) · [aws-samples/fargate-game-servers](https://github.com/aws-samples/fargate-game-servers) · [Agones y Open Match en EKS](https://aws.amazon.com/solutions/guidance/game-server-hosting-using-agones-and-open-match-on-amazon-eks/) · [Juegos en Kubernetes, parte 2](https://aws.amazon.com/blogs/gametech/developers-guide-to-operate-game-servers-on-kubernetes-part-2/) · [GameLift Servers](https://docs.aws.amazon.com/gameliftservers/latest/developerguide/gamelift-intro-flavors.html)
- [Velocity: configuración](https://docs.papermc.io/velocity/configuration/) · [forwarding](https://docs.papermc.io/velocity/player-information-forwarding/) · [seguridad](https://docs.papermc.io/velocity/security/) · [velocity.toml por defecto](https://github.com/PaperMC/Velocity/blob/dev/3.0.0/proxy/src/main/resources/default-velocity.toml)
- [Agones GameServer](https://agones.dev/site/docs/reference/gameserver/) · [FleetAutoscaler](https://agones.dev/site/docs/getting-started/create-fleetautoscaler/) · [scheduling y autoescalado](https://agones.dev/site/docs/advanced/scheduling-and-autoscaling/) · [Karpenter NodePools](https://karpenter.sh/docs/concepts/nodepools/) · [agones-minecraft](https://github.com/saulmaldonado/agones-minecraft)
- [itzg: opciones JVM](https://docker-minecraft-server.readthedocs.io/en/latest/configuration/jvm-options/) · [comandos y RCON](https://docker-minecraft-server.readthedocs.io/en/latest/commands/) · [mc-backup](https://github.com/itzg/docker-mc-backup) · [mc-monitor](https://github.com/itzg/mc-monitor) · [minecraft-prometheus-exporter](https://github.com/sladkoff/minecraft-prometheus-exporter) · [LuckPerms: sincronización](https://github.com/LuckPerms/LuckPerms/wiki/Syncing-data-between-servers/2e93ec9daa72553c135b0a900a06030197238008)
- [Minecraft Wiki: servidor Java](https://minecraft.wiki/w/Tutorial:Setting_up_a_Java_Edition_server) · [Minecraft Wiki: tick](https://minecraft.wiki/w/Tick)
- [Route 53: SRV](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/ResourceRecordTypes.html) · [NLB: atributos](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html) · [NLB: security groups](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-security-groups.html) · [NLB: métricas](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-cloudwatch-metrics.html) · [Global Accelerator](https://docs.aws.amazon.com/global-accelerator/latest/dg/introduction-benefits-of-migrating.html) · [Data Lifecycle Manager](https://docs.aws.amazon.com/ebs/latest/userguide/snapshot-lifecycle.html)
- Precios: [EKS](https://aws.amazon.com/eks/pricing/) · [ELB](https://aws.amazon.com/elasticloadbalancing/pricing/) · [VPC](https://aws.amazon.com/vpc/pricing/) · [Shield](https://aws.amazon.com/shield/pricing) · [c7i.2xlarge](https://instances.vantage.sh/aws/ec2/c7i.2xlarge) · [db.m7g.large](https://instances.vantage.sh/aws/rds/db.m7g.large) · [cache.t4g.small](https://instances.vantage.sh/aws/elasticache/cache.t4g.small)
