# panel/

Panel de la organización, sin servidores: agrega, despliega, verifica y destruye equipos; siembra y repara fallas en
todos con botones; con "Comenzar el juego", las siembra de a una por equipo; muestra con el validador si cada una
sigue rota o ya la arreglaron, y publica la portada para el proyector (panel de costo con puntos y barra de vida). Usa los mismos `infra/fallas.sh`, `make` y chequeos de `infra/validador/` que la terminal: lo que se hace
en un lado se ve en el otro (la lista de equipos y el registro de fallas están en S3, ver `comun.sh`).

Cada falla del panel tiene un desplegable **Impacto y solución** con lo que se tiene que ver al sembrarla, qué
cambia, cómo se arregla, qué mira el validador, el atajo y sus puntos, y el cuadro de "Romper" repite el síntoma: sirve
para validar una falla en vivo. Sale de las tablas de `docs/03-fallas-hackaton.md` (`catalogo.py`, al construir), así
que lo que se corrija en la guía llega al panel con el próximo `make panel`.

| Página | Para qué |
| --- | --- |
| `https://panel.<dominio>/` | Portada para el proyector ([`tools/panel/`](../../tools/panel/index.html)): por equipo, caída acumulada en US$, puntos y barra de vida, sin decir qué fallas. Lee `/api/tablero` cada 15 s. También en `costo.html` |
| `https://panel.<dominio>/organizacion.html` | Panel (login con MFA): "El evento" (levantar los entornos, reiniciar todo, comenzar y detener el juego), equipos (agregar, desplegar, verificar, mostrar y renovar la contraseña de consola, destruir), grilla falla × equipo con su estado, romper y reparar (por equipo o en todos), "reparar todo", el canal del cliente de cada equipo, el validador (prender y apagar) y los trabajos con su registro |
| `https://panel.<dominio>/cliente.html#<equipo>.<firma>` | Canal del cliente de un equipo: lo que escribe el cliente simulado y las respuestas del equipo. El enlace va en el archivo de acceso; sin la firma no abre |

```bash
make -C infra panel                          # construir.sh + apply (después de compartido; los equipos, de equipos.txt)
make -C infra panel-usuario EMAIL=<correo>   # un organizador: Cognito le manda la contraseña temporal
make -C infra panel-destruir                 # antes de destruir compartido (tiene los roles del panel)
```

## Equipos

La lista vive en `s3://<bucket del estado>/equipos.txt` (formato de `equipos.txt`; la usan el panel, el validador,
`todos.sh` y `fallas.sh`). Desde la terminal: `make equipos`, `make equipo-alta EQUIPO=x` y `make equipo-baja EQUIPO=x`.
`infra/equipos.txt` solo se usa si S3 no tiene lista.

| Acción | Qué hace | Tarda |
| --- | --- | --- |
| Agregar | Alta al final de la lista (o reactiva uno dado de baja, en su lugar) | al instante |
| Desplegar | `cuotas.sh` para ese equipo (corta si no entra en VPC, IP elásticas, balanceadores o vCPU), `make plan apply` y la contraseña de consola | ≈ 25 min |
| Detalle | Todo lo de un equipo desplegado para validarlo: chequeos en vivo (Java y Bedrock por el nombre y por el NLB, DNS, mapa, Grafana), direcciones para jugar, mapa, Grafana y Plan, registros DNS, endpoints de RDS y Valkey, kubeconfig y los botones de la consola y del admin de Grafana | ≈ 5 s |
| Descargar acceso | Un archivo HTML por equipo (`hackaton-<equipo>.html`, o de todos los desplegados) para mandarle: cómo jugar, la consola con usuario y contraseña, CloudShell, kubectl, Grafana (visor), el mapa y qué pueden tocar, sin fallas ni soluciones. El admin de Grafana va solo si se marca (no recomendado). Lo arma el navegador con lo que devuelve la API: no queda guardado en otro lado | ≈ 5 s |
| Verificar | `make verificar` (el resultado, en el registro del trabajo) | ≈ 3 min |
| Mostrar contraseña | La de consola del equipo, o la del admin de Grafana desde el Detalle: la lee de Secrets Manager en el momento (queda en el registro de la API quién la miró, sin la contraseña) | al instante |
| Contraseña nueva | `make credenciales`: la que se repartió deja de servir | ≈ 1 min |
| Aplicar de nuevo | `make plan apply` sobre uno ya desplegado: deshace fallas y arreglos (durante el evento, no) | ≈ 5 min |
| Destruir | `make destruir` (vaciar, destroy y búsqueda de restos), registro de fallas vacío y baja | ≈ 15 min |
| Dar de baja | Solo uno sin desplegar (si tiene clúster, Destruir) | al instante |

Un equipo dado de baja conserva su lugar en la lista: la posición fija la variante de cada falla, y quitarlo movería
la de los que siguen. Quedan fuera del panel los pasos únicos: `bootstrap`, `compartido`, `make imagen` (construye las
imágenes con Docker) y el propio panel (`make panel`).

## Canal del cliente

El validador también simula a los usuarios del cliente ([`../validador/cliente.py`](../validador/cliente.py)): cada
minuto intenta entrar a cada equipo desde afuera (Java por el nombre y por `play.`, Bedrock y un login que llega al
lobby sin entrar al mundo) y mira lo que el cliente notaría sin jugar (reinicios, lentitud, respaldos, métricas,
disco). Cuando un síntoma se mantiene un minuto, el cliente escribe en el canal del equipo; insiste a los 10 y a los
15 minutos y, cuando el validador da la falla por resuelta, pide que le expliquen qué pasó. Hasta que el equipo
contesta, no se queja de un síntoma nuevo.
La queja de la falla en juego sale al toque, con la siembra; el cierre, en el primer ciclo que ve el arreglo: el
Scheduler llama a la Lambda cada minuto y cada invocación corre ciclos de unos 10 s cada 13 s. Qué mensaje sale con cada falla está en
[`docs/03-fallas-hackaton.md`](../../docs/03-fallas-hackaton.md#mensajes-del-cliente).

- **Los equipos** abren su canal con el enlace del archivo de acceso y responden ahí: es el mensaje al cliente que
  lee el jurado. Solo ven los mensajes, sin qué síntoma los disparó ni quién de la organización escribió.
- **En el panel**, cada columna de la grilla tiene un indicador (quejas abiertas y si el equipo no respondió el último
  mensaje) que abre el canal: quejas abiertas con su hora, la conversación con el síntoma de cada mensaje automático,
  y "Escribir como el cliente" con mensajes preparados para lo que las sondas no ven. "Canal del cliente" en la tabla de equipos abre lo mismo. **"Ahora mismo"** muestra lo que vio el último
  ciclo (cada sonda, ✓ o ✗ por ronda, y cada señal del clúster): sirve para ver si un arreglo funcionó en el minuto
  siguiente, sin esperar el cierre.
- **Avisos para los equipos**: en su canal, "Activar avisos" hace sonar un tono y, con la pestaña oculta, muestra una
  notificación del navegador cuando escribe el cliente; el título de la pestaña cuenta los mensajes sin leer.
- **Solo con el validador prendido**: las sondas corren en su ciclo. "Reiniciar todo" también vacía los canales.
- **Ensayado en EKS el 21/10/2026** con staff, con el catálogo de fallas anterior: cada falla con su queja y su cierre, los mensajes de la organización,
  las respuestas del equipo (solo con su firma), "Ahora mismo" y una falla que vuelve después de cerrada ("Volvió a
  pasar lo mismo que antes…"). Los avisos se probaron con audio y notificaciones simulados. La secuencia (retener la
  queja hasta la respuesta y sembrar la siguiente) no está ensayada en EKS.

## Secuencia del juego

"Comenzar el juego" (POST `/api/secuencia`) sortea el orden de cada equipo, lo guarda en el ítem `secuencia` de la
tabla y prende el validador. Desde ahí, el validador siembra una falla por vez por equipo: la primera en el ciclo
siguiente y cada una de las demás apenas la anterior queda resuelta, con un trabajo de CodeBuild pedido por
`secuencia` ([`validador/secuencia.py`](../validador/secuencia.py), detalle en
[`docs/03`](../../docs/03-fallas-hackaton.md#sembrado-secuencial)). La columna de cada equipo muestra cuántas resolvió
y cuál tiene en juego. Comenzar exige el estado reiniciado, ninguna falla del juego sembrada y ningún trabajo en curso.

"Reiniciar todo" (POST `/api/estado/reiniciar`) deja todo listo para Comenzar: apaga el validador, lanza "reparar
todo" (apply completo, deshace también lo que tocaron) en cada equipo activo con clúster y borra el estado del
validador, la secuencia, las penalizaciones y los canales. El borrado espera a que el validador termine el ciclo en
curso: antes de cada ciclo, la Lambda mira si el programador sigue prendido y avisa en la tabla (ítem `validador`)
cuándo empieza un ciclo y cuándo se detiene; la API espera ese aviso hasta 16 s. Si no llega (un ciclo trabado), el
panel vuelve a pedir el borrado, sin reparar, pasado el timeout de la Lambda (150 s). Un equipo con un trabajo en
curso queda sin reparar y el panel lo avisa. "Reparar todo" importa al estado la ruta 0.0.0.0/0 al NAT si el equipo
la creó desde la consola al arreglar ruta-nat (si no, el apply falla con `RouteAlreadyExists`).

## Cómo funciona

```text
navegador ─ CloudFront ─┬─ S3 (sitio/)                          portada e interfaz del panel
                        └─ /api/* ─ API Gateway HTTP ─ Lambda api.py
                                     (JWT de Cognito, salvo el     ├─ CodeBuild: infra/fallas.sh romper|reparar <equipo> <falla>
                                      tablero y el canal, que      ├─ DynamoDB: estado del validador, secuencia y canales
                                      pide la firma de KMS)        ├─ S3 (estado de Terraform): registro de fallas
                                                                   └─ Scheduler: prende o apaga el validador
EventBridge Scheduler (cada minuto, apagado por defecto) ─ Lambda del validador (ciclos cada 13 s) ─┬─ EKS y APIs de AWS (solo lee)
                                                                                 ├─ sondas a la entrada de cada equipo
                                                                                 ├─ CodeBuild: la falla que sigue
                                                                                 └─ DynamoDB: mensajes del cliente
```

| Archivo | Qué hace |
| --- | --- |
| `main.tf` | Bucket del sitio y de la fuente para CodeBuild y tabla de DynamoDB |
| `sitio.tf` | CloudFront (sitio en S3 con OAC y `/api/*` hacia API Gateway), certificado de ACM en us-east-1 y registros DNS de `panel.<dominio>` |
| `acceso.tf` | Cognito: usuarios solo para organizadores, MFA obligatorio (app de autenticación) y login administrado con PKCE |
| `api.tf` | Lambda `api.py` y API Gateway HTTP con el autorizador JWT de Cognito |
| `canal.tf` | Clave HMAC de KMS que firma el enlace del canal de cada equipo (no sale de KMS ni se guarda nada por equipo) |
| `validador.tf` | Lambda del validador y del cliente simulado (rol de compartido; ciclos cada `PERIODO_S`, con una ronda de sondas), el programador cada minuto y sus permisos; el protocolo de Java del login de la sonda sale de `protocolos_java` según la versión de Paper |
| `ejecutor.tf` | CodeBuild `mcnet-fallas` (corre `fallas.sh` con el rol de compartido) y sus permisos |
| `buildspec.yml` | El trabajo de CodeBuild: instala Terraform y kubectl con versión y sha256 fijos y corre `tarea.sh` |
| `tarea.sh` | Lo que corre cada trabajo según la acción: `fallas.sh` (romper, reparar) o `make` (desplegar, verificar, credenciales, destruir) |
| `catalogo.py` | Suma al catálogo de `fallas.sh` el síntoma, la solución, el chequeo, el atajo y las notas de cada falla, de `docs/03-fallas-hackaton.md` |
| `construir.sh` | Arma `build/`: la fuente (`infra/` y `stack/plantillas` como están, sin lo ignorado por git), el catálogo de fallas y kubectl para la Lambda |
| `lambda/` | `api.py` (la API) y `validador_lambda.py` (un ciclo del validador y del cliente simulado por invocación) |
| `sitio/` | Panel (`organizacion.html`, `panel.js`) y canal del cliente (`cliente.html`, `cliente.js`), sin bibliotecas. La portada es el panel de costo con los puntos ([`tools/panel/`](../../tools/panel/index.html), `sitio.tf`) |
| `tests/` | `terraform test` con el proveedor simulado y pruebas de la API con boto3 simulado (`make probar`; las del cliente simulado están en `../validador/tests/`) |

Detalles que importan:

- **Un trabajo por equipo a la vez.** Dos applies sobre el mismo equipo chocan en el candado del estado de Terraform:
  la API no larga otro si el equipo ya tiene uno en curso (lo dice en el panel). "En todos" larga uno por equipo, en
  paralelo. Cada trabajo tarda de 1 a 4 minutos (los tiempos de cada falla están en `docs/03-fallas-hackaton.md`).
- **Mismo acceso desde la laptop y desde CodeBuild.** Los admins de cada clúster son los de `compartido`
  (`organizadores`, que incluye a quien aplicó compartido y los dos roles del panel) más quien aplica; antes, el
  admin de quien aplicaba se reemplazaba si aplicaba otro.
- **El validador corre en un solo lugar.** Prenderlo en el panel y dejar corriendo `make validador` en una laptop
  haría dos estados distintos: durante el evento, el del panel.
- **Antes del evento:** "Reiniciar todo" en el panel repara las fallas y borra lo que dejaron los ensayos.
- **Los equipos** salen de la lista de S3 en cada pedido y en cada ciclo del validador: agregar uno no necesita
  volver a aplicar el panel. Sí hace falta `make panel` cuando cambia el código de `infra/` (CodeBuild corre la copia
  que subió `construir.sh`).

## Seguridad

- El panel tiene las respuestas y puede romper todos los clústeres: login de Cognito con MFA obligatorio, sin
  registro abierto (los usuarios los crea la organización). La portada (`/api/tablero`) es lo único público y no dice qué fallas hay.
- El rol de CodeBuild es amplio en la cuenta de la hackatón (aplica Terraform de los equipos), con IAM limitado a lo
  del proyecto (`mc-*`), así que no puede cambiar sus propios permisos ni los de la organización. Solo lo usa CodeBuild,
  y CodeBuild solo lo arranca la API (con el token) o un organizador con acceso a la cuenta.
- El panel muestra la contraseña de consola y la del admin de Grafana de cada equipo: las lee de Secrets Manager en el
  momento (la API solo puede leer `mcnet/*/consola` y `mcnet/*/grafana`), no queda guardada en la página y el registro de la API anota
  quién la miró, sin la contraseña.
- El rol del validador solo lee (Describe de EC2 y ELB, el registro de fallas, su estado) y es admin en los clústeres
  porque mira dentro de los pods (`kubectl exec`, como el validador de la terminal).
- Los participantes no leen S3 (su política lo niega), así que no ven el registro de fallas ni el estado.
- El canal del cliente es público con su enlace: la firma es un HMAC del nombre del equipo que calcula KMS
  (`canal.tf`), así que un equipo no puede abrir el canal de otro, y solo lee y escribe mensajes de texto (hasta 2000
  caracteres). Un mensaje que escribe la organización como el cliente no dice quién lo mandó.
- La sonda de login entra al proxy de cada equipo como `SondaDelCliente` una vez por minuto: aparece en los logs del
  proxy y del lobby, no en el chat.

## Costo

Casi nada en reposo: CloudFront, S3, API Gateway, DynamoDB por demanda y Cognito (plan Essentials, sin costo hasta
10.000 usuarios activos por mes, [precios](https://aws.amazon.com/cognito/pricing/)). Lo que cobra al usarse, en
sa-east-1: CodeBuild `general1.small`, US$ 0,003 por minuto ([precios](https://aws.amazon.com/codebuild/pricing/));
el validador, ≈ US$ 0,06 por hora prendido (1 GB y ~1 minuto por ciclo, [precios de Lambda](https://aws.amazon.com/lambda/pricing/)).
La zona DNS ya existe (`bootstrap`). La clave de KMS del canal cuesta US$ 1 por mes, prorrateado por hora, más los
pedidos ([precios](https://aws.amazon.com/kms/pricing/)); la API recuerda la firma de cada equipo, así que pide pocas.
