# Guion del evento (3 horas, de 15 a 18 h en la primera edición)

Solo para organizadores: tiene las pistas. Las decisiones a tomar al organizar están al final. Las fallas, sus síntomas y soluciones están en [`03-fallas-hackaton.md`](03-fallas-hackaton.md); el
panel, en `https://panel.<dominio>/organizacion.html`.

## Roles

Con dos personas alcanza; con tres, una se dedica a la sala.

| Rol | Quién | Qué hace |
| --- | --- | --- |
| Operación | [a definir] | El panel: sembrar y reparar, el validador, la columna de cada equipo y los trabajos |
| Cliente y jurado | [a definir] | Lee los canales de los equipos, escribe como el cliente lo que las sondas no ven y evalúa las respuestas |
| Sala | [a definir] | Presenta, arma los equipos, cuida que quien sabe más no toque el teclado y da las pistas |

## El día anterior

- [ ] Equipos cargados en el panel ("Agregar equipo"), seguidos al final de la lista (en la primera edición: creeper,
  enderman, zombie, skeleton y wither). El orden fija la variante de cada falla: cinco posiciones seguidas dan cinco valores distintos.
- [ ] Wi-Fi del lugar: dos notebooks entrando a un servidor de prueba (aislamiento de clientes).
- [ ] Panel: login de los dos organizadores con MFA.
- [ ] Revisar este guion entre los dos.

## El día del evento

| Hora | Qué | Quién | Detalle |
| --- | --- | --- | --- |
| 11:00 | Levantar los entornos | Operación | `tools/abrir-evento.sh` abre el panel de costo, el de la organización y la presentación. En el panel, "Levantar los entornos": todos en paralelo, unos 25 minutos. Desde ahí, ≈ US$ 1,1 por hora cada equipo |
| 11:30 | Verificar | Operación | "Verificar" y "Detalle" de cada equipo: los 7 chequeos en verde (Java y Bedrock por el nombre y por el NLB, DNS, mapa y Grafana) |
| 13:30 | Reiniciar todo | Operación | Apaga el validador, repara las fallas de todos los equipos (apply completo, unos minutos) y borra puntos, penalizaciones y canales de los ensayos |
| 13:45 | Revisar la grilla | Operación | Las reparaciones terminadas y ninguna falla sembrada: "Comenzar el juego" no arranca con fallas sembradas ni con trabajos en curso |
| 14:30 | Descargar los accesos | Operación | "Descargar acceso de todos": un archivo por equipo con la consola, la contraseña y el enlace a su canal. Sin el admin de Grafana |
| 15:00 | Presentación (10 minutos) | Sala | Consigna, reglas y armado de equipos (ver abajo). Entregar a cada equipo su archivo |
| 15:15 | Arranque | Operación | "Comenzar el juego" (prende el validador y sortea el orden de cada equipo) y poner la portada del panel (costo y puntos) en el proyector. En el minuto siguiente se siembra la primera falla de cada equipo; la primera queja llega unos 5 minutos después. Desde ahí, cada falla resuelta siembra la siguiente sola |
| 15:15 a 17:30 | Juego | Todos | Ver "Durante el juego" |
| 17:15 | Aviso de 15 minutos | Sala | |
| 17:30 | Cierre | Operación y jurado | Cierre a mano: "Detener el juego" y apagar el validador. En cada canal, "Escribir como el cliente" → "Pedir el resumen de lo que pasó" |
| 17:30 a 18:00 | Retrospectiva | Jurado y sala | El jurado lee las respuestas de cada canal; el panel tiene cuándo se vio y se resolvió cada falla. Ganador |
| 18:00 | Bajar todo | Operación | "Destruir" cada equipo (unos 15 minutos, en paralelo) y confirmar que no quedan restos |

Costo con 5 equipos (11:00 a 18:15): ≈ US$ 40 (5 equipos × 7,25 h × US$ 1,1).

## Presentación (15:00, 10 minutos)

- **El escenario:** un cliente opera una red de servidores de Minecraft en AWS y nos contrató como MSP. Hoy le
  falla todo. Cada equipo tiene su copia de la infraestructura.
- **El canal del cliente:** el cliente escribe ahí cuando algo no anda para sus jugadores. Tenerlo abierto, con
  "Activar avisos", y responderle: qué pasó, qué hicieron y qué tienen que hacer los jugadores.
- **Cómo se gana:** la mejor explicación del diagnóstico, incluido el mensaje al cliente. Los puntos y el tiempo
  desempatan. Un arreglo cuenta en cuanto el validador lo ve funcionando (chequea cada unos 15 segundos); un atajo vale la mitad.
- **Reglas:** quien más sabe no toca el teclado, orienta a otra persona. No se rompe a propósito lo de otros
  equipos. Lo que pueden tocar está en el archivo de acceso.
- **Para jugar:** Minecraft Java 26.2 o Bedrock, sin cuenta; cualquier nombre de usuario.

## Durante el juego

**Operación** mira la grilla del panel:

- La columna de cada equipo: cuántas resolvió, cuál tiene en juego (el orden completo, al pasar el mouse) y en qué
  estado está cada falla. "Validador sin acceso" en una columna es un problema del panel, no del equipo: revisar.
- "Ahora mismo", en el canal de cada equipo: cada sonda y señal del último ciclo. Sirve para ver si un arreglo
  funcionó en el minuto siguiente.
- Los trabajos: los de la secuencia los pide `secuencia`; uno fallido se reintenta solo.

**Cliente y jurado** mira los canales (el indicador de cada columna dice cuántas quejas hay abiertas y si el equipo
no respondió el último mensaje). Las sondas no ven todo; escribir como el cliente en estos casos:

| Cuándo | Mensaje preparado |
| --- | --- |
| Un equipo responde al cliente algo técnico de más | Texto libre: "No entendemos, ¿qué les decimos a los jugadores?" |

Para evaluar cada respuesta, los mismos criterios que tienen los equipos (filmina "El canal del cliente" y archivo de
acceso): qué notaron los jugadores, cuál era la causa, qué lo confirma, qué cambiaron y cómo evitar que se repita, en
palabras que el cliente entienda. Una pista recibida se anota y se tiene en cuenta.

**Sala** da una pista cuando un equipo lleva 20 minutos trabado en la misma falla (ver la tabla de pistas). El
jurado la anota y la tiene en cuenta al evaluar la explicación: no descuenta puntos.

## Pistas

Una por falla, para orientar sin dar la solución.

| Falla | Pista |
| --- | --- |
| ping (sin falla) | Si dan el servidor por caído porque no responde el ping: ¿qué protocolo usa ping y cuál usa el juego? ¿Con qué se prueba un puerto TCP? |
| dns-srv | ¿Cómo sabe el juego a qué puerto conectarse cuando no lo escriben? |
| sg-nlb | El balanceador recibe el paquete: ¿quién decide si lo deja pasar? |
| dns-play | ¿A qué IPs resuelve `play.<equipo>`? ¿Son las del balanceador del juego? |
| nacl-udp | Java entra y Bedrock no: ¿qué cambia entre los dos? ¿Quién filtra el tráfico al entrar a la subred, y en qué orden mira sus reglas? |
| http-mapa | El balanceador del mapa responde 502: ¿a qué puerto del pod le está mandando las peticiones? |
| ruta-nat | ¿Puede un nodo nuevo bajar su imagen? Sigan el camino de un paquete desde la subred privada hacia afuera |
| sg-db | ¿Los servidores llegan a la base? Desde un pod: `ping` y `nc` al endpoint de RDS. ¿Cuál de los dos dice algo? |
| host-grafana | El 404 lo pone el ALB, no Grafana: ¿qué reglas tiene el listener 443 y qué nombre pide cada una? |

## Si algo sale mal

| Qué pasa | Qué hacer |
| --- | --- |
| Un trabajo de romper o reparar falla | Ver su registro en "Trabajos" y lanzarlo de nuevo: el registro de fallas vuelve a lo que había si el apply falló. Los de la secuencia (pedidos por `secuencia`) se reintentan solos hasta tres veces; después, romper esa falla a mano desde la grilla |
| Un equipo no contesta el pedido de explicación | La falla siguiente ya está sembrada, pero su queja no sale hasta que contesten: recordárselo desde la sala (escribir como el cliente no lo libera: solo cuenta la respuesta del equipo) |
| Un equipo rompió de más y no sabe volver | "Reparar todo" en su columna: deja el equipo sano, pero deshace también sus arreglos. Avisarle antes |
| El panel no responde | Desde la terminal: `make -C infra romper|reparar EQUIPO=<equipo> FALLA=<falla>`. El validador del panel sigue corriendo aparte |
| El Wi-Fi bloquea el juego entre notebooks | No afecta al troubleshooting (la consola y CloudShell van por HTTPS). Para jugar, el hotspot de un teléfono |
| AWS recupera un nodo spot | Auto Mode lo reemplaza en unos minutos; puede aparecer una queja del cliente que se cierra sola |
| Un equipo no puede entrar a la consola | "Contraseña nueva" en el panel y volver a descargar su archivo |

## Para decidir al organizar

1. **Quién hace cada rol.**
2. **sg-nlb con la IP de la organización.** Hoy el validador y el cliente solo aceptan 0.0.0.0/0. Propuesta: que esa sea la
   única solución válida.
3. **Desplegar la mañana del evento o el día anterior.** El día anterior da más margen, pero la noche cuesta
   ≈ US$ 20 por equipo. Propuesta: la mañana del evento, a las 11:00.
