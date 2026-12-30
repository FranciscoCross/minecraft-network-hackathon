# Pruebas de resiliencia (clúster local k3d)

Cada prueba rompe algo a propósito y mide el efecto. `./todas.sh` las corre en orden (o `./todas.sh 1 3`).
`mcping.py` es un ping del protocolo de Minecraft sin dependencias, para medir cortes de medio segundo;
`bedrockping.py` hace lo mismo para Bedrock (ping de RakNet por UDP).

| # | Qué rompe | Qué se espera | Resultado (2026-10-08) |
| --- | --- | --- | --- |
| 1 | Una de las 2 réplicas del proxy | Ningún ping a `localhost:25565` falla | 120 pings, 0 fallidos; la réplica vuelve sola |
| 2 | Una de las 2 réplicas del lobby | El Service `lobby` sigue respondiendo | 176 pings, 1 fallido (0,5 s, en el instante del borrado); la réplica vuelve en ~80 s |
| 3 | El survival (una sola réplica) | Guarda el mundo al recibir SIGTERM, vuelve solo y lo guardado persiste | Termina en 2 s, vuelve en ~40 s (~20 s desde el 9/10, con arranque rápido), la marca sigue en el mundo |
| 4 | Apaga el minijuego 3 min | `ServidorNoResponde` pasa a *firing* y se apaga al volver | *pending* al minuto, *firing* a los 2,5 min, se apaga al volver |
| 5 | Apaga el nodo de `lobby-1` (como perder una instancia) | Medir cuánto tiempo el Service sigue mandando al pod muerto | Kubernetes tarda ~55 s en marcar el nodo; en ese lapso falló el 9 % de los pings (cortes de hasta 8 s) |
| 6 | Satura el survival y lo escala a mediano | Alerta, recomendación del VPA, mudanza de nodo con el disco y mundo intacto | OOMKilled en chico (alertas en *firing*); escalado: 67 s sin responder (15 s con arranque rápido), mundo intacto, memoria 98 % → 69 %, CPU frenada 100 % → 0 % |
| 7 | Vuelve el survival a un backup | Vuelve lo que había al hacer el backup, desaparece lo posterior, el backup no trae secretos | 44 s sin servidor; las dos marcas como se esperaba (2026-10-09) |
| 8 | Servicios además de Java | Bedrock por UDP, mapa por HTTP, LuckPerms en MariaDB sincronizado entre servidores, logs en Loki | Todo OK (2026-10-09) |

Herramientas: `carga.sh` (carga sin clientes), `escalar.sh` (escalado vertical), `restaurar.sh` (volver a un
backup; también en EKS con `CTX=<contexto>`, donde baja el respaldo de S3) y el procedimiento en
[`docs/05-escalado-vertical.md`](../../../docs/05-escalado-vertical.md).

## Lo que encontraron y se corrigió

- **Las alertas no se cargaban** (prueba 4): kube-prometheus-stack solo toma las PrometheusRule con su
  etiqueta `release`. Se agregó `ruleSelectorNilUsesHelmValues = false`. En EKS habría pasado lo mismo.
- **Un nodo caído deja al lobby a medias ~1 min** (prueba 5): el plano de control tarda en marcar el nodo
  y en EKS ese tiempo no se puede configurar. Defensa en Velocity: cada réplica del lobby es un servidor
  propio (`lobby-0`, `lobby-1`, con un Service por réplica) y `try = ["lobby-0", "lobby-1"]` con
  `connection-timeout = 2000`: si la primera no contesta, el jugador entra por la segunda. Hay que
  verificarlo con un cliente real (el ping no pasa por el login).
- **Los cambios de configuración no llegaban a los pods**: un ConfigMap nuevo no reinicia nada. Ahora el
  proxy y los servidores llevan una anotación con el hash de su configuración y se renuevan solos.

- **El disco del mundo quedaba atado a un nodo** (prueba 6): con el `local-path` de k3s un servidor no
  podía mudarse a un nodo más grande y quedaba `Pending`. El clúster local usa ahora una StorageClass
  `compartido` (hostPath sobre un directorio montado en todos los nodos), como EBS que se mueve de nodo.
- **Volver atrás de un escalado fallido no alcanzaba**: un StatefulSet no reemplaza un pod `Pending`; hay
  que borrarlo a mano. Quedó en el runbook y en el mensaje de `escalar.sh`.
- **El heap fijo en 70 % llevaba a OOM en contenedores chicos**: la memoria fuera del heap es casi fija
  (450 a 650 MB). El porcentaje ahora es por perfil (50 % en el chico local).
- **El generador de carga apagaba el servidor**: 256 chunks nuevos en un comando bloquean el tick más de
  60 s y el watchdog de Paper lo cierra (código 70). Ahora carga de a 16 chunks con pausas.

- **Arranque lento: 52 s sin servidor en cada reinicio** (2026-10-09). Medido por partes: ~20 s de
  preparación de la imagen (consultas a la API de Paper, a cada plugin y a GitHub, y 7 JVM auxiliares),
  ~18 s de Paper frenado a 1 núcleo, y la sonda de "listo" del chart, que no mira antes de los 30 s.
  Cambios: imagen propia con Paper, plugins y configuraciones adentro (`infra/imagenes/paper/`), CPU
  doble solo durante el arranque (kube-startup-cpu-boost, con `-XX:ActiveProcessorCount` fijado al
  perfil para que la JVM no quede con hilos de más) y sondas sin ese retraso. Resultado: **18 a 22 s**
  sin servidor al reiniciar y **15 s** al escalar a mediano (antes 67 s).
- **La imagen se pedía al registro en cada arranque**: el chart trae `pullPolicy: Always`. Con la imagen
  local, los pods quedaron en `ImagePullBackOff` (y hubo que borrarlos a mano, como dice el runbook).
  Ahora `IfNotPresent`, que además evita una consulta al registro por arranque en EKS.

- **Los backups llevaban secretos** (prueba 7): el tar incluía `.rcon-cli.env`, `server.properties` y
  `paper-global.yml` (contraseña de RCON y secreto de Velocity). Ahora se excluyen; la imagen los
  regenera al arrancar. Los backups anteriores al 9/10 todavía los tienen (se borran solos a los 7 días).
- **Nunca se había probado restaurar**, y el script de la imagen (`restore-tar-backup`) solo actúa con el
  disco vacío. `restaurar.sh <servidor> [backup]` apaga el servidor, aparta el mundo actual como
  `world.antes-<fecha>`, extrae el backup y lo vuelve a levantar.
- **Alerta `NodeMemoryMajorPagesFaults` disparada en todos los nodos**: en k3d los nodos comparten el
  kernel de la laptop y node-exporter ve su swap. Desactivada solo en local.

- **Bedrock no respondía desde la laptop aunque andaba adentro** (prueba 8): el balanceador de k3d
  repartía el UDP entre los 7 nodos y el receptor del Service solo corre en `server-0`. Con TCP nginx
  descarta el nodo que rechaza; con UDP no se entera. `cluster.sh` publica ahora los puertos solo hacia
  `server-0`. Es el mismo tipo de falla que se puede sembrar en el NLB.
- **El chart del proxy falla con un puerto extra sin `ingress`**: se declara deshabilitado.

## Lo que todavía no cubre

- La caída de un nodo con un servidor de una sola réplica (survival, minijuego, skyblock): en local no hay
  nodo libre para reprogramarlo. En EKS lo resuelve Auto Mode creando un nodo nuevo; probarlo allá.
- Un login real (necesita cliente de Minecraft 26.2).
