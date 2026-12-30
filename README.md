# Hackatón Minecraft · troubleshooting de red en AWS

Kit completo de una hackatón de troubleshooting de red creada por [Craftech](https://craftech.io) para su taller
interno de networking. El escenario es un cliente ficticio que opera una red de servidores de Minecraft en AWS. Cada
equipo recibe una copia reducida de esa infraestructura con fallas sembradas de a una, y cada error descubierto es un
logro. Minecraft es el decorado: las fallas son de **red** (DNS, puertos, firewall, ruteo, UDP, balanceadores).

[![Video de la hackatón (2 min, en inglés)](https://img.youtube.com/vi/4azsFanH5gA/maxresdefault.jpg)](https://youtu.be/4azsFanH5gA)

🎬 **[Video de 2 minutos (en inglés)](https://youtu.be/4azsFanH5gA)**

<!-- ARTICULO: enlace al artículo -->

> **Spoilers.** El repositorio incluye las fallas y sus soluciones
> ([`docs/03-fallas-hackaton.md`](docs/03-fallas-hackaton.md), las pistas de
> [`docs/07-guion-evento.md`](docs/07-guion-evento.md) y el código que siembra las fallas). Si vas a jugar, no lo leas.

## Para quién

- **Organizadores** que quieran montar la hackatón para su equipo: hace falta una cuenta de AWS aislada, un subdominio
  propio y alguien que sepa operar Terraform y Kubernetes.
- **Participantes** con poca o ninguna experiencia en redes. No hace falta saber Minecraft: se juega con Java o
  Bedrock, sin cuenta (`online-mode` apagado).

La primera edición fue un evento presencial de 3 horas con 5 equipos.

## Qué se aprende

El taller cubre TCP/IP, DNS, HTTP, puertos y ping/telnet, y después se repasa con filminas
([`presentacion/`](presentacion/)). Cada falla da lugar al menos a uno de esos temas: resolución DNS y registros SRV,
security groups, NACL sin estado y el orden de sus reglas, TCP contra UDP, tablas de rutas y NAT, puertos de destino
de un balanceador, reglas por nombre de un ALB, y cómo diagnosticar con `dig`, `nc`, `curl`, `kubectl`, Flow Logs y
Grafana.

Reglas de diseño del juego:

- Ningún concepto se explica antes de haberlo probado: comando, duda y recién después el nombre.
- Quien tiene más experiencia no toca el teclado: orienta a otra persona (roles rotativos).
- Gana quien mejor explica el diagnóstico, incluido el mensaje al cliente; los puntos y el tiempo desempatan.

## Cómo se juega

- Una falla por vez por equipo: 8 fallas, en un orden sorteado por equipo. La siguiente se siembra cuando se resuelve
  la anterior y el equipo respondió la explicación al cliente.
- El **validador** revisa la causa de cada falla cada unos 15 segundos, da los puntos y siembra la siguiente. Un arreglo
  cuenta en cuanto el validador lo ve funcionando; un atajo vale la mitad.
- El **canal del cliente** (`cliente.html` de cada equipo): un cliente simulado escribe según el síntoma que ven sus
  sondas, y los equipos le responden ahí para el jurado. El enlace lleva una firma por equipo.
- El **tablero** para el proyector muestra el costo acumulado de la caída de cada equipo (US$ 15 por minuto), los puntos
  y una barra de vida.

El guion del día (roles, horarios, pistas y qué hacer si algo sale mal) está en
[`docs/07-guion-evento.md`](docs/07-guion-evento.md).

## Arquitectura

Cada equipo tiene su propio servicio completo: un clúster **EKS Auto Mode** por equipo, en su propia VPC, todos en la
misma cuenta. Cómo llega el jugador y qué componentes hay:

![Arquitectura del servicio de cada equipo](docs/img/arquitectura-servicio.png)

Lo que despliega [`infra/`](infra/) para cada equipo, con la red, las zonas y los nodos:

![Infraestructura de cada equipo en AWS](docs/img/arquitectura-equipo-eks.png)

Resumen de cada equipo (detalle en [`infra/README.md`](infra/README.md)):

| Componente | Función |
| --- | --- |
| Route 53 | Una zona para toda la hackatón y, por equipo, `play.<equipo>` (NLB), `mapa.<equipo>` (ALB) y el SRV `_minecraft._tcp.<equipo>` |
| VPC `10.60.0.0/16` | Dos zonas; subredes públicas (NAT y balanceadores), privadas (nodos y pods, con NACL propia), intra (plano de control) y de datos (sin internet). Flow Logs a CloudWatch |
| NLB | Entrada del juego: TCP 25565 (Java) y UDP 19132 (Bedrock), directo a las IP de los pods del proxy |
| ALB | Mapa web (BlueMap), Grafana y Plan, con una regla por nombre y HTTPS con certificado de ACM |
| EKS Auto Mode 1.36 | AWS opera los nodos, la red de los pods, CoreDNS, el driver de EBS y el registro en los balanceadores |
| Proxy Velocity ×2 + Geyser | Punto de entrada de los jugadores; Geyser traduce Bedrock a Java |
| Servidores Paper | Lobby (×2), minijuego, PvP, survival y skyblock, cada uno en su nodo; los mundos vacíos se duermen |
| RDS for MariaDB y ElastiCache Serverless for Valkey | Permisos (LuckPerms), estadísticas (Plan) y estado compartido entre las réplicas del proxy, solo por TLS |
| Prometheus, Grafana, Loki, Alertmanager | Monitoreo del equipo ([`docs/02-monitoreo.md`](docs/02-monitoreo.md)) |
| IAM | Un usuario de consola por equipo (`mc-<equipo>-equipo`), sin claves de acceso: ve la red de toda la cuenta y solo cambia lo etiquetado con su equipo. Trabajan desde CloudShell |

La arquitectura de referencia del cliente ficticio (la versión grande, con 3 zonas y Agones) es el escenario de diseño
de [`docs/01-infraestructura.md`](docs/01-infraestructura.md).

## Cómo montarlo

Todo se opera desde [`infra/`](infra/) con `make`. Hay una sola carpeta de equipo (`infra/equipo/`): cada equipo es un
workspace de Terraform de esa carpeta.

Antes de empezar, completar con los datos propios:

| Archivo | Qué poner |
| --- | --- |
| `infra/cuenta-aws` | El ID de la cuenta de AWS de la hackatón (reemplaza `<ID_CUENTA_AWS>`). Los scripts y Terraform se niegan a operar en otra cuenta |
| `infra/compartido/hackaton.auto.tfvars` | El subdominio propio (reemplaza `minecraft.example.com`), delegado desde el DNS del dominio padre |
| `infra/ip-organizacion` | La IP pública de la organización (reemplaza `203.0.113.10`, una dirección de documentación) |
| `infra/compartido/terraform.tfvars` | Presupuesto, correos de alertas y ARN de los organizadores (copiar de `terraform.tfvars.ejemplo`; no se versiona) |
| Perfil de AWS | `PERFIL=<perfil-aws>` o `AWS_PROFILE` (por defecto, `default`) |

```bash
make -C infra                                   # lista todos los comandos
make -C infra probar                            # pruebas con proveedores simulados, sin AWS
# una vez por cuenta: requisitos, bootstrap, compartido, delegacion, visibilidad, imagen, cuotas, panel
make -C infra todos EQUIPOS="creeper enderman zombie skeleton wither"   # levanta los equipos en paralelo
make -C infra credenciales EQUIPO=todos         # contraseña de consola de cada equipo
make -C infra destruir-todos                    # al terminar
```

Paso a paso en [`infra/README.md`](infra/README.md#primer-despliegue). El **panel de la organización**
([`infra/panel/`](infra/panel/README.md), en `https://panel.<dominio>`) hace lo mismo con botones: equipos (alta,
desplegar, verificar, contraseña, archivo de acceso, destruir), fallas, el validador en una Lambda, "Comenzar el juego"
y el tablero público. Login con Cognito y MFA, solo organizadores.

Otras formas de correrlo:

- **Local en k3d** ([`infra/local/`](infra/local/README.md)): el mismo juego y monitoreo en una laptop, con pruebas de
  resiliencia.
- **Docker Compose** ([`stack/`](stack/README.md)): la red para jugar en local sin Kubernetes.

Los binarios de terceros (Paper, Velocity, plugins, el mapa del lobby) **no están en el repositorio**: los scripts
`descargar.sh` los bajan de su origen y verifican su sha256 (ver
[`infra/imagenes/`](infra/imagenes/README.md) y [`stack/externos/LICENCIAS.md`](stack/externos/LICENCIAS.md)).

## Costo estimado

Según [`infra/README.md`](infra/README.md#costo), con precios públicos de AWS en sa-east-1 (São Paulo) consultados en
octubre de 2026:

- **≈ US$ 1,12 a 1,17 por hora por equipo** encendido, con nodos spot, más el tráfico (≈ US$ 1,9 por hora si todos los
  nodos salen on-demand). En us-east-1, ≈ US$ 0,85 a 0,88.
- **≈ US$ 14 a 16 para probar todo** antes del evento (tres ciclos de prueba de un equipo y una prueba con dos).
- Durante el evento lo que más pesa es cuántas horas quedan encendidos los equipos: destruirlos al terminar.

Verificar los precios vigentes antes de presupuestar: [EKS](https://aws.amazon.com/eks/pricing/),
[EC2](https://aws.amazon.com/ec2/pricing/on-demand/), [VPC](https://aws.amazon.com/vpc/pricing/),
[ELB](https://aws.amazon.com/elasticloadbalancing/pricing/).

## Estructura

| Ruta | Qué hay |
| --- | --- |
| [`docs/01-infraestructura.md`](docs/01-infraestructura.md) | Arquitectura de referencia en AWS: red, cómputo, datos, seguridad, IaC y costos |
| [`docs/02-monitoreo.md`](docs/02-monitoreo.md) | Monitoreo: jugadores, latencia, chequeos de salud, métricas, SLO y alertas |
| [`docs/03-fallas-hackaton.md`](docs/03-fallas-hackaton.md) | Las fallas: síntoma, solución, variante por equipo, secuencia y qué mira el validador (**con respuestas**) |
| [`docs/05-escalado-vertical.md`](docs/05-escalado-vertical.md) | Runbook de escalado vertical de un servidor |
| [`docs/07-guion-evento.md`](docs/07-guion-evento.md) | Guion del día: roles, horarios, pistas y plan B (**con pistas**) |
| [`docs/img/`](docs/img/) | Diagramas (PNG y SVG editable) |
| [`infra/`](infra/README.md) | IaC: bootstrap, recursos compartidos, un clúster EKS por equipo, módulos de Kubernetes, imágenes, panel, validador, fallas, entorno local y pruebas |
| [`stack/`](stack/README.md) | La red con Docker Compose, sin Kubernetes |
| [`presentacion/`](presentacion/README.md) | La presentación del evento (reveal.js): dinámica, el cliente, accesos y la retrospectiva de cada falla |
| [`tools/`](tools/README.md) | Generadores de banners, diagramas y videos, y el panel de costo para el proyector |
| [`trofeo/`](trofeo/) | Diseños del trofeo para impresión 3D (OpenSCAD) |
| [`assets/logo/`](assets/logo/) | Mascota de Craftech |

## Autores

Diseñada y construida por Francisco De la Cruz y Agustina Wortley, en [Craftech](https://craftech.io).

## Licencia

El código está bajo la licencia [MIT](LICENSE). Los componentes de terceros conservan su licencia (ver los
`LICENCIAS.md` de `infra/imagenes/*/archivos/`, `stack/externos/` y `presentacion/fuentes/`).

El nombre, el logo y la mascota de Craftech (`assets/logo/` y donde aparezcan) no están incluidos en la licencia MIT:
son marcas de Craftech y no se pueden usar para dar a entender que Craftech respalda un derivado.

## Aviso

No es un producto oficial de Minecraft. No está aprobado por Mojang ni Microsoft ni asociado a ellos.

Los servidores se despliegan con `EULA=TRUE` (imágenes `itzg/minecraft-server`) y BlueMap con `accept-download: true`:
quien despliega acepta el [EULA de Minecraft](https://www.minecraft.net/en-us/eula). Revisarlo antes. El servidor de
Minecraft y los recursos del cliente los baja cada instalación desde Mojang; no se distribuyen aquí.
