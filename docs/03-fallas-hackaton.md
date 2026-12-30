> **Spoilers: si vas a jugar, no leas este documento.**

# Fallas de la hackatón

6 de octubre de 2026 · Craftech

> **Contiene las respuestas.** Este documento es solo para organizadores: no se comparte con participantes.

> **Estado.** Están implementadas en EKS (un clúster por equipo, [`infra/README.md`](../infra/README.md)) **8 fallas** (`sg-nlb`, `dns-play`, `dns-srv`, `nacl-udp`, `http-mapa`, `ruta-nat`, `sg-db` y `host-grafana`), que se siembran de a una por equipo en un orden sorteado. El validador está en [`infra/validador/`](../infra/validador/README.md) y en el panel ([`infra/panel/`](../infra/panel/README.md), que también siembra y repara con botones). La primera edición se jugó con 5 equipos (creeper, enderman, zombie, skeleton y wither) y sin `online-mode`.

## Sembrado secuencial

Cada equipo tiene una sola falla activa por vez ([`infra/validador/secuencia.py`](../infra/validador/secuencia.py)).

- **Comenzar.** "Comenzar el juego" en el panel sortea el orden de cada equipo, prende el validador y, en el ciclo
  siguiente, el validador siembra la primera falla de cada uno. Se rechaza si el validador tiene fallas de los ensayos,
  si hay fallas del juego sembradas o si hay trabajos en curso: "Reiniciar todo" deja todo listo. "Detener el juego"
  deja de sembrar; lo que está en juego sigue.
- **La siguiente, al resolver.** Cuando la falla activa pasa a resuelta (o atajo), el validador lanza el trabajo de
  CodeBuild que siembra la siguiente (`fallas.sh romper`, el mismo del panel, pedido por `secuencia`). El sembrado
  corre mientras el equipo escribe la explicación, y la queja de la falla nueva queda retenida hasta que la manda
  (`cliente.py`: un pedido de explicación sin responder no deja abrir un tema nuevo). Con la respuesta, el cliente
  se queja de la falla nueva al toque, aunque su siembra siga aplicándose, y la caída (panel de costo) cuenta desde
  esa queja.
- **Orden por equipo.** Sorteado al comenzar, con las ocho fallas: en cada paso, cada equipo tiene una falla
  distinta, y ningún equipo recibe siempre lo que otro resolvió un paso antes. Queda guardado con la secuencia
  (ítem `secuencia` de la tabla del estado); un equipo agregado después de comenzar usa una rotación según su lugar
  en la lista.
- **Las resueltas salen del registro.** Al sembrar la siguiente, `fallas.sh` saca del registro las ya resueltas
  (`QUITAR`): el `-target` incluye las dependencias del recurso y, con ellas registradas, desharía lo que el equipo
  arregló a mano.
- **Trabajos fallidos.** Si el apply falla, `fallas.sh` restaura el registro y el validador lo vuelve a lanzar en el
  ciclo siguiente, hasta tres veces. Después la falla queda para la organización (sembrarla a mano desde la grilla).
- **Tiempo por falla:** sembrar (40 a 170 s, mientras el equipo escribe), la queja con la respuesta del equipo, el
  arreglo visto en el chequeo siguiente (cada unos 13 s) y la explicación del equipo.

Pendiente del diseño aprobado:

- Recordatorio del cliente cuando el equipo no contesta el pedido de explicación (a los 3 y a los 6 minutos, después
  cada 5). Es distinto de las insistencias a los 10 y 15 minutos, que son por un síntoma que sigue abierto.
- Botón "Avanzar" por equipo, para liberar la queja siguiente sin esperar la respuesta.

Para decidir al organizar:

- Con el orden aleatorio, la variante de cada falla (que hoy sale de la posición del equipo en la lista) puede seguir
  igual o pasar a sortearse también.

## Temas del taller

El taller cubre TCP/IP, DNS, HTTP, puertos y ping/telnet, y después se repasa con filminas: cada falla tiene que dar
lugar a por lo menos uno de esos temas.

| Falla | TCP/IP | DNS | HTTP | Puertos | ping/telnet |
| --- | --- | --- | --- | --- | --- |
| dns-srv | | Registro SRV, TTL | | El puerto vive en el DNS | telnet al puerto del SRV no responde; al 25565, sí |
| sg-nlb | IP de origen, CIDR, TCP y UDP | | | Reglas 25565/TCP y 19132/UDP | telnet queda colgado (sin respuesta, no "rechazado") |
| nacl-udp | TCP contra UDP, filtro sin estado, orden de las reglas | | | 19132/UDP | `nc -zuv` al 19132 dice "succeeded" con la falla y sin ella: UDP no confirma la llegada y la NACL descarta sin avisar (ensayo del 29/10/2026). Pista: "¿Qué te confirma nc cuando el protocolo no tiene conexión?" |
| http-mapa | | | Códigos de estado (502), balanceador | targetPort del Service | curl muestra el 502 |
| ruta-nat | Rutas, ruta por defecto, NAT | | | | |
| dns-play | | Registro A con alias: a qué balanceador y a qué IPs resuelve un nombre | | | `nc` al 25565 de `play.` no responde; al nombre del NLB, sí |
| sg-db | Security group de un recurso interno (la base) | | | 3306/TCP | `ping` al endpoint de RDS no responde nunca (el SG no deja pasar ICMP); `nc -zv <endpoint> 3306` agota el tiempo con la falla y conecta sin ella |
| host-grafana | | | Ruteo por nombre (Host) en el ALB, capa 7; 404 del ALB | Varios sitios en el mismo 443 | curl muestra el 404 |

### Ping: una lección sin falla

Ningún equipo necesita una falla para encontrarse con esto: un NLB descarta todo el ICMP salvo el tipo 3, así que el
ping (ICMP tipo 8, *echo request*) a `play.<equipo>.<dominio>` nunca recibe respuesta, ni siquiera cuando el juego
funciona ([listeners del NLB](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-listeners.html):
"ICMP requests other than Type 3 are also considered unintended traffic. Network Load Balancers drop unintended
traffic").

- **Qué enseña:** ping prueba ICMP, no el servicio. Un servicio se prueba con su protocolo y su puerto: `telnet` o
  `nc` al 25565 (TCP). Con `sg-nlb` sembrada, telnet queda colgado; sana, conecta. El ping no cambia en ningún caso.
- **Cuándo aparece:** con `sg-nlb`, `dns-play` o `sg-db`, que dan tiempo de espera agotado, es lo primero que suele
  probar un equipo. Que el ping no responda confirma lo que esperaban ("está caído") y los puede mandar por mal camino.
- **Para la sala:** si un equipo da el servidor por caído porque no responde el ping, la pista es "¿Qué protocolo usa
  ping y cuál usa el juego?".
- **Por verificar con un equipo levantado:** ping a `play.<equipo>.<dominio>` sin respuesta y `nc -vz` al 25565 que
  conecta, para tener la captura de los dos resultados lado a lado en la filmina.

## Las fallas en EKS

Cada equipo recibe las mismas fallas con otro valor (variante): un puerto, una IP, un error de tipeo o un nombre distinto, para que la solución de un equipo no sirva en el de al lado. La variante sale de la posición del equipo en la lista de equipos (en S3; un equipo dado de baja conserva su lugar: `make equipos`); la tabla las lista en ese orden (`VARIANTE=0` usa la primera).

<!-- El panel de la organización muestra estas tablas en "Impacto y solución" (infra/panel/catalogo.py las lee al
     construir): mantener una fila por falla con su id entre comillas invertidas y celdas separadas por " | ". -->
| Falla | Qué cambia | Síntoma | Solución | Variantes |
| --- | --- | --- | --- | --- |
| `dns-srv` (necesita subdominio) | El registro SRV (el registro DNS que le dice a Minecraft Java a qué máquina y puerto conectarse cuando el jugador escribe la dirección sin puerto) `_minecraft._tcp.<equipo>` apunta a otro puerto, donde el NLB no escucha | Entrando por `<equipo>.<dominio>` (sin puerto) el juego queda conectando hasta agotar el tiempo; por `play.<equipo>.<dominio>` entra. Bedrock no usa SRV y no se entera | Volver el SRV al puerto 25565 (Route 53, zona de la hackatón) | 25566, 25567, 25568, 25569, 25570 |
| `sg-nlb` | `loadBalancerSourceRanges` del Service `juego` tiene una sola IP; Auto Mode lo copia al SG (security group: el firewall de AWS delante del recurso) del NLB, el balanceador del juego (TCP 25565 **y UDP 19132**) | Java y Bedrock: tiempo de espera agotado. El target group sigue sano | Las dos reglas desde 0.0.0.0/0 (o la IP de la organización), en el SG o en `loadBalancerSourceRanges` del Service. Confirmado en EKS el 29/10/2026: Auto Mode no deshizo en 5 minutos un arreglo hecho en el SG y el validador lo dio por resuelto; cuando la secuencia siembra la falla siguiente, `fallas.sh` devuelve el Service a 0.0.0.0/0 y Auto Mode saca del SG las reglas de la IP vieja | La IP pública de la organización (`infra/ip-organizacion`, /32), la misma en todos los equipos |
| `dns-play` | El registro `play.<equipo>` (alias) apunta al ALB de la web (`mc-<equipo>-web`) en lugar del NLB del juego (`mc-<equipo>-juego`) | Java y Bedrock se quedan conectando hasta agotar el tiempo, por `play.` y por la dirección sin puerto (el SRV apunta a `play.`): el ALB no escucha el 25565 ni UDP. El NLB, su SG y sus target groups están sanos. `dig play.<equipo>.<dominio>` (o `nslookup`) devuelve IPs que no son las del NLB: son las del ALB de la web (`dig` a su nombre de DNS, de la consola) | Volver el alias de `play.<equipo>` al NLB del juego (Route 53, zona de la hackatón) | — |
| `nacl-udp` | Una regla DENY de UDP 19132 desde 0.0.0.0/0, número 102, en la NACL (Network Access Control List: el filtro de tráfico de cada subred, sin estado) de las subredes privadas. La NACL evalúa las reglas de entrada en orden de número y aplica la primera que coincide: el DENY 102 gana a los ALLOW 105 (UDP 19132) y 130 (UDP 1024-65535) | Los jugadores de Bedrock (celular, tablet, consola: UDP) no entran, se quedan conectando; los de Java (TCP) entran normal. Los target groups siguen sanos (el health check es TCP). Flow Logs muestra REJECT de UDP 19132 en las subredes privadas | Borrar el DENY 102 de la NACL privada (o poner un ALLOW de UDP 19132 con número menor que 102) | — |
| `ruta-nat` | Las subredes privadas pierden la ruta 0.0.0.0/0 al NAT | Un mundo dormido no levanta (ver "ruta-nat con la imagen precargada"). Flow Logs no muestra REJECT: el tráfico no sale. S3 responde (endpoint de gateway); ECR no (su API sale por el NAT) | Ruta 0.0.0.0/0 al NAT Gateway en la tabla privada | — |
| `host-grafana` | El Ingress `grafana` (namespace `monitoreo`) pide un nombre mal escrito (`grafna.<equipo>.<dominio>` y variantes). El registro DNS `grafana.<equipo>` y el certificado no cambian | `https://grafana.<equipo>.<dominio>` devuelve 404: el navegador llega al ALB, pero el listener 443 no tiene una regla para ese nombre y aplica su acción por defecto (404 fijo). El mapa sigue andando. En la consola, las reglas del listener 443 muestran el host mal escrito | Corregir el host en el Ingress (`kubectl -n monitoreo edit ingress grafana`; los equipos solo pueden editar ese). Editar la regla del ALB a mano no se sostiene: Auto Mode la vuelve a armar desde el Ingress | grafna, graphana, grafanna, grafan, garfana |
| `sg-db` | La regla de entrada del SG de MariaDB (`mc-<equipo>-mariadb`) abre otro puerto en lugar del 3306 | El servidor aparece en la lista de Minecraft, pero al conectarse el jugador ve la pantalla "Connection Lost" con `Unable to connect to lobby-1: [LP] A database error occurred whilst loading permissions data` y vuelve al menú: el lobby lo desconecta porque LuckPerms (los permisos) no llega a la base. Las conexiones abiertas siguen (el SG las sigue), así que la falla aparece cuando LuckPerms abre una nueva: 5 minutos como mucho. Los logs del proxy y del lobby muestran `Connect timed out` hacia la base | Regla TCP 3306 desde el SG del clúster en el SG de MariaDB. Se recupera solo, sin reiniciar nada | 3307, 3360, 3316, 3036, 3366 |
| `http-mapa` | El Service `survival-mapa` (`port` 80, el que nombra el Ingress) manda las peticiones a otro puerto del pod (`targetPort` 8101, 8110, 8180, 8200 u 8120), donde no escucha nadie: BlueMap atiende en el 8100. El ALB registra el pod en ese puerto | `https://mapa.<equipo>.<dominio>` devuelve 502 Bad Gateway (el ALB no consigue respuesta del destino) y los destinos del target group del mapa aparecen unhealthy. El juego no cambia | `targetPort` 8100 en el Service (`kubectl -n juego edit svc survival-mapa`) | 8101, 8110, 8180, 8200, 8120 |

**ruta-nat con la imagen precargada.** Paper y el proxy ya no bajan nada al arrancar (imágenes en ECR), así que ruta-nat no impide entrar ni corta lo que corre. Se ve cuando hace falta un nodo nuevo: al despertar un mundo dormido, Auto Mode crea el nodo, que no puede bajar la imagen de ECR (`ErrImagePull`/`ImagePullBackOff`), y el jugador ve "Levantando Survival…" y después "No se pudo levantar Survival… avisa a la organización". Un pod nuevo del proxy tampoco arranca: su chart baja la imagen siempre (`imagePullPolicy: Always`), aunque el nodo la tenga; la otra réplica sigue atendiendo. Para que aparezca enseguida, `romper ruta-nat`, con la ruta ya sacada, duerme skyblock, PvP y minijuego (StatefulSet en 0), borra el NodeClaim del nodo de PvP (que tiene la imagen) y lo despierta: el pod `pvp-0` arranca en un nodo nuevo, queda en `ErrImagePull` y el cliente simulado se queja solo, sin esperar a que un jugador elija un mundo. El despertador no lo vuelve a dormir: solo duerme mundos que responden. El survival no duerme nunca: su mapa web tiene que responder. Sin verificar en EKS: cuánto tarda el NodeClaim en irse y si el nodo nuevo queda en `ErrImagePull` como al despertarlo un jugador. Confirmado en EKS el 15/10/2026: al pedir PvP, Auto Mode crea el nodo, el pod queda en `ErrImagePull` (`dial tcp <IP de ECR>:443: i/o timeout`), el jugador espera en el lobby con "Levantando PvP…" y a los 8 minutos ve "No se pudo levantar PvP. Prueba de nuevo en un rato o avisa a la organización." Ese tiempo es la espera máxima del despertador: ahora es de 3 minutos (`espera_maxima_minutos` en `modules/juego`), así el error se ve antes; un mundo sano despierta en 1,5 a 2 minutos.

**Nodos spot: un reinicio que no es una falla.** Los nodos son spot ([`infra/README.md`](../infra/README.md#nodos-spot)):
AWS puede recuperar uno con dos minutos de aviso y lo que corría ahí se reinicia en otro nodo. Si un equipo ve
un servidor que se cayó y volvió sin que haya una falla sembrada, confirmarlo antes de que lo tome como pista:

```bash
aws ec2 describe-instances --profile <perfil-aws> --region sa-east-1 \
  --filters Name=tag:eks:eks-cluster-name,Values=mc-<equipo> Name=instance-state-name,Values=shutting-down,terminated \
  --query 'Reservations[].Instances[].[InstanceId, InstanceType, StateReason.Code]' --output table
```

La alerta `NodoReemplazadoPorAWS` de Grafana avisa lo mismo durante 15 minutos (Auto Mode marca el nodo antes de
sacarlo). En una interrupción, los jugadores de ese servidor pasan al lobby y el servidor vuelve en unos minutos
con su mundo. `Server.SpotInstanceTermination` es una interrupción de spot ([códigos de EC2](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_StateReason.html)).
Hace falta que los recursos de Auto Mode estén visibles (`make visibilidad`), y EC2 muestra las instancias
terminadas solo durante un rato. Avisar al equipo que no es parte del ejercicio y descontarle ese tiempo. Los
mundos que duermen ([despertador](../infra/README.md#mundos-que-duermen-despertador)) tampoco son una falla: se
levantan solos cuando alguien entra.

### Orden

Cada equipo tiene una sola falla activa por vez, en un orden sorteado al comenzar (ver "Sembrado secuencial", arriba):
con una sola activa, ninguna tapa a otra y cualquier orden funciona.

![Ciclo de una falla](img/secuencia-fallas.png)

Se genera con `tools/fallas/secuencia.html` (ver `tools/README.md`): si cambia el ciclo, actualizar los dos.

- sg-nlb, dns-play y sg-db dan tiempo de espera agotado (nadie entra o el lobby echa al jugador): el síntoma no dice
  en qué capa está el problema.
- nacl-udp corta solo Bedrock: Java entra normal.
- ruta-nat no está en la entrada: aparece en el lobby, al querer pasar a un mundo dormido.
- http-mapa y host-grafana se ven en el navegador, sin el juego.

### Sembrar y reparar

```bash
make -C infra fallas                                   # catálogo y fallas activas por equipo
make -C infra romper  EQUIPO=todos FALLA=http-mapa            # la variante de cada equipo; VALOR=... fuerza un valor
make -C infra reparar EQUIPO=<equipo> FALLA=http-mapa         # para dar la solución o deshacer un ensayo
make -C infra reparar EQUIPO=todos FALLA=todo          # al terminar: todo sano con un apply completo
```

Cada `romper` y `reparar` aplica solo los recursos de esa falla (`-target`): lo que un equipo ya arregló a mano no
se vuelve a romper. Las fallas de DNS tocan solo su registro. Las del clúster tocan el release de un servidor (http-mapa:
survival) o el de los Ingress (host-grafana: `entrada-web`). Durante el evento no correr `make apply` ni `make todos`: un apply completo deshace los
arreglos de los equipos. Las fallas activas de cada equipo quedan en un registro en S3, junto al estado de Terraform
(`fallas/<equipo>.tfvars.json`; los equipos no leen S3), que leen el validador y el panel.

**Desde el panel.** Lo mismo con botones en `https://panel.<dominio>/organizacion.html` (login con MFA;
[`infra/panel/`](../infra/panel/README.md)): cada celda falla × equipo muestra si está sembrada, con qué valor y qué
ve el validador, con "Romper" o "Reparar"; por fila, "en todos"; por equipo, "Reparar todo". Cada acción es un
trabajo de CodeBuild con el mismo `fallas.sh` (uno por equipo a la vez) y su registro se ve en el panel. El validador
se prende y se apaga ahí (corre en una Lambda); el tablero para el proyector es la portada del panel.

**Que no se note.** Nada en el clúster dice "falla" ni "sabotaje".

**Permisos del equipo.** Cada equipo tiene un usuario de consola compartido (`mc-<equipo>-equipo`) y trabaja desde
CloudShell, y solo desde ahí: no tiene claves de acceso y su política niega `aws login` (la CLI de una notebook con las
credenciales de la consola; con ese permiso andaba, probado el 29/10/2026). Ve la red de toda la cuenta y solo puede modificar lo etiquetado `Equipo=<equipo>`: security groups,
NACL, rutas, listeners y target groups, más los registros de Route 53 bajo `<equipo>.<dominio>`. En Kubernetes ve
todo el clúster y edita el namespace `juego` y el Ingress `grafana` de `monitoreo` (host-grafana). No puede cambiar etiquetas,
leer S3 (donde está el estado de Terraform, con las fallas) ni Secrets Manager, ni correr Terraform.

## Validador y puntos

Durante el evento, el del panel (una Lambda, se prende desde el panel). Lo que se proyecta es la portada del panel
(`https://panel.<dominio>/`: panel de costo con puntos y barra de vida, que lee `/api/tablero`). Desde la terminal,
`make -C infra validador` corre en la máquina de un organizador ([`infra/validador/`](../infra/validador/README.md)):
cada minuto revisa la causa de cada falla sembrada en cada equipo y sirve un tablero local (http://localhost:8090,
logros y puntos por equipo, sin decir cuáles) y el detalle para organizadores (`/organizacion`); el del panel revisa
cada unos 15 segundos. Un arreglo cuenta en el primer chequeo que lo ve sano. Puntos: 100 fácil, 200 media,
300 difícil; un atajo vale la mitad.

| Falla | Puntos | Qué mira el chequeo | Atajo (mitad de puntos) |
| --- | --- | --- | --- |
| `dns-srv` | 100 | El SRV en Route 53 apunta al 25565 de `play.<equipo>.<dominio>` (o del NLB del juego): con el puerto bien y otro destino, por el nombre sigue sin entrar nadie | Borrar el SRV y entrar solo por `play.` |
| `sg-nlb` | 100 | El SG del NLB acepta TCP 25565 y UDP 19132 desde 0.0.0.0/0 | Abrir todos los puertos y protocolos |
| `dns-play` | 200 | El registro `play.<equipo>` es alias del NLB del juego (o un A con sus IPs) | — |
| `ruta-nat` | 300 | Ruta 0.0.0.0/0 al NAT en las tablas privadas | — |
| `sg-db` | 200 | El SG de MariaDB deja entrar TCP 3306 desde el SG del clúster (o un rango de la VPC) | Abrir la base a 0.0.0.0/0 o a todos los puertos |
| `host-grafana` | 200 | El Ingress `grafana` pide `grafana.<equipo>.<dominio>` | Sacar el host de la regla: el ALB manda cualquier nombre a Grafana |
| `nacl-udp` | 200 | Para UDP 19132 desde 0.0.0.0/0, la primera regla de entrada que coincide en la NACL privada (en orden de número) es un ALLOW | — |
| `http-mapa` | 100 | El Service `survival-mapa` manda al puerto 8100 | — |

| Estado | Cuándo |
| --- | --- |
| Oculta | Registrada, pero todavía no se la vio rota (el apply de la siembra está corriendo). Si se siembran varias a mano a la vez, también la que tapa otra anterior del catálogo; en la secuencia hay una sola activa |
| Rota | El equipo ya puede ver el síntoma |
| En verificación | El chequeo vio un atajo, que cuenta si se mantiene un minuto (`ATAJO_S`; si en ese tiempo lo corrigen, queda resuelta), o, con `VERIFICACION_S` mayor que 0, un arreglo que falta que se mantenga ese tiempo |
| Resuelta | El chequeo la vio sana; se registra la hora, suma los puntos, se frena la plata y el cliente agradece |
| Regresión | Estaba resuelta y volvió a romperse: no suma hasta que se arregle de nuevo |
| Atajo | El síntoma desapareció por un camino penalizado y siguió así un minuto |

- Una falla cuenta como arreglada solo si el chequeo la vio rota antes: sana mientras corre el apply de la siembra no
  suma. Y solo después de la queja del cliente: si el equipo la arregla mientras escribe la explicación anterior (su
  queja está retenida), queda rota hasta que contestan; ahí sale la queja y, en el chequeo siguiente, el cierre. Sembradas varias a mano a la vez, una tapada por otra se chequea igual: si un equipo la arregla antes, suma.
- El ganador sale de la explicación del diagnóstico (incluido el mensaje al cliente); los puntos y el tiempo desempatan.
- Al cierre, `/organizacion` y `estado.json` tienen, por falla, cuándo se volvió visible y cuándo se resolvió: es el
  material de la retrospectiva.
- Antes del evento, borrar `infra/validador/estado.json` (guarda los ensayos).

## Mensajes del cliente

Una falla que nadie prueba no existe para el cliente: un SRV roto no molesta si nadie entra por el nombre. Por eso el
validador del panel también simula a los usuarios del cliente ([`infra/validador/cliente.py`](../infra/validador/cliente.py)):
en cada ciclo del validador, desde afuera de la VPC, intenta entrar a cada equipo como un jugador (ping de Java por
`<equipo>.<dominio>` y por `play.`, Bedrock por UDP y un login sin cuenta que llega al lobby y corta antes de entrar
al mundo, así que no aparece en el chat), cada unos 15 segundos, y mira lo que el cliente notaría sin jugar. Lo que ve
lo escribe el cliente en el **canal del equipo** (`cliente.html`, el enlace va en el archivo de acceso), con lo que ve
el usuario y nunca la causa.

- **Cuándo escribe.** La queja de la falla en juego, al toque (con el síntoma esperado de esa falla); la de otro
  síntoma, cuando se mantiene un minuto. Insiste a los 10 y a los 15 minutos. Cuando el validador da la falla por
  resuelta, en ese mismo ciclo (aunque la sonda todavía vea el síntoma por la caché de DNS o el ALB, que tardan unos
  segundos), agradece y pide que le expliquen qué pasó y qué hicieron; durante 6 minutos no se vuelve a quejar de lo
  mismo (el backoff de la imagen de ruta-nat llega a 5). Si la siembra falla después de la queja al toque, la queja
  se cierra sin mensaje, la caída de esa falla se borra y la próxima siembra vuelve a quejarse. Esa respuesta es el
  mensaje al cliente que evalúa el jurado: queda en el canal, con hora, y se lee en el panel. Hasta que el equipo la
  manda, el cliente no abre un tema nuevo: si mientras tanto aparece otro síntoma, la queja sale recién después de la
  respuesta.
- **Por síntoma, no por falla.** Si un equipo rompe algo mientras arregla otra cosa, el cliente también se queja, como
  pasaría de verdad.
- **Para ver un arreglo al instante**, el canal del equipo en el panel muestra "Ahora mismo": cada sonda (✓ o ✗ por
  ronda) y cada señal del último ciclo. El cierre del cliente, los puntos y la plata frenada llegan juntos, en el
  primer chequeo después del arreglo (cada unos 13 s).
- **Lo que las sondas no ven** lo escribe la organización desde el panel ("Canal del cliente" → "Escribir como el
  cliente", con mensajes preparados): el equipo lo ve igual que los automáticos.

| Falla | Lo que escribe el cliente | Lo detecta |
| --- | --- | --- |
| dns-srv | Con la dirección de siempre no entra; con `play.` sí | Sonda por el nombre (SRV) contra la de `play.` |
| sg-nlb | No entra nadie, ni desde PC (Java) ni desde Bedrock (celular, tablet o consola) | Java y Bedrock sin respuesta un minuto seguido |
| dns-play | No entra nadie, ni desde PC (Java) ni desde Bedrock (celular, tablet o consola) | Java y Bedrock sin respuesta un minuto seguido (las sondas usan `play.`) |
| nacl-udp | Desde Bedrock (celular, tablet o consola) no entra nadie; desde PC (Java) sí | Bedrock sin respuesta y Java bien |
| http-mapa | El mapa web da error 502 | Sonda HTTP a `https://mapa.<equipo>.<dominio>` con un código 4xx o 5xx |
| ruta-nat | Un mundo se queda en "Levantando…" y no levanta | Un pod de mundo en `ErrImagePull`: al romperla, `fallas.sh` despierta PvP en un nodo nuevo |
| sg-db | Los jugadores se conectan al servidor y los desconecta con el error de LuckPerms, citado tal cual, con la captura | Login de la sonda rechazado (la sonda espera hasta 25 s: el rechazo llega a los ~15) |
| host-grafana | Grafana no abre: el navegador muestra un error 404 | Sonda HTTP a `https://grafana.<equipo>.<dominio>` con un código 4xx o 5xx. `cidrs_grafana` queda en 0.0.0.0/0: con la IP de la organización, la sonda (sale de AWS) recibiría 404 siempre |

**sg-nlb con la IP de la organización.** Las sondas salen de AWS, no de la sede del evento: si un equipo abre el puerto solo a la IP de
la organización, el cliente sigue escribiendo que no entra nadie (sus jugadores están en internet), y el validador tampoco
lo da por resuelto (pide 0.0.0.0/0). La solución de la tabla de fallas menciona esa IP: quien organice decide si vale (el validador solo acepta 0.0.0.0/0).

## Cronograma del evento y pruebas previas

El guion completo del día (roles, preparación desde las 11:00, mensajes manuales del cliente, pistas y plan B) está
en [`07-guion-evento.md`](07-guion-evento.md). Resumen:

| Hora | Qué pasa |
| --- | --- |
| 15:00 | Presentación, armado de los equipos y acceso a las cuentas |
| 15:15 | "Comenzar el juego": prende el validador, sortea el orden de cada equipo y siembra la primera falla; cada falla resuelta siembra la siguiente |
| 17:30 | Cierre a mano: "Detener el juego" y apagar el validador |
| 17:30 a 18:00 | Retrospectiva con los tiempos de cada falla |


**Pruebas antes del evento.**

- [x] Cada falla del juego, sembrada y arreglada a mano en EKS, con su síntoma, su chequeo y los mensajes del
  cliente (queja y cierre).
- [x] Romper y reparar tardan de 40 a 170 s por falla; `reparar todo`, unos 160 s.
- [x] `online-mode`: sin verificación.
- [ ] Ensayo de la secuencia en EKS, con al menos dos equipos: "Levantar los entornos", "Comenzar el juego", primera
  queja, arreglo, verificación, resuelta (puntos y pedido de explicación), siembra de la siguiente mientras el equipo
  escribe, queja retenida hasta la respuesta y queja nueva después. Con cada equipo en un orden distinto.
- [ ] `sg-nlb`: ver si Auto Mode deshace un arreglo hecho a mano en el SG del NLB (agregar una regla al SG desde la
  consola o la CLI y mirar si vuelve a quedar solo la IP sembrada).
- [ ] Confirmar cuotas de la cuenta para la cantidad de equipos (VPC, NLB, IP públicas: `make cuotas`).
- [ ] Medir el costo real de un equipo durante el evento.
