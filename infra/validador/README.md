# Validador y tablero

Solo para organizadores. Revisa en cada ciclo, por equipo, la **causa** de cada falla sembrada (no solo el síntoma),
lleva su estado y sirve dos páginas en esta máquina. Qué mira cada chequeo y qué cuenta como atajo está en
[`docs/03-fallas-hackaton.md`](../../docs/03-fallas-hackaton.md#validador-y-puntos), con las respuestas.

```bash
make -C infra validador                                  # los equipos activos de la lista (S3; o EQUIPOS="a b")
python3 infra/validador/validador.py --local             # el clúster local (k3d), sin los chequeos de AWS
python3 infra/validador/validador.py --una-vez           # un chequeo, imprime el estado y sale
VERIFICACION_S=120 python3 infra/validador/validador.py --local  # un arreglo cuenta si se mantiene 2 min (por defecto, 0: el primer chequeo sano)
```

| Página | Para qué |
| --- | --- |
| http://localhost:8090/ | Tablero local: puntos y logros de cada equipo, sin decir cuáles. Se recarga cada 15 s. En el evento se proyecta la portada del panel (panel de costo con puntos y barra de vida) |
| http://localhost:8090/organizacion | Detalle por equipo y falla: estado, valor sembrado, qué vio el último chequeo. **Tiene las respuestas** |
| http://localhost:8090/estado.json | El estado completo |

Escucha solo en `127.0.0.1`: para proyectarlo, tiene que salir de esta misma máquina. Otro puerto: `--puerto`.

La secuencia del juego (una falla por vez por equipo, [`secuencia.py`](secuencia.py)) corre solo en la Lambda del
panel: el validador de la terminal no siembra. La falla siguiente sale cuando la anterior quedó resuelta y el cliente
cerró su queja (hasta `QUEJA_MAX`, 10 minutos después de resolverla): así su queja no llega antes del cierre de la anterior.

## Qué necesita

- Python 3 (solo la biblioteca estándar), `aws` y `kubectl`.
- Credenciales de organizador: el rol tiene que estar en `organizadores` de `infra/compartido` (es el que tiene
  acceso de administrador en cada clúster). Perfil y región: `AWS_PROFILE` y `AWS_REGION` (`make validador` los
  pasa desde `PERFIL` y `REGION`).
- El kubeconfig de cada equipo queda en `infra/equipo/.kube/<equipo>` (lo crea si falta).

Desde la terminal, un ciclo por minuto. **En el panel** ([`../panel/`](../panel/README.md)) corre en una Lambda
mientras esté prendido: el Scheduler la llama cada minuto (no baja de ahí) y cada invocación encadena ciclos cada
`PERIODO_S` (13 s) mientras entren en `PRESUPUESTO_S` (52 s), con una ronda de sondas cada uno (`CLIENTE_RONDAS`), y
no siembra dos veces al mismo equipo en la misma invocación (modo
`lambda`: boto3 en lugar del CLI de aws, kubectl con un token de EKS y el estado en DynamoDB en lugar de
`estado.json`). Los chequeos son los mismos. Usar uno a la vez: el del panel o el de la terminal.

## Cliente simulado

`cliente.py` simula a los usuarios del cliente y lo que el cliente escribe cuando algo no anda: en cada ciclo intenta
entrar a cada equipo desde afuera (ping de Java por `<equipo>.<dominio>`, que pasa por el SRV, y por `play.`; Bedrock
por UDP; un login sin cuenta que llega al lobby y corta en la fase de configuración, antes de entrar al mundo), tres
veces por ciclo desde la terminal (una en el panel, con ciclos de ~15 s) para no perder los cortes cortos, y lee del
clúster lo que el cliente notaría sin jugar. Cada síntoma pasa a mensajes en el canal del equipo: queja cuando se
mantiene un minuto (`CONFIRMAR_S`), insistencia a los 10 y 15 minutos y cierre cuando el
validador da la falla por resuelta (los cortes cortos, a los 15 minutos sin cortes). Mientras el equipo no contesta un
pedido de explicación, la queja de un síntoma nuevo queda retenida. Cuando el equipo resolvió las 8 fallas del juego y
contestó la última explicación, el cliente se despide una vez. Un cambio en el motivo del login se avisa si se mantiene
un minuto, y el nombre y el login se comparan con `play.` en la misma ronda: así un reinicio del proxy o del lobby no
parece otra falla. Qué mensaje sale con cada falla: [`docs/03-fallas-hackaton.md`](../../docs/03-fallas-hackaton.md#mensajes-del-cliente).

```bash
python3 infra/validador/validador.py --una-vez --cliente   # un ciclo con las sondas; los mensajes van a canal.json
```

En el panel corre siempre con el validador y los mensajes van a DynamoDB (`cliente#<equipo>`), donde el equipo los
lee y responde (`cliente.html`). Desde la terminal, `--cliente` es para probar: no hay página para los equipos. El
login usa el protocolo de la versión de Paper (`PROTOCOLO_JAVA`, 776 para 26.2): el proxy anuncia el más nuevo que
conoce, así que no sale del ping. Pruebas sin red: `python3 -I infra/validador/tests/test_cliente.py`.

No cambia nada en AWS ni en los clústeres: solo lee (por la API de AWS, `kubectl get`, `kubectl exec` de `rcon-cli`,
`df` y `/dev/tcp`, y consultas a Prometheus por el proxy de la API de Kubernetes).

## Estado

Las fallas de cada equipo salen del registro de S3 (`fallas/<equipo>.tfvars.json` en el bucket del estado; lo escribe
`fallas.sh`, desde la terminal o desde el panel); en k3d, de `infra/local/fallas.auto.tfvars.json`. Una falla
aparece en el validador cuando se siembra. El estado queda en `estado.json` (o `estado-local.json`), al lado del
script, y no se versiona: si el validador se reinicia, sigue desde ahí. **Antes del evento, borrar `estado.json`**,
porque guarda los puntos y las horas de los ensayos.

| Estado | Cuándo |
| --- | --- |
| oculta | Registrada, pero todavía no se la vio rota (el apply de la siembra corre). Sembradas varias a mano a la vez, también la que tapa otra anterior del catálogo |
| rota | El equipo ya puede ver el síntoma |
| verificando | Un atajo, que cuenta si se mantiene `ATAJO_S` (60 s), o, con `VERIFICACION_S` mayor que 0, un arreglo que falta que se mantenga ese tiempo |
| resuelta | El chequeo la vio sana (por defecto, el primero); suma los puntos y se registra la hora |
| regresion | Estaba resuelta y volvió a romperse: no suma hasta que se arregle de nuevo |
| atajo | El síntoma se fue por un camino penalizado: suma la mitad |

Puntos: 100, 200 o 300 según la dificultad. Sembradas varias a mano a
la vez, una falla tapada por otra se chequea igual: si un equipo la arregla antes de verla, suma. Para contar como arreglo, el chequeo tiene
que haberla visto rota al menos una vez: `fallas.sh` la registra antes del apply y, mientras el apply corre, el
chequeo todavía la ve sana. Un chequeo que no puede mirar (por ejemplo, el survival dormido) no cambia el estado.
