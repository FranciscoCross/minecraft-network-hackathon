# Infraestructura de la hackatón (EKS Auto Mode)

Un clúster EKS por equipo, **en Auto Mode**. AWS opera los nodos, la red de los pods, CoreDNS, el driver
de EBS, Pod Identity y el registro de pods en los balanceadores: no hay add-ons, Karpenter ni AWS Load
Balancer Controller que instalar ni actualizar ([EKS Auto Mode](https://docs.aws.amazon.com/eks/latest/userguide/automode.html)).
Cada servidor de Minecraft corre en su propio nodo, que Auto Mode crea a la medida de lo que pide el
servidor; agregar un mundo es sumar una entrada y un archivo de valores. Todo sale de módulos de
`terraform-aws-modules` y charts de la comunidad.

![Infraestructura de cada equipo](../docs/img/arquitectura-equipo-eks.png)

Cada carpeta tiene su README con el detalle de sus archivos.

| Carpeta | Qué hay |
| --- | --- |
| [`bootstrap/`](bootstrap/README.md) | Bucket del estado de Terraform y zona DNS del subdominio (una vez por cuenta, con estado local; no se destruye entre pruebas) |
| [`compartido/`](compartido/README.md) | Lo común a todos los equipos: bucket de artefactos, ECR de las imágenes y presupuesto |
| [`equipo/`](equipo/README.md) | Un equipo completo (red, balanceadores, EKS Auto Mode, juego, acceso); un workspace de Terraform por equipo, más los scripts de verificar, vaciar y buscar restos |
| [`modules/`](modules/README.md) | Lo que corre dentro de Kubernetes, igual en EKS y en local: [`juego/`](modules/juego/README.md) (proxy, servidores, base, Redis, dashboard; [`valores/`](modules/juego/valores/README.md) por servidor) y [`monitoreo/`](modules/monitoreo/README.md) |
| [`imagenes/`](imagenes/README.md) | Imágenes de Paper y del proxy con el servidor y los plugins adentro (se bajan con su sha256 y sus licencias): arranque sin red |
| [`local/`](local/README.md) | El mismo juego y monitoreo sobre k3d en la laptop, con [pruebas de resiliencia](local/pruebas/README.md) |
| [`alternativa-ec2/`](alternativa-ec2/README.md) | Plan B: un equipo por instancia EC2 con Docker Compose. No se mantiene |

| Archivo | Para qué |
| --- | --- |
| `Makefile` | Punto de entrada de toda la operación; `make` sin argumentos lista los objetivos |
| `comun.sh` | Funciones de los scripts: perfil y región, lista de equipos, Terraform por equipo en paralelo, confirmación |
| `todos.sh` | Plan, apply, verificación y destrucción de todos los equipos en paralelo (`make todos`, `verificar-todos`, `destruir-todos`) |
| `fallas.sh` | Romper y reparar fallas en uno o todos los equipos (`make romper`, `reparar`, `fallas`) |
| [`validador/`](validador/README.md) | Validador de fallas de la hackatón (`make validador`) y secuencia del juego (`secuencia.py`) |
| [`panel/`](panel/README.md) | Panel de la organización sin servidores: "Levantar los entornos" y "Comenzar el juego", romper y reparar con botones en todos los equipos, el validador en una Lambda y la portada para el proyector (`make panel`) |
| `cuotas.sh` | Compara las cuotas de la cuenta con lo que piden los equipos (`make cuotas`) |
| `residuos.sh` | ¿Queda algo del proyecto en la cuenta? Busca por la etiqueta `Proyecto` y por nombre, incluido IAM (`make residuos`; lo corre `destruir-todos`). Ver [Residuos después de destruir](#residuos-después-de-destruir) |
| `delegacion.sh` | Muestra los NS del subdominio para cargar en Cloudflare y comprueba que la delegación funcione (`make delegacion`; lo exigen `plan` y `todos`) |
| `probar.sh` | Pruebas sin AWS de las tres raíces de Terraform (`make probar`) |
| `backend.hcl` | Bucket y opciones del backend S3 que usan `compartido` y `equipo` |
| `equipos.txt.ejemplo` | Formato de la lista de equipos. La lista vale en S3 (`make equipos`, `make equipo-alta`, el panel); `equipos.txt` local solo si S3 no tiene |

## Qué hay en cada clúster

| Pieza | Herramienta | Versión |
| --- | --- | --- |
| Red (2 zonas, NAT, NACL privada, subredes de datos sin internet, Flow Logs) y endpoint de S3 | `terraform-aws-modules/vpc` (y su submódulo `vpc-endpoints`) | 6.7.3 |
| Clúster EKS 1.36 en Auto Mode (pool integrado `system` solo para crear el rol de los nodos) | `terraform-aws-modules/eks` | 21.26.0 |
| NodeClass `mcnet`, NodePool `sistema` y un NodePool `juego-<servidor>` por servidor (capacidad, tamaño y tope propios) | Auto Mode, con chart `bedag/raw` | — |
| Permisos de pods (lectura de artefactos; respaldos del survival en S3) | `terraform-aws-modules/eks-pod-identity` | 2.9.0 |
| NetworkPolicy: el agente de políticas de red de Auto Mode, encendido con el ConfigMap `amazon-vpc-cni` ([políticas de red en Auto Mode](https://docs.aws.amazon.com/eks/latest/userguide/auto-net-pol.html)) | Auto Mode (`equipo/plataforma.tf`) | — |
| NLB `mc-<equipo>-juego`: TCP 25565 con PROXY protocol v2 y UDP 19132 (Bedrock), su SG y target groups, desde el Service `juego` (tipo LoadBalancer, clase `eks.amazonaws.com/nlb`) | Auto Mode, con chart `bedag/raw` (`equipo/entrada.tf`) | — |
| ALB `mc-<equipo>-web` del mapa y Grafana (HTTPS con subdominio), desde los Ingress `mapa` y `grafana` de un IngressClass con grupo | Auto Mode, con chart `bedag/raw` (`equipo/mapa.tf`) | — |
| Certificado del ALB | `terraform-aws-modules/acm` | 6.3.1 |
| Discos de los mundos (StorageClass `gp3`, `ebs.csi.eks.amazonaws.com`) | Auto Mode | — |
| Monitoreo (Prometheus, Grafana, node-exporter, kube-state-metrics) | `kube-prometheus-stack` | 91.5.1 |
| Logs (Loki un solo proceso; Alloy los lee de la API de Kubernetes) | charts `grafana/loki`, `grafana/alloy` | 7.3.0, 1.12.1 |
| `kubectl top` y uso real para el VPA: metrics-server, una réplica sin PDB en los nodos de sistema (Auto Mode no lo trae) | add-on comunitario de EKS `metrics-server` | v0.9.0-eksbuild.11 |
| Recomendador del VPA (no cambia pods), una réplica sin PDB | chart `vertical-pod-autoscaler` | 0.13.0 |
| Base de datos compartida (LuckPerms y Plan): RDS for MariaDB 12.3.3, `db.t4g.small`, una zona, solo TLS; el juego entra con `mcnet_app` (ver [Base y Valkey en AWS](#base-y-valkey-en-aws)) | `terraform-aws-modules/rds` | 7.2.2 |
| Mensajes entre réplicas del proxy (TAB): ElastiCache Serverless for Valkey 8, solo TLS, usuario limitado a pub/sub | `terraform-aws-modules/elasticache` (submódulo `serverless-cache`) | 1.11.2 |
| En local (k3d), la base y Redis dentro del clúster | charts `groundhog2k/mariadb` (MariaDB 12.3), `groundhog2k/redis` (Redis 8.10) | 4.5.4, 2.4.8 |
| Más CPU solo al arrancar (local; en EKS apagado por defecto) | chart `kube-startup-cpu-boost` | 0.21.1 |
| Proxy Velocity 4.2.0 + Geyser (Bedrock) + LuckPerms, desde la imagen precargada (`imagenes/proxy`) | chart `itzg/minecraft-proxy` | 3.10.0 |
| Servidores Paper 26.2 build 134 (StatefulSet + EBS gp3), desde la imagen precargada (`imagenes/paper`) | chart `itzg/minecraft` | 5.2.0 |
| Manifiestos sueltos (NodePool, ConfigMaps, secretos) | chart `bedag/raw` | 2.0.2 |

El NLB y el ALB los crea Auto Mode a partir de manifiestos (un Service y dos Ingress que aplica Terraform), con sus
SG y target groups; los nodos usan solo el SG del clúster, donde Auto Mode abre el tráfico de los balanceadores
(con un segundo SG etiquetado `kubernetes.io/cluster/<clúster>` no lo abría: prueba del 13/10/2026). Terraform los
lee por nombre para los registros DNS. Ver [Balanceadores por manifiesto](#balanceadores-por-manifiesto).

Lo que cambia con Auto Mode y conviene saber:

- **Nodos ocultos en EC2.** En cuentas nuevas, las instancias, discos e interfaces de red de Auto Mode no
  aparecen en la consola de EC2 ni en los `describe`. `make visibilidad` los muestra (una vez por cuenta y
  región); sin eso los participantes no ven los nodos en EC2 y `restos.sh` y `cuotas.sh` no los cuentan
  ([visibilidad de recursos administrados](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/amazon-ec2-managed-instances.html#managed-resource-visibility-settings)).
- **Sin acceso a los nodos.** No hay SSH ni Session Manager, y AWS elige el sistema operativo: las fallas de
  SO del diseño original no se pueden sembrar en los nodos
  ([instancias administradas](https://docs.aws.amazon.com/eks/latest/userguide/automode-learn-instances.html)).
- **Reemplazo de nodos.** Auto Mode cambia los nodos cuando sale una AMI nueva (más o menos una vez por semana)
  y a los 14 días. Los NodePools bloquean el reemplazo por AMI y la consolidación de nodos con pods, pero no el
  vencimiento: levantar los equipos menos de 14 días antes del evento
  ([disrupción](https://docs.aws.amazon.com/eks/latest/userguide/create-node-pool.html#_disruption)).
- **Etiqueta `Equipo` en nodos y discos.** El NodeClass y la StorageClass la ponen; el rol del clúster tiene
  el permiso extra para etiquetas propias que agrega el módulo (`enable_auto_mode_custom_tags`).
- **Costo.** Auto Mode cobra una tarifa por instancia además de EC2 (ver Costo).

## Servicios de la red

| Servicio | Para qué | Red que agrega | Dónde |
| --- | --- | --- | --- |
| Java (Velocity) | Entrar al juego | TCP 25565, PROXY protocol en el NLB, DNS SRV | proxy |
| Bedrock (Geyser) | Jugadores de celular, tablet y consola | **UDP 19132**; el NLB conserva la IP del cliente; health check por TCP | proxy |
| Mapa web (BlueMap) | Ver el mundo del survival en el navegador | **HTTP/HTTPS** por ALB, certificado ACM, `mapa.<equipo>.<dominio>` | survival, puerto 8100 |
| Permisos (LuckPerms) | Rangos `moderador` y `admin` iguales en toda la red | **MariaDB** TCP 3306 desde el proxy y cada servidor, por TLS verificando la CA de RDS, con el usuario `mcnet_app`; SG `mc-<equipo>-mariadb` | RDS (`equipo/datos.tf`); en local, `mariadb` |
| Lista de jugadores de la red (TAB) y mantenimiento (Maintenance) | Ver a todos los jugadores, en qué servidor están y su rango; que las dos réplicas del proxy compartan el estado de mantenimiento | **Valkey** (Redis) TCP 6379 desde cada réplica del proxy, por TLS, con usuario y contraseña; SG `mc-<equipo>-valkey` | ElastiCache Serverless (`equipo/datos.tf`); en local, `redis` |
| Estadísticas (Plan) | Jugadores, sesiones, TPS y rendimiento de cada servidor, en el navegador | **HTTPS** por el ALB, `plan.<equipo>.<dominio>`, solo desde `cidrs_admin`; **MariaDB** desde cada servidor, por TLS | todos los Paper; web en el lobby, puerto 8804 |
| Logs (Loki) | Diagnosticar sin entrar a cada pod | Alloy → Loki por HTTP 3100 | monitoreo; dashboard → "Servicios y logs" |

## Herramientas dentro del juego

Plugins de los servidores en la imagen precargada (`infra/imagenes/paper`); TAB va en el proxy. Los permisos de `moderador` se dan en `valores/lobby.yaml`;
`admin` los hereda.

| Herramienta | Para qué | Comandos | Dónde |
| --- | --- | --- | --- |
| CoreProtect CE 24.1 | Ver quién rompió o puso cada bloque y deshacerlo | `/co inspect` (clic en un bloque), `/co rollback u:<jugador> t:1h r:20`, `/co restore ...` | survival, skyblock (SQLite en el disco del servidor) |
| Chunky 1.5.3 | Precarga del mundo dentro del borde de 1000 × 1000: explorar no genera terreno | Corre solo al arrancar (~4 min la primera vez, ~35 s después) | survival |
| TAB 6.2.0 + VelocityScoreboardAPI 2.1.1 | Lista de jugadores de toda la red: encabezado, servidor actual, jugadores, ping, rango (orden y prefijo) y en qué servidor está cada uno (`Ana [survival]`; las réplicas del lobby se ven como `lobby`) | — (`stack/plantillas/tab`) | proxy, con Redis entre réplicas |
| spark (incluido en Paper) | Perfilar lag: qué consume cada tick | `/spark tps`, `/spark health`, `/spark profiler start` / `stop` | todos |
| Maintenance 5.1.0 | Cerrar la red o un servidor: mensaje propio en la lista de servidores, expulsa a los que están (los de un servidor van al lobby), temporizador y lista blanca | `/maintenance on` / `off`, `/maintenance on <servidor>`, `/maintenance endtimer 10m`, `/maintenance add <jugador>` | proxy (estado en Valkey) |
| Plan 5.8 | Estadísticas en el navegador (ver [Administración](#administración-plan-y-maintenance)) | `/plan` (enlaces), web | todos los Paper; web en el lobby |
| HuskHomes 4.11 | Comandos para jugadores (ver [Comandos para jugadores](#comandos-para-jugadores-huskhomes)) | `/spawn`, `/sethome`, `/home`, `/tpa`, `/back`, `/rtp`, `/warp`; admin: `/setspawn`, `/setwarp`, `/tp` | survival (SQLite en el disco del servidor) |

`/spark profiler stop` sube el resultado a `spark.lucko.me` para verlo en el navegador: sale del clúster y el
enlace lo puede abrir cualquiera que lo tenga.

## Administración (Plan y Maintenance)

Para quienes organizan, además de Grafana (elegidos el 13/10/2026 entre las opciones de código abierto; los paneles que
administran servidores con Docker, como Pterodactyl o Pelican, no encajan con Kubernetes).

- **Rango `admin`.** Los comandos de los dos plugins los tiene `admin` (`*` en LuckPerms, en toda la red). Darlo a una
  persona: `kubectl -n juego exec lobby-0 -- rcon-cli lp user <nick> parent add admin`.
- **Maintenance** ([Hangar](https://hangar.papermc.io/kennytv/Maintenance), GPL-3.0) va en el proxy. Con la red en
  mantenimiento, la lista de servidores muestra "Red en mantenimiento" y solo entra la lista blanca; con un servidor
  (`/maintenance on survival`), los que estaban vuelven al lobby. Las dos réplicas comparten el estado por Valkey
  (claves `maintenance:*`), que también sobrevive a sus reinicios. El `config.yml` que trae la 5.1.0 dice
  `redis.enables`, pero el código lee `redis.enabled`: el del módulo usa la clave correcta.
- **Plan** ([Modrinth](https://modrinth.com/plugin/plan), LGPL-3.0) va en todos los Paper, con la base compartida
  (tablas `plan_*` en `mcnet`). Su web corre en el lobby, que nunca duerme, puerto 8804: la raíz lleva a la página de
  ese servidor; las demás están en `/server/<servidor>` y los jugadores de toda la red en `/players`.
  - **Sin login.** Plan exige HTTPS para el login y el TLS termina en el ALB, así que la web no pide contraseña: la
    protege la regla del ALB, que solo deja entrar desde `cidrs_admin` (la IP de la organización y de quienes
    organizan). Vacío, que es el valor por defecto, no se publica: `kubectl -n juego port-forward svc/lobby-plan
    8804` y `http://localhost:8804`. `0.0.0.0/0` no se acepta.
  - **No va en el proxy.** Plan identifica a cada proxy con un archivo local (`ServerInfoFile.yml`); el proxy no
    tiene disco, así que cada reinicio registraría un proxy nuevo, y dos réplicas con el mismo archivo pisan sus
    datos (Plan avisa: *"two servers are storing data as …"*). Sin él no hay página de red (jugadores en línea
    sumados) ni direcciones de entrada; cada servidor tiene la suya.
  - **Base.** Usa MySQL Connector/J 9.7.0, que baja de Maven Central el primer arranque de cada disco (queda en
    `plugins/Plan/libraries`). Con RDS verifica certificado y nombre como LuckPerms, con la CA en PKCS12 (ver
    [Base y Valkey en AWS](#base-y-valkey-en-aws)).
  - **Configuración por variables de entorno** (`PLAN_DATABASE_TYPE`, `PLAN_SERVER_SERVERNAME`, ...): Plan las lee
    antes que su `config.yml` ([ConfigNode](https://github.com/plan-player-analytics/Plan/blob/5.8.3638/Plan/common/src/main/java/com/djrapitops/plan/settings/config/ConfigNode.java#L202-L208)),
    así que el archivo del disco muestra los valores por defecto (SQLite, "Plan") y no son los que valen. La
    contraseña sale del secreto y no pasa por el disco. Un `config.yml` armado con `yamlencode` no sirve: el lector
    de Plan no entiende las claves entre comillas, las ignora y arranca con SQLite en cada servidor.
  - **Sin geolocalización** (pide aceptar el EULA de MaxMind y bajar su base) **ni avisos de versiones nuevas**.
- **Probado el 13/10/2026 en Docker**, con las configuraciones que genera Terraform: Plan contra MariaDB 12.3 con
  `require_secure_transport` (TLS 1.3; con un nombre que no está en el certificado, rechaza la conexión), su web sin
  login y las tablas en la base; Maintenance con dos proxies sobre Valkey con la misma ACL que en AWS (global, por
  servidor y después de reiniciar un proxy). Falta probarlo en EKS (RDS, ElastiCache y el Ingress `plan`).
  Corrección del 14/10/2026: esa prueba de Plan no usó el `config.yml` que generaba Terraform. En k3d, con el
  módulo, Plan quedó en SQLite en cada servidor (la web solo veía el lobby); se pasó a variables de entorno.
- **Probado el 14/10/2026 en k3d** (`infra/local`, con el módulo, dos réplicas del proxy y bots por cada una):
  Plan con los 6 servidores creando las tablas a la vez (cada uno registrado con su nombre, sesiones de survival
  y skyblock en su página, los jugadores de toda la red en `/players`); Maintenance de un servidor (los que estaban
  vuelven al lobby) y de toda la red (expulsa, y rechaza a quien entra por la otra réplica).

## Comandos para jugadores (HuskHomes)

Elegidos el 14/10/2026. [HuskHomes](https://modrinth.com/plugin/huskhomes) (Apache-2.0) va solo en survival: en
lobby, PvP y parkour, `/tpa` y `/spawn` romperían el juego (salir de la arena, saltarse el recorrido), y skyblock ya
tiene los suyos (`/is go`, `/is sethome`). La bienvenida de cada servidor los lista.

| Quién | Comandos |
| --- | --- |
| Jugadores (sin configurar permisos) | `/spawn`; `/sethome <nombre>`, `/home <nombre>`, `/homes`, `/delhome <nombre>` (hasta 3 casas); `/tpa <jugador>`, `/tpahere <jugador>`, `/tpaccept`, `/tpdeny`; `/back` (lugar anterior, o donde murió: al morir aparece un botón); `/rtp` (entre 50 y 450 bloques del spawn, nunca fuera del borde, cada 60 s); `/warp` |
| `moderador` | Además, `/tp` y `/tphere` (los da `valores/lobby.yaml`: en survival, `/tp` es el de HuskHomes y no el de Minecraft) |
| `admin` (`*`) | Además, `/setspawn`, `/setwarp <nombre>`, `/delwarp` |

- **El spawn lo fija la organización**, una vez por equipo: con rango `admin`, pararse en el lugar y `/setspawn`.
  Hasta entonces, `/spawn` responde que alguien de la organización tiene que fijarlo (`make verificar` avisa *"falta
  /setspawn"*). Queda en `plugins/HuskHomes/spawn.yml`, en el disco del survival: sobrevive a que se recree el pod y a
  que el despertador lo duerma, y entra en el respaldo. Por eso el módulo no monta un `spawn.yml`. `/rtp` mide
  desde ese spawn (sin spawn, desde el centro) y descarta los lugares fuera del borde
  ([HuskHomes](https://github.com/WiIIiam278/HuskHomes/blob/4.11/bukkit/src/main/java/net/william278/huskhomes/util/BukkitSavePositionProvider.java)).
- **Mensajes en español corregidos**: `stack/plantillas/huskhomes/messages-es-es.yml` es la traducción del plugin
  con errores arreglados ("Segudos", mensajes en inglés, un `%4%` que se mostraba tal cual) y en español neutro. Va
  el archivo entero: con uno parcial, los mensajes que faltan no se muestran (probado). Al actualizar el plugin,
  comparar sus claves con las de la versión nueva. La configuración (`config.yml`, al lado) tiene solo lo que cambia.
- **Jugadores de Bedrock**: los botones del chat (aceptar un `/tpa`, volver después de morir) no funcionan; escriben
  `/tpaccept` o `/back`.
- **Descartados**: EssentialsX 2.22.0 (declara soporte para 26.1.2, no 26.2: al arrancar avisa *"unsupported server
  version"*; además, sin permisos los jugadores no tienen ningún comando, y reemplaza `/msg` y otros de Minecraft);
  GriefPrevention (reclamos de terreno: pide pala de oro, mensajes en inglés y más bloques iniciales; CoreProtect ya
  deshace destrozos); `/glist` de Velocity para todos, porque cuenta solo los jugadores de la réplica del proxy en la
  que está quien lo usa ([GlistCommand](https://github.com/PaperMC/Velocity/blob/dev/3.0.0/proxy/src/main/java/com/velocitypowered/proxy/command/builtin/GlistCommand.java)):
  con dos réplicas, la mitad de la red. En su lugar, la lista de TAB muestra el servidor de cada jugador.
- **Probado el 14/10/2026 en Docker** con la imagen precargada, los valores que genera el módulo y dos bots
  (mineflayer; ViaBackwards solo para la prueba, porque llegan hasta 26.1): los comandos de la tabla (salvo
  `/tphere` y `/delwarp`), los permisos de cada rango, el spawn, las casas y los warps después de recrear el
  contenedor sobre el mismo disco, y la bienvenida de survival y skyblock. TAB, con dos proxies sobre Valkey: cada
  bot ve al otro con su servidor, también después de que uno cambia de servidor. `/is spawn` responde *"There is no
  spawn in this gamemode"* (hace falta una isla de spawn, `/bsbadmin setspawn`): no va en la bienvenida.
- **Probado el 14/10/2026 en k3d**, por la red real (bots por cada réplica del proxy, con ViaProxy delante): lo
  mismo que en Docker, el spawn después de recrear el pod del survival dos veces, `/rtp` con el spawn en (441, 441)
  (cuatro saltos, todos dentro del borde) y TAB con las réplicas del lobby como `lobby`. Falta probarlo en EKS.

## Rendimiento

Elegido el 14/10/2026 para aguantar más jugadores con los mismos nodos. Antes, todos los servidores usaban los
valores por defecto de Paper y Velocity. Los ajustes de Paper salen de la
[guía de optimización de Paper](https://paper-chan.moe/paper-optimization/) (de la comunidad) y se cargan por servidor
en `modules/juego/valores/` (ver su [README](modules/juego/valores/README.md#ajustes)).

| Servidor | Visión / simulación (antes 10 / 10) | `max-players` (antes 20) | Además |
| --- | --- | --- | --- |
| lobby | 6 / 4 | 60 por réplica | — |
| survival | 7 / 5 | 100 | Monstruos aparecen hasta 4 chunks del jugador y se borran a 64 bloques en horizontal; redstone `ALTERNATE_CURRENT`; explosiones optimizadas; pasto y spawners cada 4 y 2 ticks. BlueMap: render en pausa con jugadores, solo el mapa del mundo |
| skyblock | 6 / 5 | 100 | Lo mismo que survival, sin BlueMap |
| pvp, minijuego | 6 / 4 | 100 | — |
| todos | | | Sin entrar a chunks que no terminaron de cargar (`prevent-moving-into-unloaded-chunks`) |

- **Entrada a la red**: Velocity aceptaba una entrada cada 3 s por IP (`login-ratelimit`,
  [docs](https://docs.papermc.io/velocity/configuration)), y en una oficina todos salen por la misma IP pública. Con
  25 bots desde una IP, 8 quedaron afuera; ahora es `0` y entraron 40 de 40, uno cada 0,3 s. Con `max-players` en 20,
  el lobby recibía 20 por réplica (Velocity pasa a la siguiente solo si la primera está llena) y el survival, 20.
- **Proxy**: 1 GB de heap en un contenedor de 2 GiB (`proxy_memoria`; Velocity pide ~512 MB por cada 500 jugadores
  más ~1 GB de margen, y que el heap sea la mitad del contenedor) y los flags de JVM que recomienda
  ([tuning](https://docs.papermc.io/velocity/tuning)). En local, 640 MB en 1280 MiB.
- **Perfil `chico` en EKS**: 2,5 GiB (heap al 65 %) en lugar de 3 GiB, para que el servidor y el respaldo entren en
  un `c7i.large` (4 GiB): con 3 GiB, Auto Mode elegía `m7i.large` (8 GiB). Precios del 14/10/2026 en sa-east-1
  (Price List API): on-demand 0,1376 contra 0,1607 USD/h, spot ~0,029 contra ~0,030, y la tarifa de Auto Mode
  0,0165 contra 0,0193; ≈ US$ 0,07/h menos por equipo. Que entre sale de la fórmula de EKS (255 MiB + 11 MiB por
  pod; [AWS](https://docs.aws.amazon.com/batch/latest/userguide/memory-cpu-batch-eks.md)), no confirmada para Auto
  Mode: `make verificar` muestra el tipo de cada nodo.
- **Archivos en un disco nuevo**: los ajustes se aplican como parches en cada arranque, y la imagen saltea el parche
  si el archivo no existe. Por eso la imagen (`26.2-134-1`) trae `bukkit.yml` y `spigot.yml` por defecto (ver
  [imagen de Paper](imagenes/paper/README.md)). Probado borrando el disco del skyblock: el primer arranque ya tiene los
  ajustes.
- **BlueMap**: en un disco creado antes del 14/10/2026, borrar `plugins/BlueMap/maps/world_the_nether.conf` y
  `world_the_end.conf` (BlueMap genera los mapas solo si la carpeta no existe).

Medido en k3d con bots (mineflayer por cada réplica del proxy, 18 por servidor, 3 a 4 minutos; un núcleo por
servidor). La laptop se compartía con otros programas, así que cuentan las diferencias grandes y las comparaciones
corridas una detrás de otra:

| Servidor | Antes | Después |
| --- | --- | --- |
| survival (caminando, una detrás de otra) | tick 29-46 ms, CPU 1 núcleo frenado ~100 % | tick 7-8 ms, CPU 0,3-0,5 |
| survival (otra corrida) | 1240 chunks, 471 entidades, pico al entrar 361 ms | 788 chunks, 368 entidades, 216 ms |
| lobby (una detrás de otra) | tick 9-33 ms, CPU 0,52, 1057 chunks | tick 5-7 ms, CPU 0,34, 596 chunks, 114 MiB menos |
| pvp | 676 chunks, 1134 MiB | 332 chunks, 1020 MiB |
| skyblock (creando 18 islas) | llegaron 7, 9 desconectados por timeout | llegaron 18; ticks de hasta 5 s mientras crea islas |
| minijuego (una detrás de otra) | un tick de 30 s | ticks de hasta 1,4 s |

- **Sin cambiar**: la compresión entre proxy y servidores. Sin ella (`network-compression-threshold=-1`), la CPU
  del lobby bajó de 0,34 a 0,32 y la de los proxies de 0,066 a 0,060, dentro del ruido; en EKS, además, el tráfico
  entre zonas se cobra por GB.
- **Lo más pesado por jugador**: crear islas (skyblock) y recorridos (parkour: Infinite Parkour genera uno por jugador,
  separados 10.000 bloques, `border-size`). Con muchos jugadores que entran juntos, conviene el perfil `mediano`.
- **Los bots caminan, no construyen ni pelean**: con jugadores reales la carga es mayor. Falta medirlo en EKS.

## Cuenta y bucket de estado

**Regiones.** Los equipos y `compartido` (artefactos, ECR, presupuesto) corren en **sa-east-1 (São Paulo)** desde el
14/10/2026, por cercanía con los participantes (`REGION` del Makefile, `region` de cada raíz). El bucket del estado sigue en
**us-east-1**: se creó antes del cambio, su nombre es único en todo S3 y solo guarda el estado (`backend.hcl`,
`region_estado` de `equipo`). Route 53, IAM y Budgets son globales. Volver a us-east-1 es `REGION=us-east-1` (la CA de
RDS de esa región también está en `equipo/certificados/`).

`bootstrap` crea el bucket `craftech-hackaton-tfstate-<ID de la cuenta>`. `compartido` y `equipo` usan el mismo
nombre: `backend.hcl` no admite variables, así que el bucket se arma con la cuenta del perfil al hacer `init`
(`iniciar` en `comun.sh`, que llaman `make compartido`, `make equipo-init` y `make todos`).

**Perfil y candado de cuenta.** El perfil de AWS sale de `PERFIL`, si no de `AWS_PROFILE`, si no es `default`
(`export AWS_PROFILE=<perfil-aws>` alcanza). La cuenta de la hackatón está en `cuenta-aws`: **reemplazar
`<ID_CUENTA_AWS>` por el ID de la cuenta propia** antes de empezar (sin eso, los scripts no arrancan). Si el
perfil apunta a otra, `comun.sh` corta antes de cualquier script y Terraform se niega a planificar
(`allowed_account_ids`), porque en `~/.aws/config` conviven perfiles de clientes. `make identidad` muestra la
cuenta y lo confirma. Si la sesión venció: `aws sso login --profile <perfil-aws>`.

## Requisitos

Terraform >= 1.10, AWS CLI v2 con el comando `ec2 modify-managed-resource-visibility` (el 2.31 todavía no lo trae), `helm`, `kubectl`, `jq`, `docker`, `dig` y `python3`, y un perfil
de la cuenta de la hackatón en `~/.aws/config` (`<perfil-aws>`; ver [Cuenta y bucket de estado](#cuenta-y-bucket-de-estado)).
`make -C infra requisitos` lo comprueba.

## Antes del primer despliegue

| Qué | Dónde se carga | Si no se define |
| --- | --- | --- |
| Cuenta de AWS aislada (sandbox) y su perfil | `cuenta-aws` (ID de la cuenta) y `~/.aws/config` (credenciales desde el gestor de secretos, nunca en el repo) | No se puede desplegar |
| Subdominio delegado | `compartido/hackaton.auto.tfvars` → `dominio`: **reemplazar** `minecraft.example.com` por el subdominio propio, delegado desde el DNS del dominio padre ([Subdominio](#subdominio-cloudflare--route-53)) | Se entra por el nombre del NLB; el mapa va por HTTP |
| Presupuesto y destinatarios de alertas | `compartido/terraform.tfvars` → `presupuesto_usd`, `avisos_presupuesto` | Sin alertas de gasto |
| ARN de los roles de los organizadores | `compartido/terraform.tfvars` → `organizadores` | Solo quien aplica Terraform administra los clústeres y corre el validador |
| Cuotas: spot y on-demand están en 384 vCPU en sa-east-1. IP elásticas: 3 por equipo (NAT y ALB) con cuota 5, entra uno solo. VPC e internet gateways: 5 por región (la por defecto ocupa uno). En la primera edición se pidieron 25 IP elásticas, 10 VPC y 10 NAT por zona (hasta 7 equipos) | Service Quotas (`make cuotas` dice cuánto pedir) | `make todos` no arranca si alguna no alcanza |
| IP pública de la organización (`ip-organizacion` para la falla sg-nlb; `cidrs_admin` del equipo) | `cidrs_admin` del equipo (CIDR). En `cidrs_grafana` no: la sonda de host-grafana sale de AWS. En `cidrs_api` no: los participantes usan kubectl desde CloudShell, que sale con IP de AWS | Grafana abierto a internet (visor sin contraseña); Plan sin publicar (port-forward) |
| Equipos (en la primera edición, 5: creeper, enderman, zombie, skeleton y wither, seguidos al final de la lista) | La lista de equipos en S3: el panel o `make equipo-alta EQUIPO=<nombre>` (un workspace por equipo: 1 a 20 caracteres, minúsculas, números y guiones). El orden fija la variante de cada falla | — |
| `online_mode` (en la primera edición, **no**) | `online_mode` del equipo (`false` por defecto) | Cualquiera entra sin cuenta de Minecraft |

## Primer despliegue

### 1. Preparar la cuenta (una sola vez)

```bash
make -C infra requisitos                # herramientas y perfil
make -C infra probar                    # planes con proveedores simulados, sin AWS
make -C infra identidad                 # confirmar cuenta y rol
make -C infra bootstrap                 # bucket del estado y zona DNS del subdominio
make -C infra compartido                # artefactos, ECR y presupuesto (lo comparten todos los equipos)
make -C infra delegacion                # NS para cargar en Cloudflare (solo la primera vez); repetir hasta que diga OK
make -C infra visibilidad               # ver en EC2 los nodos de Auto Mode
make -C infra imagen                    # construye las imágenes de Paper y del proxy y las sube a ECR
make -C infra cuotas                    # qué pedir en Service Quotas (puede tardar días)
make -C infra panel                     # panel de la organización (sitio, API, Cognito con MFA, validador, CodeBuild)
make -C infra panel-usuario EMAIL=<correo>   # un organizador por correo (Cognito le manda la contraseña temporal)
```

Desde aquí, los equipos se pueden manejar desde el panel (`https://panel.<dominio>/organizacion.html`, ver
[`panel/`](panel/README.md)) o con los comandos de abajo: los dos usan la misma lista y el mismo estado.

### 2. Probar con un equipo

Antes de levantar todos, conviene probar uno (`staff`) para medir tiempos y revisar que todo anda:

```bash
make -C infra plan EQUIPO=staff         # revisar el plan (falla si la imagen no está en ECR)
make -C infra apply EQUIPO=staff        # ~21 min (medido el 15/10/2026): clúster, nodos, plataforma y juego
make -C infra credenciales EQUIPO=staff # contraseña de consola del equipo, a Secrets Manager
make -C infra verificar EQUIPO=staff    # nodos, pods, target groups, ping Java y Bedrock, mapa, métricas, acceso
```

### 3. Levantar los equipos

Ver [Desplegar N equipos](#desplegar-n-equipos): `make -C infra todos`.

## Validar sin AWS

`make probar` corre `terraform test` con proveedores simulados (`mock_provider`) sobre `bootstrap`,
`compartido`, `equipo` y el módulo `juego` (pruebas en `*/tests/simulado.tftest.hcl`): con y sin subdominio, con todas las fallas
activas y con la lista de organizadores. No necesita credenciales y no toca el `.terraform` de cada carpeta.
Encuentra errores que `terraform validate` no ve (valores nulos, `count`/`for_each`, argumentos faltantes).
Correrlo después de cada cambio. Antes verifica el hash del mapa del lobby y el addon (`make externos`), que
`compartido` sube a S3: la primera vez los baja (necesita red); después, no.

Validado hasta ahora (2026-10-13), sin desplegar en AWS:

| Qué | Cómo |
| --- | --- |
| Planes de las tres capas y del módulo `juego` | `make probar` |
| Juego, monitoreo, permisos de Kubernetes de los participantes, Grafana como visor | Entorno local en k3d (`local/`) y sus pruebas |
| Política de IAM de los participantes: acciones, tipos de recurso y condición `Equipo` | Cotejada con la [referencia de autorización de AWS](https://servicereference.us-east-1.amazonaws.com/) |
| Condición de nombres de Route 53 | [Formato normalizado](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/specifying-rrset-conditions.html) |
| Códigos de cuota de `cuotas.sh` | [VPC](https://docs.aws.amazon.com/AmazonVPC/latest/UserGuide/VPC_Appendix_Limits.html), [ELB](https://docs.aws.amazon.com/general/latest/gr/elb.html), [EC2 (ejemplo de la CLI con L-1216C47A)](https://docs.aws.amazon.com/cli/latest/userguide/cli_service-quotas_code_examples.html), [spot (L-34B43A08)](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-spot-limits.html) |
| NodePools `sistema` y `juego-<servidor>` | Dry-run en el servidor de Kubernetes con el CRD `karpenter.sh/v1` (el que usa Auto Mode); el NodeClass y el TargetGroupBinding de Auto Mode no tienen CRD público para probar sin AWS |
| Auto Mode | Permisos del rol del clúster ([balanceo](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AmazonEKSLoadBalancingPolicy.html), [clúster](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AmazonEKSClusterPolicy.html)): crea NLB y ALB desde Service e Ingress; claves y API de [NodePool](https://docs.aws.amazon.com/eks/latest/userguide/create-node-pool.html), [NodeClass](https://docs.aws.amazon.com/eks/latest/userguide/create-node-class.html), [StorageClass](https://docs.aws.amazon.com/eks/latest/userguide/create-storage-class.html) y [TargetGroupBinding](https://docs.aws.amazon.com/eks/latest/userguide/migrate-auto.html#migration-reference) |
| Versiones | EKS ofrece Kubernetes 1.36 ([EKS](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions-standard.html)) |
| Capacidad del NodePool `sistema` | Lo que corre ahí usa ~3 GiB en el entorno local, pero el monitoreo no pide memoria y Auto Mode dimensiona por lo pedido: el NodePool exige nodos de 8 GiB o más |
| Scripts | `shellcheck` sin errores; `trivy config` solo marca lo que es así por diseño (balanceadores y API públicos, NACL abierta dentro de la VPC) |
| Fallas B1 a B5, C1, C2, D1 y D2 y el validador (14/10/2026) | k3d (`local/`): cada falla da su síntoma, `reparar` la quita, sembrar otra no deshace los arreglos y el validador pasa por oculta, rota, verificando, resuelta, regresión y atajo |
| Imagen del proxy (14/10/2026) | `docker run --network none`: Velocity y los 6 plugins arrancan sin red (Geyser se apaga sin internet, ver [Imagen del proxy](imagenes/proxy/README.md)) |
| Usuario `mcnet_app` (14/10/2026) | El SQL del Job contra MariaDB 12.3.3 en Docker: idempotente, solo la base `mcnet`, TLS obligatorio |
| Compose (`stack/`, 14/10/2026) | Desde discos nuevos: Plan, HuskHomes, BentoBox en español, Maintenance (consola del proxy) y los ajustes de rendimiento |
| Respaldos a S3 (14/10/2026) | `mc-backup` con la configuración del módulo (rclone, `env_auth`, sistema de archivos de solo lectura) contra un S3 local, con las credenciales de un agente falso de Pod Identity (`AWS_CONTAINER_CREDENTIALS_FULL_URI` y token): sube el tar sin la configuración sensible; `aws-cli` (el de `restaurar.sh`) lo lista y lo baja igual |
| Job de `mcnet_app` (14/10/2026) | El comando que genera Terraform, corrido dos veces contra MariaDB 12.3.3: idempotente, sin TLS no entra, crea tablas en `mcnet` y nada fuera de ella |
| Imagen del proxy con el módulo (14/10/2026) | En k3d, con la política de descarga cambiada a mano: los 7 plugins (despertador incluido), LuckPerms en la base, TAB y Maintenance en Redis, y un bot que despierta el survival |
| Sonda de Bedrock (14/10/2026) | Contra Geyser en Docker, con y sin PROXY protocol de cada lado (responde solo si coinciden), y en k3d con Prometheus |
| Bienvenida al despertar (14/10/2026) | Un bot que despierta el survival recibía la bienvenida 17 veces (la cadena de bloques se armaba con el jugador adentro); corregido, 1 vez |
| Región `sa-east-1` (14/10/2026) | Existen Kubernetes 1.36, `metrics-server` v0.9.0-eksbuild.11, RDS MariaDB 12.3.3 `db.t4g.small` con gp3, ElastiCache Serverless con Valkey, CloudShell y los tipos `m7i`, `c7i` y `m8i` en las zonas a y b (consultas de solo lectura y Price List API) |

### Pruebas en AWS (`staff`, 13/10/2026)

**Segunda prueba, en otra cuenta: todo funcionó** (`make verificar`: TODO OK). Antes de
desplegar, el simulador de IAM confirmó que la SCP de esta cuenta permite crear balanceadores. El apply de `staff`
tardó 24 min (17,5 + 6,5: falló Loki por instalarse antes que su namespace, corregido con `depends_on`). Entraron
Java (por SRV y por `play.staff`), Bedrock y el mapa en HTTPS; Grafana quedó publicado en `grafana.staff` por el
mismo ALB. Con las familias limitadas, Auto Mode eligió c8i.xlarge (4 vCPU) para 5 de los 6 servidores: ~US$ 0,10/h
por nodo contra ~0,05 de un m8i.large. Resuelto con un NodePool por servidor que pide los vCPU de su perfil: desde
entonces, los 6 en m7i.large (2 vCPU).

**Base y Valkey en AWS (`staff`, 13/10/2026): funcionan** (`make verificar`: los 8 pods de LuckPerms conectados a RDS
por TLS verificando la CA; TAB suscripto en Valkey por TLS con su usuario). Valkey Serverless tardó 3 min en crearse y RDS
5 min 12 s; en un equipo nuevo van en paralelo con el clúster de EKS (~12 min), falta medirlo. Hallazgos, corregidos:
RDS no acepta `engine_lifecycle_support` para MariaDB 12.3.3; AWS reescribe la ACL de Valkey (agrega `-@all`) y el
plan mostraba un cambio permanente; el pool por defecto de LuckPerms (10 conexiones por pod, 80 en total) pasaba las
30 que acepta `db.t4g.micro` ("Too many connections"): ahora 2 por pod, 16 en total. Migrar un equipo ya levantado deja los
servidores sin base unos minutos (el apply saca la MariaDB interna antes de que exista RDS) y deja el disco de la
MariaDB interna (`db-volume-mariadb-0`), que hay que borrar a mano.

**Primera prueba, en una cuenta de una organización de AWS con SCP:**

| Qué | Resultado |
| --- | --- |
| `bootstrap` y `compartido` | OK (4 y 9 recursos) |
| Delegación Cloudflare → Route 53 | OK en minutos; el certificado del mapa se validó solo |
| Imagen a ECR | 32 s |
| Apply de `staff` | 23 min hasta el error de abajo; el clúster de EKS solo, ~12 min |
| **Balanceadores (NLB y ALB)** | **Bloqueados**: una SCP de la organización de AWS niega `elasticloadbalancing:CreateLoadBalancer` en la sandbox. Sin eso no hay entrada desde internet ni registros `play`, `mapa` y SRV. Hace falta una excepción |
| Auto Mode | OK: NodeClass, NodePools, 8 nodos spot, un servidor por nodo y las réplicas del proxy en nodos distintos. Eligió m8azn y m8in (más caros): se limitaron las familias |
| node-exporter en los nodos de Auto Mode | OK |
| Etiquetas del proyecto en nodos, discos (sistema, datos y mundos) e interfaces | OK |
| Juego por dentro | OK: 7 servicios arriba (`mc-monitor`), LuckPerms en MariaDB, TAB en Redis, Prometheus con todos sus destinos |
| Permisos de IAM del equipo (simulador) | OK: arregla su SG, no toca otros equipos, no cambia etiquetas, no lee el estado |
| Interrupción spot (`simular-spot`) | Survival: 75 s sin servidor. Proxy: 60 s con una réplica, sin cortar la entrada. MariaDB volvió con sus datos. El taint `karpenter.sh/disrupted` es el de Karpenter. `do-not-disrupt` dejaba el desalojo esperando 24 h: se quitó de los servidores |
| Destrucción | `vaciar` 12 min (un PodDisruptionBudget del VPA trabó el último nodo: ahora `vaciar` borra los PDB antes que los NodePools) + `destroy` 8 min (129 recursos). `restos` y `residuos`: nada; solo quedan `compartido` y `bootstrap` |
| `residuos` y `restos` | La API de etiquetas (y `ec2 describe-tags`) siguió mostrando 82 recursos ya borrados: ahora cada uno se confirma con su servicio (`vigente` en `comun.sh`), y las claves de KMS en borrado programado y las flotas `instant` de Auto Mode no cuentan |
| `verificar` | Tenía 5 errores que solo aparecían en AWS real (corregidos): contaba MariaDB como servidor, hacía ping a esta máquina sin NLB, leía mal las salidas si el apply no terminaba, buscaba el SG del NLB por nombre exacto y leía la visibilidad de EC2 en minúsculas |

Falta probar en AWS, cuando haya balanceadores: la entrada de jugadores (Java, Bedrock, mapa), las fallas, la
consola del equipo y el despliegue de varios equipos en paralelo.

## Desplegar N equipos

**Hay una sola carpeta `equipo/` y es a propósito**: es la plantilla de un equipo. Cada equipo es un
[workspace de Terraform](https://developer.hashicorp.com/terraform/language/state/workspaces) de esa carpeta,
con su propio estado en S3 (`equipos/<equipo>/`) y sus propios recursos (`mc-<equipo>-…`). Para tener N
equipos no se copian carpetas: se crean N workspaces sobre el mismo código, y eso lo hacen los scripts.

```bash
# Los nombres, en la lista de equipos (S3; la misma que usan el panel y el validador)...
make -C infra equipo-alta EQUIPO=creeper   # al final de la lista; el orden fija la variante de cada falla
make -C infra todos

# ...o directo, sin tocar la lista
make -C infra todos EQUIPOS="creeper enderman zombie skeleton wither"
```

Lo mismo se hace equipo por equipo desde el [panel](panel/README.md#equipos): agregar, desplegar, verificar, ver la
contraseña de consola y destruir.

`make todos` hace, en orden:

1. Revisa herramientas, cuenta, que las imágenes de Paper y del proxy estén en ECR y las cuotas (`make cuotas`).
2. Crea los workspaces que falten y planifica **todos los equipos en paralelo**.
3. Muestra un resumen por equipo (cuánto crea, cambia o borra) y pide **una sola** confirmación.
4. Aplica en paralelo y corre `verificar` en cada equipo.

Como corren en paralelo, N equipos deberían tardar más o menos lo mismo que uno (medirlo en el primer
despliegue real). La salida de cada equipo queda en `equipo/registros/<equipo>-<acción>.log`.

```bash
make -C infra credenciales EQUIPO=todos   # contraseña de consola de cada equipo, a Secrets Manager
make -C infra verificar-todos             # volver a comprobar todos
make -C infra destruir-todos              # al terminar: vacía nodos y discos, destruye, busca restos y residuos del proyecto
```

- **Nombres:** de 1 a 20 caracteres, minúsculas, números y guiones, empezando con letra. Si no, el plan falla.
- **Elegir equipos:** `EQUIPOS="a b"` reemplaza a la lista en `todos`, `verificar-todos`,
  `destruir-todos`, `credenciales EQUIPO=todos`, `romper` y `reparar`. `SI=1` saltea la confirmación.
- **Agregar un equipo después:** `make equipo-alta` (o el panel) y volver a correr `make todos`: los que ya existen
  salen sin cambios en el resumen. Durante el evento no: un apply completo deshace los arreglos de los
  equipos (ver [Fallas](#fallas-durante-el-evento-organizadores)); usar `make plan apply EQUIPO=<nuevo>`.
- **Cuotas:** con la cuenta tal como viene entra **un solo equipo**: cada uno usa 3 IP elásticas (la del NAT y dos
  que AWS le asigna al ALB, una por zona, como "administradas por el servicio"; ensayo del 16/10/2026) y la cuota es
  de 5 por región. Con 5 VPC (la por defecto ocupa una) entran 4 ([cuotas de VPC](https://docs.aws.amazon.com/vpc/latest/userguide/amazon-vpc-limits.html)).
  Para hasta 7 equipos y staff: 25 IP elásticas, 10 VPC (suben también los internet gateways) y 10 NAT por zona,
  pedidos en la primera edición (`make cuotas` dice cuánto falta),
  y la de spot, si estuviera en el valor por defecto de 5 vCPU, no alcanzaría ni para uno (la cuenta de la primera
  edición tenía 512: [Nodos spot](#nodos-spot)). `make cuotas` dice qué pedir
  en Service Quotas; el aumento puede tardar días.

## Acceso de los equipos

| Quién | Cómo entra | Qué puede |
| --- | --- | --- |
| Organizadores | Su perfil de AWS (admin) | Todo. Admin en todos los clústeres: quien aplica, más los ARN de `organizadores` en `compartido/terraform.tfvars` |
| Cada equipo | Usuario de consola `mc-<equipo>-equipo` (compartido, sin claves de acceso); kubectl desde CloudShell | Ver la red de toda la cuenta; arreglar SG, NACL, rutas, listeners y target groups con `Equipo=<equipo>`, y sus registros DNS; en Kubernetes, ver todo y editar `juego`; Grafana como visor, en `https://grafana.<equipo>.<dominio>` |

- Las acciones `Describe` de EC2 no admiten permisos por recurso: cada equipo **ve** los recursos de los otros,
  pero no los puede cambiar ([referencia](https://docs.aws.amazon.com/service-authorization/latest/reference/list_amazonec2.html)).
  Tampoco puede cambiar etiquetas (sería la forma de apropiarse de un recurso ajeno), leer S3 ni Secrets Manager.
- La contraseña no pasa por Terraform: `make credenciales` la genera y la guarda en el secreto
  `mcnet/<equipo>/consola`. Volver a correrlo la renueva; destruir el equipo borra usuario y secreto.
- `make verificar` comprueba con el simulador de IAM que el equipo puede arreglar lo suyo y no lo ajeno.
- Si `cidrs_api` se restringe a la IP de la organización, kubectl desde CloudShell deja de andar: CloudShell corre en AWS y
  sale a internet con IP de AWS, no de la organización ([red de CloudShell](https://docs.aws.amazon.com/cloudshell/latest/userguide/limits.html#network-data-limitations)).
- Lo que recibe cada equipo (sin fallas): el archivo de acceso que genera el panel ("Descargar acceso"; plantilla en
  `panel/sitio/panel.js`, función `archivoAcceso`).
- Los scripts no tocan `~/.kube/config`: cada equipo tiene su kubeconfig en `equipo/.kube/<equipo>` (no se
  versiona), así los equipos se pueden vaciar y verificar en paralelo sin pisarse. `make kubeconfig` sí agrega
  el contexto `mc-<equipo>` al kubeconfig personal, para usarlo a mano.

## Fallas durante el evento (organizadores)

Lo mismo se hace desde el **panel** (`https://panel.<dominio>/organizacion.html`, login con MFA; ver
[`panel/`](panel/README.md)): botones de romper y reparar por equipo o en todos, el estado de cada falla según el
validador, la secuencia del juego ("Comenzar el juego": una falla por vez por equipo, en un orden sorteado) y la
portada para el proyector. Panel y terminal comparten el registro de fallas sembradas (en S3,
junto al estado de Terraform), así que se pueden usar los dos.

```bash
make -C infra fallas                                  # catálogo y fallas activas por equipo
make -C infra romper  EQUIPO=todos FALLA=sg-nlb           # o EQUIPO=<equipo>; sin VALOR, la variante de cada equipo
                                                      # FALLA = dns-play, dns-srv, sg-nlb, sg-db, nacl-udp, http-mapa, ruta-nat, host-grafana
make -C infra reparar EQUIPO=<equipo> FALLA=sg-nlb        # cuando el equipo la resolvió (o para darle una pista)
make -C infra reparar EQUIPO=todos FALLA=todo         # al terminar: todo sano con un apply completo
make -C infra validador                               # validador local, en http://localhost:8090 (validador/README.md)
```

Qué hace cada falla, su síntoma, su solución, cómo funciona la secuencia y qué mira el validador: en
[`docs/03-fallas-hackaton.md`](../docs/03-fallas-hackaton.md) (solo organizadores). Cada falla tiene una variante
por equipo (otro puerto, IP o nombre), según su posición en la lista de equipos; `VARIANTE=0` usa la de siempre.

Las fallas activas de cada equipo quedan en el registro de S3 (`s3://<bucket del estado>/fallas/<equipo>.tfvars.json`),
con copia en `equipo/fallas/<equipo>.tfvars.json` (`make plan` y `make destruir` la bajan antes). `romper` y `reparar`
aplican **solo los recursos de esa falla** (`-target`), así lo que un equipo ya arregló a mano no se vuelve a
romper. Durante el evento no correr `make apply` ni `make todos`: un apply completo deshace los arreglos de los
equipos y vuelve a romper lo que tengan pendiente.

- **La lista de equipos** está en S3 (`equipos.txt` en el bucket del estado; `make equipos`, `make equipo-alta`,
  `make equipo-baja`, o el panel). Un equipo dado de baja conserva su lugar: la posición fija la variante.
- **Dentro del clúster** (http-mapa, en `modules/juego`): cambia el release del servidor survival (con su ConfigMap
  de archivos). Nunca `juego_base`: reaplicarlo desharía lo que los equipos arreglaron en el ConfigMap del proxy o en las políticas.
- **Agente de NetworkPolicy.** Auto Mode trae el agente de políticas apagado: `equipo/plataforma.tf` lo enciende
  (`networkPolicy = "DefaultAllow"` en el NodeClass y el ConfigMap `amazon-vpc-cni`), sin registro de eventos.
- **`romper ruta-nat` duerme skyblock, PvP y minijuego** y despierta PvP en un nodo nuevo, sin la imagen: la falla
  se ve enseguida (el survival no duerme nunca).
- **sg-nlb** cambia `loadBalancerSourceRanges` del Service `juego`, y Auto Mode reescribe el SG del NLB; `reparar sg-nlb`
  vuelve el Service al valor sano. Ensayo del 29/10: una regla agregada a mano en el SG se mantuvo y el validador la dio por resuelta; Auto Mode la
  limpió recién cuando la secuencia devolvió el Service al valor sano.

CloudShell admite 10 consolas a la vez por región para **toda la cuenta** (en la primera edición se pidió subirlo a 30
en sa-east-1)
([límites](https://docs.aws.amazon.com/cloudshell/latest/userguide/limits.html)); `make cuotas` lo compara
con `CONSOLAS_POR_EQUIPO` (2 por defecto). Si no alcanza y no hay tiempo para pedir el aumento, asignar a
cada equipo una región distinta para abrir CloudShell: la guía de participantes ya usa `--region sa-east-1`.

### Subdominio (Cloudflare → Route 53)

Todos los equipos cuelgan del subdominio de `compartido/hackaton.auto.tfvars` (en el ejemplo,
`minecraft.example.com`: **reemplazarlo por el propio**): `play.<equipo>`, `mapa.<equipo>` y el SRV para entrar
escribiendo `<equipo>.minecraft.example.com`. En la primera edición el dominio padre estaba en Cloudflare (los pasos
de abajo lo usan como ejemplo; con otro proveedor de DNS es lo mismo); `bootstrap` crea la zona de Route 53 del subdominio y Cloudflare se la delega con registros NS
([Route 53: subdominio con el dominio padre en otro DNS](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/CreatingNewSubdomain.html),
[Cloudflare: registros NS para delegar](https://developers.cloudflare.com/dns/manage-dns-records/reference/dns-record-types/)).

1. `make bootstrap` crea la zona (toma el subdominio de `compartido/hackaton.auto.tfvars`) y `make compartido` la
   publica en sus salidas.
2. `make delegacion` muestra los cuatro NS. En Cloudflare, en la zona `example.com` → DNS → Records, un registro
   **NS** por cada uno, con nombre `minecraft` (los NS no pasan por el proxy de Cloudflare). No crear un SOA.
3. `make delegacion` hasta que diga OK. `plan` y `todos` lo exigen: sin la delegación, el certificado del mapa
   no se valida y el apply queda esperando.

La delegación se hace una sola vez: la zona vive en `bootstrap`, que no se destruye entre pruebas, así que
`compartido` y los equipos se pueden borrar y volver a crear sin tocar Cloudflare ni esperar la propagación. Si la
zona se recreara (destruir `bootstrap`), Route 53 le asigna otros NS y hay que cambiarlos en Cloudflare
(`make delegacion` lo detecta). Sin la zona, `make compartido` con dominio falla con *no matching Route 53 Hosted
Zone found*. Revisar que el dominio padre no tenga registros CAA que impidan a ACM emitir certificados, y si tiene DNSSEC,
agregar el registro DS de la zona.
`make verificar` comprueba el SRV y el nombre `play.<equipo>.minecraft.example.com`.

`verificar` sale con error si algo falla y no cambia nada; correrlo después de cada `apply` y antes del evento.

## Costo

Estimado por equipo en **sa-east-1 (São Paulo)**, la región de los equipos desde el 14/10/2026, con nodos spot y los
precios públicos de AWS consultados ese día (Price List API y precio spot del momento): **≈ US$ 1,12 a 1,17 por
hora** encendido, más el tráfico; **≈ 1,05 a 1,10** si Auto Mode pone los nodos de juego en `c7i.large` (perfil
`chico` de 2,5 GiB, ver [Rendimiento](#rendimiento)). El rango es lo que no se sabe hasta medir: cuántos logs llegan
a CloudWatch. El precio spot cambia con la oferta; si no hay capacidad spot y todos los nodos salen on-demand,
≈ US$ 1,9 por hora. En us-east-1 el mismo equipo costaba ≈ 0,85 a 0,88 (0,78 a 0,81 con `c7i.large`): São Paulo es
~30 % más caro, a cambio de estar más cerca de los participantes (en la primera edición, en Argentina).

| Componente | US$/h | Detalle |
| --- | --- | --- |
| 6 nodos de juego (m7i.large): 4 spot y 2 on-demand | 0,558 | Lobby (×2), minijuego y pvp en spot: ~US$ 0,030 de EC2 (entre 0,023 y 0,036 según la zona) + 0,0193 de Auto Mode cada uno. Survival y skyblock en on-demand (guardan mundos): 0,1607 + 0,0193. Un NodePool por servidor con nodos de 2 vCPU (el perfil `chico`). El survival pide 1,6 vCPU (Paper 1,5 + el respaldo 0,1) y entra en uno de 2. Los mundos dormidos (despertador) no tienen nodo. Con `c7i.large` (0,1376 on-demand, ~0,029 spot, 0,0165 de Auto Mode): 0,489 |
| 2 nodos de sistema (m7i.large spot) | 0,099 | Las réplicas del proxy van en nodos distintos: si se cae uno, se sigue entrando por el otro |
| Plano de control de EKS | 0,100 | Soporte estándar (`upgrade_policy`); el extendido suma US$ 0,50/h. Igual en todas las regiones |
| RDS for MariaDB | 0,075 | `db.t4g.small` una zona (US$ 0,069) + 20 GB gp3, el mínimo (US$ 0,219 por GB-mes). Sin copias automáticas. `small` por las conexiones (ver [Base y Valkey en AWS](#base-y-valkey-en-aws)) |
| ElastiCache Serverless for Valkey | ≈ 0,013 | Mínimo facturado de 100 MB a US$ 0,133 por GB-hora + US$ 0,0037 por millón de ECPU (TAB usa muy pocas). El nodo más chico, `cache.t4g.micro` con Valkey, cuesta 0,024 |
| NAT gateway | 0,093 | Más US$ 0,093 por GB procesado. S3 va por un endpoint de gateway, sin costo |
| NLB y ALB | 0,068 | US$ 0,034 cada uno, más NLCU y LCU según el tráfico (≈ US$ 0,02 con tráfico de prueba) |
| IPv4 públicas (NAT, NLB ×2, ALB ×2) | 0,025 | US$ 0,005 por dirección |
| EBS gp3 | ≈ 0,049 | 20 GiB por nodo (NodeClass; la imagen más grande, la de Paper, ocupa ~1 GB) + 75 GiB de volúmenes (mundos, Prometheus, Loki), a US$ 0,152 por GB-mes. Los respaldos van a S3 (centavos por evento) |
| CloudWatch Logs | 0,02–0,07 | Log de auditoría del plano de control y Flow Logs, a US$ 0,90 por GB ingerido: medir en la primera prueba |
| KMS y Secrets Manager | < 0,01 | US$ 1 por clave y US$ 0,40 por secreto al mes |

Auto Mode elige el tipo de instancia según lo que piden los pods: `make verificar` muestra el tipo y la capacidad
(spot u on-demand) de cada nodo. En São Paulo no hay `m7a`, `c7a`, `m8a` ni `c8a`, y `c8i` solo está en una de las
dos zonas (consultado el 14/10/2026): Auto Mode elige entre las familias de la lista que existen.

Tráfico: las imágenes suman ~8 GB por despliegue, ~6,4 GB de ellas la de Paper (~1 GB por nodo de juego). ECR
guarda las capas en S3 ([documentación](https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html#ecr-setting-up-s3-gateway)),
así que las imágenes de ECR (Paper y el proxy) llegan por el endpoint de S3 ([sin costo](https://docs.aws.amazon.com/vpc/latest/privatelink/gateway-endpoints.html));
el resto (~1,6 GB, de Docker Hub y otros registros) pasa por el NAT a US$ 0,093 por GB, ≈ US$ 0,15 por
despliegue. Salida a internet: US$ 0,15 por GB (us-east-1: 0,09).

Cómo se factura: EC2 y Auto Mode por segundo, con un mínimo de un minuto; el NAT y los balanceadores cobran la
hora empezada como completa.

Precios: [EKS y Auto Mode](https://aws.amazon.com/eks/pricing/), [EC2](https://aws.amazon.com/ec2/pricing/on-demand/),
[EC2 spot](https://aws.amazon.com/ec2/spot/pricing/) (`aws ec2 describe-spot-price-history`),
[ELB](https://aws.amazon.com/elasticloadbalancing/pricing/), [VPC: NAT e IPv4](https://aws.amazon.com/vpc/pricing/),
[EBS](https://aws.amazon.com/ebs/pricing/), [CloudWatch](https://aws.amazon.com/cloudwatch/pricing/),
[KMS](https://aws.amazon.com/kms/pricing/), [Secrets Manager](https://aws.amazon.com/secrets-manager/pricing/),
[RDS for MariaDB](https://aws.amazon.com/rds/mariadb/pricing/), [ElastiCache](https://aws.amazon.com/elasticache/pricing/),
[transferencia de datos](https://aws.amazon.com/ec2/pricing/on-demand/#Data_Transfer). Todos de la Price List API
(`aws pricing get-products`) el 14/10/2026.

### Una prueba completa: tiempo y costo

Tiempos estimados hasta medir el primer despliegue real (correr cada paso con `time`):

| Paso | Tiempo | Nota |
| --- | --- | --- |
| `make plan apply EQUIPO=staff` | 20–30 min | Crear el clúster de EKS tarda ~9 min en promedio ([AWS, 2021](https://www.amazonaws.cn/en/new/2021/amazon-eks-reduces-cluster-creation-time-40-percent/)); NAT, balanceadores y certificado van en paralelo; después, nodos y charts |
| Servidores listos | +5 min | Nodo nuevo, imagen de ~1 GB y arranque de Paper; la primera precarga del survival tarda ~4 min más |
| `make verificar` | 5 min | |
| Pruebas a mano | 45 min | Java y Bedrock, mapa, Grafana, usuario del equipo en la consola y kubectl desde CloudShell |
| Las fallas (`romper`, diagnosticar, `reparar`) | 50 min | Las de más riesgo; las 13 llevan más |
| `make simular-spot` (survival y proxy) | 10 min | Ver [Nodos spot](#nodos-spot) |
| `make destruir` | 15–25 min | Sigue cobrando hasta que termina; incluye `restos.sh` |
| **Total** | **≈ 2,7–3,2 h** | |

Un ciclo cuesta ≈ US$ 3,3 a 4,1: las horas al precio de arriba, más la hora empezada del NAT y los balanceadores,
más las imágenes por el NAT. Conviene presupuestar tres ciclos (el primero seguramente encuentra algo) y una prueba
de `make todos` con dos equipos (~1,5 h, ≈ US$ 3,8): **≈ US$ 14 a 16 para probar todo**.

Durante el evento, por equipo: levantar la mañana del evento y destruir al terminar (~9 h) cuesta ≈ US$ 10,5;
levantar el día anterior (~28 h), ≈ US$ 32. Con 5 equipos, levantados 4 h (antes, las 3 h y destruir): ≈ US$ 23.
Lo que más pesa es cuántas horas queda encendido: destruir al terminar (`make destruir EQUIPO=<equipo>` o
`make destruir-todos`). Los nodos excluyen las instancias *flex* (no garantizan el 100 % de la CPU).

### Nodos spot

Los nodos de `sistema` y los de lobby, minijuego y pvp piden spot, y on-demand si no hay capacidad spot: con los dos
tipos permitidos, Auto Mode prioriza spot. Survival y skyblock van en on-demand (`capacidad` de cada servidor en
`servidores`), para que una interrupción no corte a quien está construyendo ([etiquetas de los NodePools](https://docs.aws.amazon.com/eks/latest/userguide/create-node-pool.html#auto-supported-labels)).
La tarifa de Auto Mode es la misma: "es independiente de la opción de compra"
([precios de EKS](https://aws.amazon.com/eks/pricing/)).

- **Cuota:** la de spot (`L-34B43A08`, "All Standard Spot Instance Requests") es de 5 vCPU por región por defecto
  ([cuotas de spot](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/using-spot-limits.html)) y un equipo usa
  ~16. La cuenta de la primera edición tenía **384 en sa-east-1** (y en us-east-1; consultado el 14/10/2026):
  alcanza para ~24 equipos y no hay que pedirla.
  La de on-demand también tiene que alcanzar, por si no hay capacidad spot. `make cuotas` revisa las dos.
- **Interrupciones:** AWS puede recuperar un nodo spot con
  [dos minutos de aviso](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/spot-instance-termination-notices.html).
  En sa-east-1, el [Spot Instance Advisor](https://aws.amazon.com/ec2/spot/instance-advisor/) daba una frecuencia de
  interrupción de más de 20 % en el último mes para m7i.large y de 10 a 15 % para c7i.large y m8i.large (14/10/2026;
  en us-east-1, m7i.large estaba en 15 a 20 %). Si cae un nodo de juego, ese servidor se
  reinicia en otro nodo (unos minutos sin servidor); si cae uno de sistema, se reinician lo que corría ahí y una
  réplica del proxy, y se sigue entrando por la otra. Cómo reconocerlo durante el evento: en
  [`docs/03-fallas-hackaton.md`](../docs/03-fallas-hackaton.md).

**Qué se hace con el aviso de dos minutos.** Auto Mode lo atiende solo, sin cola de SQS ni Node Termination Handler
([EKS: spot en Auto Mode](https://docs.aws.amazon.com/eks/latest/userguide/ml-node-pools.html#eks-aiml-spot)). Como
Karpenter, en el que se basa, marca el nodo con un taint, empieza a crear el reemplazo y desaloja los pods
([Karpenter: interrupción](https://karpenter.sh/docs/concepts/disruption/)). Lo que suma la configuración del juego:

| Pieza | Qué pasa durante el aviso |
| --- | --- |
| Servidor Paper | Recibe SIGTERM y guarda el mundo (60 s de gracia). El mundo está en EBS y el pod vuelve en el nodo nuevo, en la misma zona que el disco: 75 s sin servidor en la prueba del 13/10. Los servidores no llevan `karpenter.sh/do-not-disrupt`: esa anotación dejaba el desalojo esperando hasta 24 h, y en una interrupción real el nodo se apaga a los 2 minutos sin que Paper guarde |
| Jugadores de ese servidor | Velocity los pasa al lobby (lista `try`, que según su [configuración](https://github.com/PaperMC/Velocity/blob/dev/3.0.0/proxy/src/main/resources/default-velocity.toml) se usa al entrar y cuando un servidor los saca, y `failover-on-unexpected-server-disconnect`). Vuelven con el NPC cuando el servidor está de nuevo |
| Lobby | Dos réplicas, cada una con su Service: Velocity manda a la que queda |
| Proxy | Dos réplicas en nodos distintos con PodDisruptionBudget: los jugadores conectados a la réplica que se va se desconectan y vuelven a entrar por la otra (una conexión TCP no se puede mudar) |
| Prometheus, Loki | Tienen disco propio: vuelven en otro nodo con sus datos |
| MariaDB y Valkey | Fuera del clúster (RDS y ElastiCache, on-demand): una interrupción spot no los toca |
| Aviso | La alerta `NodoReemplazadoPorAWS` (Grafana) queda activa 15 min: para organizadores y equipos, no es una falla del ejercicio |

Lo que no se puede: mudar un servidor en marcha con su memoria. La API de Kubernetes solo crea
[checkpoints de contenedores](https://kubernetes.io/docs/reference/node/kubelet-checkpoint-api/); restaurarlos queda
fuera de Kubernetes, y en Auto Mode no hay acceso a los nodos. El servidor interrumpido
queda caído lo que tarda en bajar la imagen (~1 GB) y arrancar en el nodo nuevo; achicar la imagen lo acortaría.

**Ensayarlo** (no durante el evento): `make simular-spot EQUIPO=staff` borra el NodeClaim del nodo del survival
(`SERVIDOR=proxy` u otro servidor para probar otro nodo), Auto Mode lo saca como ante el aviso real pero sin el
plazo de dos minutos, y el script mide cuánto tardó en volver y si apareció el taint que mira la alerta. El aviso
real se puede mandar con [AWS FIS](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/initiate-a-spot-instance-interruption.html);
falta confirmar que funcione con las instancias administradas de Auto Mode.

## Residuos después de destruir

Todo lo del proyecto en AWS lleva etiquetas para encontrarlo y filtrarlo:

| Etiqueta | Valor | En qué |
| --- | --- | --- |
| `Proyecto` | `hackaton-minecraft` | Todo: lo que crea Terraform (`default_tags`) y lo que crean por su cuenta Auto Mode (nodos, sus discos e interfaces, por el NodeClass) y el driver de EBS (discos de los mundos, por la StorageClass) |
| `Componente` | `bootstrap`, `compartido`, `panel` o `equipo` | Todo; separa lo que tiene que seguir (bootstrap, compartido y panel) de lo que no (equipos) |
| `Equipo` | nombre del equipo | Lo de cada equipo |

```bash
make -C infra residuos          # después de destruir-todos (lo corre solo): solo pueden quedar compartido y bootstrap
make -C infra residuos TODO=1   # después de la limpieza final: no puede quedar nada
```

`residuos.sh` revisa tres cosas:
1. Todo lo etiquetado `Proyecto=hackaton-minecraft` en la región, con la
   [API de etiquetas](https://docs.aws.amazon.com/resourcegroupstagging/latest/APIReference/API_GetResources.html).
   Las claves de KMS en borrado programado no cuentan: no se cobran durante la espera
   ([AWS](https://aws.amazon.com/blogs/security/aws-key-management-service-now-supports-deletion-of-encryption-keys)).
2. Lo que cobra por hora o impide borrar la VPC (clústeres, instancias, discos, interfaces, NAT, IP elásticas,
   balanceadores y el grupo de logs de EKS), por etiqueta y por nombre (`mc-*`). Esa API no devuelve lo que no
   tiene etiquetas, y EKS puede volver a crear su grupo de logs sin etiquetas si el plano de control escribe
   mientras se borra.
3. Usuarios, roles y políticas de IAM, aparte: esa API no lista usuarios ni roles
   ([servicios soportados](https://docs.aws.amazon.com/resourcegroupstagging/latest/APIReference/supported-services.html)).

La API de etiquetas sigue mostrando un rato lo que ya se borró (en la primera prueba, 82 recursos): por eso cada
recurso se confirma con su propio servicio antes de contarlo (`vigente`, en `comun.sh`). En la consola, lo mismo se ve en Resource Groups → Tag Editor, con la etiqueta
`Proyecto=hackaton-minecraft` y la región `sa-east-1`.

**Limpieza final** (después del evento), en este orden, y al final `make residuos TODO=1`:

```bash
make -C infra destruir-todos                     # los equipos activos de la lista (incluido staff si está)
make -C infra panel-destruir                     # el panel (antes que compartido: usa sus roles)
terraform -chdir=infra/compartido destroy        # ECR, bucket de artefactos, presupuesto y roles del panel
terraform -chdir=infra/bootstrap destroy         # zona DNS y bucket del estado (último: guarda el estado de los demás)
```

Si un bucket o el repositorio de ECR no se borran por tener contenido, vaciarlos y repetir. Después, quitar
los NS de `minecraft` en Cloudflare.

**Costo por proyecto (opcional):** activar `Proyecto` como etiqueta de asignación de costos en Billing → Cost
allocation tags permite filtrar Cost Explorer por proyecto y ver que el gasto diario vuelve a cero. La etiqueta
tarda hasta 24 horas en aparecer para activarla y otras 24 en activarse
([AWS](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/activating-tags.html)): hacerlo después del
primer despliegue.

## Balanceadores por manifiesto

El NLB del juego y el ALB del mapa y Grafana los crea el balanceo de carga de EKS Auto Mode, sin controlador propio,
a partir de manifiestos que aplica Terraform con el chart `bedag/raw`
([NLB](https://docs.aws.amazon.com/eks/latest/userguide/auto-configure-nlb.html),
[ALB](https://docs.aws.amazon.com/eks/latest/userguide/auto-configure-alb.html)):

| Manifiesto | Qué crea Auto Mode | Detalle |
| --- | --- | --- |
| Service `juego` (namespace `juego`, tipo LoadBalancer, `equipo/entrada.tf`) | NLB `mc-<equipo>-juego`: TCP 25565 y UDP 19132, destinos IP, su SG | PROXY protocol v2 en los dos target groups (atributo del Service: Geyser también lo lee en Bedrock), health check TCP al puerto Java del pod, orígenes en `loadBalancerSourceRanges` (A2), etiquetas del proyecto |
| IngressClass `web` + IngressClassParams (`equipo/mapa.tf`, release `clase-web`) | La configuración común del ALB | Nombre `mc-<equipo>-web`, grupo (un ALB para los dos Ingress), certificado de ACM, política TLS 1.3 y etiquetas |
| Ingress `mapa` y `plan` (namespace `juego`) e Ingress `grafana` (namespace `monitoreo`) | ALB `mc-<equipo>-web` con reglas por nombre | HTTP redirige a HTTPS; Grafana exige además el origen en `cidrs_grafana` y Plan en `cidrs_admin` (condición `source-ip`); `plan` solo existe si `cidrs_admin` tiene orígenes |

- **La clase va en su propio release** (`clase-web`), separada de los Ingress (`entrada-web`), que dependen de ella:
  al destruir se borran primero los Ingress, Auto Mode suelta el ALB y recién después se borra la clase. En un solo
  release Helm borraba todo a la vez; si la clase se iba antes que el ALB, el Ingress de Grafana quedaba con su
  finalizer y el destroy se cortaba a los 5 minutos (ensayo con tres equipos del 21/10/2026; probado el arreglo con un
  despliegue y un destroy nuevos). Un equipo desplegado antes del cambio no pasa con un apply: destruirlo y
  desplegarlo de nuevo.
- **SG de los nodos.** Los nodos usan solo el SG del clúster (`eks-cluster-sg-…`): Auto Mode abre ahí el tráfico
  desde sus balanceadores. Con el SG propio del módulo de EKS, que también lleva `kubernetes.io/cluster/<clúster>`,
  no lo abría y los health checks fallaban (prueba del 13/10/2026); la política de Auto Mode solo modifica los
  `eks-cluster-sg-` ([consideraciones](https://docs.aws.amazon.com/eks/latest/userguide/auto-networking.html#auto-lb-consider)).
- **DNS.** Terraform espera el balanceador (`aws elbv2 wait`) y lo lee por nombre para los alias de `play`, `mapa` y
  `grafana`.
- **Destruir.** `vaciar.sh` borra el Service y los Ingress y espera a que AWS borre los balanceadores (~5 min) antes de
  tocar el clúster: si no, quedan huérfanos con sus SG y la VPC no se puede borrar.
- **Fallas.** sg-nlb cambia `loadBalancerSourceRanges` del Service (Auto Mode lo pasa al SG del NLB). Falta probar si Auto Mode deshace un arreglo hecho a mano en el SG desde la consola
  (si lo hace, la solución de sg-nlb pasa a ser editar el Service, y hay que actualizar `docs/03`).

**Prueba en `staff` (13/10/2026), migrando un equipo levantado:** el apply tardó 4,5 min (borró NLB, ALB, target
groups y el SG propio de los nodos, después de reemplazar los nodos). Auto Mode creó `mc-staff-juego` y
`mc-staff-web` con sus nombres, SG y etiquetas, y abrió TCP 25565 y UDP 19132 en el SG del clúster. Funcionó: Java por
el NLB, Grafana por el ALB (HTTPS), los target groups sanos, RDS y Valkey. **Bedrock no respondía por el NLB nuevo.**

**Bedrock: causa y corrección (14/10/2026; confirmada en EKS el 15/10/2026: ping de Bedrock por el NLB en ≈ 50 ms y `sonda-bedrock` sana).** Dos cosas a la vez:

1. **SNAT de Auto Mode.** En un target group UDP con destinos IP, el NLB conserva siempre la IP del jugador (no se
   puede apagar; [AWS](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/edit-target-group-attributes.html#client-ip-preservation)).
   El pod responde a esa IP pública, y Auto Mode, por defecto (`snatPolicy: Random`), cambia el origen de lo que sale
   de la VPC por la IP del nodo ([NodeClass](https://docs.aws.amazon.com/eks/latest/userguide/create-node-class.html)):
   la respuesta ya no es del destino que el NLB registró y no le llega al jugador. Java no lo sufre porque en TCP el
   origen es la IP privada del NLB, dentro de la VPC. Corrección: `snatPolicy: Disabled` en el NodeClass (los pods
   salen a internet con su IP por el NAT Gateway).
2. **PROXY protocol de un solo lado.** La anotación de atributos del Service vale para los dos target groups, así que
   el UDP también manda PROXY protocol v2, y Geyser no lo esperaba (`haproxy_protocol_bedrock = false`). Probado en
   Docker con un ping de Bedrock (RakNet) con y sin el encabezado: Geyser responde solo si los dos lados coinciden.
   Corrección: `haproxy_protocol_bedrock = true`. Con eso, el ping interno de Bedrock de mc-monitor dejaría de andar
   (no sabe mandar PROXY protocol en UDP; [código](https://github.com/itzg/mc-monitor/blob/0.18.1/prom_collector.go)) y
   la alerta `ServidorNoResponde` quedaría disparada: lo reemplaza `sonda-bedrock`, un contenedor al lado de mc-monitor
   (`modules/juego/sonda/`) que manda el ping con el encabezado cuando hace falta y publica las mismas métricas.
   Probada contra Geyser en Docker (las cuatro combinaciones) y en k3d (sin PROXY protocol).

En la prueba del 13/10 se probaron combinaciones de PROXY protocol, pero siempre con SNAT: por eso ninguna
anduvo. Al cambiar los balanceadores, los resolvers guardaron unos minutos la respuesta vacía de
`play.<equipo>` (el NLB viejo ya no existía): migrar un equipo en marcha corta la entrada por nombre hasta 15 min.

## Base y Valkey en AWS

La base de LuckPerms y el canal de TAB entre las réplicas del proxy son servicios administrados de AWS, uno por
equipo, en las subredes de datos (sin ruta a internet ni al NAT) y cada uno con su SG, que solo deja entrar desde
los nodos (`equipo/datos.tf`). Se eligió lo más barato que sirve:

| Servicio | Elegido | US$/h | Descartado |
| --- | --- | --- | --- |
| MariaDB | RDS for MariaDB 12.3.3, `db.t4g.small`, una zona, 20 GB gp3, sin copias automáticas | ≈ 0,075 | `db.t4g.micro` (0,034): acepta 30 conexiones y usamos 28 (ver abajo); `db.t4g.medium` (0,137): sobra; Aurora: es MySQL o PostgreSQL, y Aurora Serverless no se pausa con conexiones abiertas ([AWS](https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-serverless-v2-auto-pause.html)): con el pool de LuckPerms, cobraría al menos 0,5 ACU todo el tiempo |
| Redis | ElastiCache Serverless for Valkey 8, con topes de 1 GB y 1000 ECPU/s | ≈ 0,013 | `cache.t4g.micro` con Valkey (0,024); Redis OSS serverless (mínimo de 1 GB: 0,199/h) |

Precios on-demand de sa-east-1 de la Price List API (14/10/2026):
[RDS for MariaDB](https://aws.amazon.com/rds/mariadb/pricing/), [ElastiCache](https://aws.amazon.com/elasticache/pricing/).

- **Solo TLS.** RDS for MariaDB 12.3 trae `require_secure_transport = 1` en su grupo de parámetros por defecto, y
  ElastiCache Serverless solo acepta TLS. LuckPerms (MariaDB Connector/J 3.5.2) verifica el certificado y el nombre
  con la CA de RDS de la región (`equipo/certificados/rds-sa-east-1-bundle.pem`, el paquete público de
  [AWS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/UsingWithRDS.SSL.html)). Plan (MySQL Connector/J
  9.7.0) hace lo mismo, pero ese driver solo lee la CA de un almacén JKS o PKCS12
  ([Connector/J](https://dev.mysql.com/doc/connector-j/en/connector-j-connp-props-security.html)): va el mismo paquete
  en PKCS12 sin contraseña (`equipo/certificados/rds-sa-east-1-bundle.p12`, de `generar-p12.sh`; son certificados
  públicos). TAB (Jedis 5.2) y Maintenance (Jedis 7.5) usan `rediss://`, que valida el certificado de ElastiCache
  con las CA de Java.
- **Contraseñas.** La de RDS la genera AWS en Secrets Manager (`manage_master_user_password`) y se rota cada 30
  días: con la rotación por defecto, cada 7, el Secret del clúster quedaría viejo durante el evento
  ([RDS y Secrets Manager](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-secrets-manager.html)). La
  de Valkey sale de `random_password`, para el usuario `mcnet` de su ACL, limitado a pub/sub y conexión (TAB) más las
  claves `maintenance:*` y los once comandos que usa Maintenance (`GET`, `SET`, conjuntos, hashes y un stream): con
  un grupo de usuarios, Valkey apaga el usuario `default`
  ([RBAC](https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/Clusters.RBAC.html)). Las dos llegan al Secret
  `mcnet-secretos` y quedan en el estado de Terraform, como el resto de las contraseñas del equipo.
- **Conexiones** (por eso `db.t4g.small`; elegido el 14/10/2026). LuckPerms usa 2 por pod (16 entre los 6 servidores
  y los 2 proxies) y Plan 2 por servidor (12), que mantiene abiertas: 28 con todos los mundos despiertos. Con 1, Plan
  se apaga al crear o actualizar sus tablas (un parche pide una segunda conexión; visto el 14/10/2026 en k3d). Al
  reiniciar todos los servidores a la vez, el pico llegó a 30 (las conexiones de los pods que se van tardan en
  cerrarse): el tope de `db.t4g.micro`. `db.t4g.small` acepta ~65-70 (memoria disponible / 24 MiB,
  [AWS](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/CHAP_Limits.html#RDS_Limits.MaxConnections); el valor
  exacto, con `SHOW GLOBAL VARIABLES LIKE 'max_connections'`): alcanza para más réplicas de lobby (4 conexiones
  cada una) y de proxy (2), que es lo que suma con más jugadores. La carga no pesa: en k3d, ~13 consultas por segundo
  y 1,5 MB de datos.
- **Usuario del juego: `mcnet_app`.** LuckPerms y Plan no entran con el usuario maestro: los equipos pueden leer los
  Secrets del namespace `juego`, y con el maestro entrarían a todo. Un Job en el namespace `datos` (que los equipos
  no leen), con el maestro, crea `mcnet_app` con TLS obligatorio y permisos solo sobre la base `mcnet`
  (`helm_release.datos_usuario`, `equipo/datos.tf`). El SQL es idempotente y el Job cambia de nombre si cambia lo que
  hace (un Job no se puede modificar). Probado contra MariaDB 12.3.3 en Docker; falta en EKS.
- **Sin copias ni instantánea final.** El equipo es descartable: el destroy borra la base y su secreto.
- **Valkey Serverless** no tiene `CLIENT LIST` ni `PSUBSCRIBE`
  ([comandos](https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/SupportedCommands.html)); TAB solo usa
  `PUBLISH` y `SUBSCRIBE`. `PUBSUB NUMSUB` no sirve para contar suscriptores (con las mismas 2 réplicas dio 11 y
  después 1): `verificar` hace un `PING` desde el clúster y mira el log de TAB en cada réplica del proxy.
- **Diagnóstico.** Los participantes ven la base y la caché en la consola (`rds:Describe*`, `elasticache:Describe*`)
  y pueden arreglar sus SG, como el resto de la red. Para conectarse desde el clúster, un pod con el cliente:
  `make verificar` lo hace.
- **En local** (k3d) siguen dentro del clúster: `modules/juego` usa los charts mientras `base_datos.interna` y
  `redis.interna` sean `true` (el valor por defecto).
- **Otra región:** bajar su paquete de CA a `equipo/certificados/rds-<región>-bundle.pem` desde
  `https://truststore.pki.rds.amazonaws.com/<región>/<región>-bundle.pem` y correr
  `equipo/certificados/generar-p12.sh <región>`.

## Respaldos del survival

`mc-backup` (sidecar del survival) hace un tar del mundo cada hora y lo sube con rclone al bucket de artefactos, bajo
`respaldos/<equipo>/survival/`. Permisos por Pod Identity (`equipo/eks.tf`, `pod_identity_respaldos`): escribir,
leer y borrar solo bajo ese prefijo; rclone usa las credenciales del pod (`env_auth`), sin claves en archivos. Así
los respaldos sobreviven a destruir el equipo, y no hace falta el volumen de respaldos de 10 GiB.

- **Restaurar**: `make kubeconfig EQUIPO=<equipo>` y `CTX=mc-<equipo> local/pruebas/restaurar.sh survival` lista los
  respaldos del bucket; con el nombre de uno, apaga el survival, lo baja con la cuenta de servicio del survival (la
  única que puede leer ese prefijo), aparta el mundo actual como `world.antes-<fecha>` y vuelve a levantarlo. En
  local, el mismo script usa el volumen de respaldos.
- **Borrar**: el bucket de artefactos es de `compartido`; destruir un equipo no borra sus respaldos (destruir `compartido` sí). `make residuos`
  no los cuenta (son objetos, no recursos etiquetados).
- Falta probarlo en EKS, con la restauración (en local los respaldos siguen en un volumen; ahí se probó el script).

## Mundos que duermen (despertador)

Un mundo sin jugadores durante 15 minutos se duerme: su StatefulSet baja a 0 y Auto Mode saca el nodo vacío (unos
US$ 0,05–0,10/h menos por mundo). Cuando alguien lo elige, espera en el lobby con un cartel ("Levantando …") y entra
solo cuando el mundo responde (~1,5–2 min). El lobby nunca duerme. Lo hace un plugin propio de Velocity:
[`plugins/despertador/`](plugins/despertador/README.md).

- Interruptor por equipo: `despertador = { activo = false }` (todos los mundos arriba; por ejemplo, para el evento)
  o `inactividad_minutos`.
- Un mundo dormido no dispara `ServidorNoResponde` y `verificar` lo muestra como dormido.
- Antes de dormir un mundo, el despertador vuelve a mirar 5 s después: con dos réplicas del proxy, quien entraba por
  la otra justo cuando se cumplían los 15 min quedaba afuera con "Server closed" (k3d, 14/10/2026; corregido).
- Al despertar, la bienvenida del mundo llega una sola vez (antes, hasta 17: ver `rcon_bienvenida` en `modules/juego`).
- Con una falla de red sembrada (ruta-nat), un mundo dormido puede no despertar: el nodo nuevo no baja la imagen.
- Probado en `staff` (13/10/2026): con 3 min de prueba, los 4 mundos vacíos se durmieron y Auto Mode sacó sus 4
  nodos en ~3 min; el survival despertó en 86 s (nodo nuevo, imagen y Paper) y pasó al jugador solo.

## Agregar un mundo

1. Agregar el servidor en `servidores` (tfvars del equipo), con su CPU, memoria y disco.
2. Crear `modules/juego/valores/<nombre>.yaml` (ver `modules/juego/valores/README.md`).
3. Si debe aparecer en el lobby, sumar su NPC en `valores/lobby.yaml`.
4. `make plan apply EQUIPO=<equipo>`: Velocity lo registra y Auto Mode le crea un nodo.

## Probar en local (k3d)

`local/` usa los mismos módulos y charts que EKS, sin lo propio de AWS (Auto Mode, NLB, NACL, IAM).
El clúster tiene un nodo de sistema y un nodo de juego por servidor, con las mismas etiquetas y taints,
así que la regla de un servidor por nodo también se prueba. Publica en la laptop: Minecraft Java
`localhost:25565`, Bedrock `localhost:19132` (UDP), el mapa `http://localhost:8100` y Plan `http://localhost:8804`
(en un clúster creado antes del 13/10/2026: `k3d cluster edit mcnet --port-add "8804:8804@loadbalancer"`).

```bash
make -C infra/local cluster     # requiere k3d y ~14 GB de RAM libres (apagar el Compose de stack/)
make -C infra/local apply
make -C infra/local estado      # un servidor por nodo
make -C infra/local grafana     # http://localhost:3000; Minecraft en localhost:25565
make -C infra/local destruir
```

- **RAM**: 13,3 GiB medidos el 14/10/2026 con todo arriba y sin jugadores (cada servidor con 1,75 GiB: con 1,5, el
  survival se quedaba sin memoria desde que tiene Plan y HuskHomes), más ~0,6 GiB desde que cada proxy tiene 640 MB
  de heap en 1280 MiB ([Rendimiento](#rendimiento)); 9,5 GiB con tres mundos dormidos. Los discos (`VOLUMENES`, por defecto
  `/tmp/mcnet-k3d/volumenes`) ocupan ~2 GB más: si `/tmp` es tmpfs, también es RAM y se pierden al reiniciar.
- **Si Docker o la laptop se reinician**, los nodos de k3d pueden no volver (`NotReady`, pods trabados en
  `Terminating`): `make -C infra/local destruir cluster apply` lo recrea (~15 min). Los mundos empiezan de cero.
- `cluster` agrega el contexto `k3d-mcnet` sin cambiar el actual: los comandos de aquí lo nombran
  (`kubectl --context k3d-mcnet ...`).

Pruebas de resiliencia (matar réplicas, apagar nodos, ver alertas): `infra/local/pruebas/` (ver su README).

## Pendiente

Técnico (lo que quedó abierto después de la primera edición):

- Medir `todos` y `destruir-todos` con 5 equipos o más.
- Probar el login y la interfaz del panel con más de un organizador a la vez.
- En local (k3d) el proxy sigue con la imagen de itzg: el chart del proxy baja la imagen siempre
  (`imagePullPolicy: Always`) y k3d la tiene importada, no en un registro.
- Agones para el minijuego (autoescalado por jugadores).
- Decidir `arranque_rapido` en EKS midiendo cuánto agranda Auto Mode los nodos.
- Skyblock: cada isla nueva se arma en tres mundos (superior, infierno y fin). Limitarla a la superior abarata crearla
  con muchos jugadores, pero cambia el juego: decisión de quien organice.
