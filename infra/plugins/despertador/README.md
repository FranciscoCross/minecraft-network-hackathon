# Despertador (plugin de Velocity)

Duerme los mundos sin jugadores y los despierta cuando alguien los pide, para no pagar nodos vacíos.

- **Dormir:** cada 10 s el proxy consulta a cada mundo (ping al servidor, que cuenta a los jugadores de todas las
  réplicas del proxy). A los `inactividad_minutos` sin nadie (15 por defecto), baja su StatefulSet a 0. En EKS,
  Auto Mode saca el nodo vacío a los 2 minutos. El disco con el mundo queda. Antes de dormirlo vuelve a mirar 5 s
  después (ping y jugadores conectados por esa réplica): quien entraba por la otra réplica justo en ese momento no
  figuraba todavía en el ping y quedaba afuera con "Server closed" (visto en k3d el 14/10/2026).
- **Despertar:** si un jugador elige un mundo dormido o que no responde (NPC del lobby o `/server`), se queda donde
  está con el título "Levantando …" y un contador; el plugin sube el StatefulSet a 1 y lo pasa solo cuando el mundo
  responde (~1,5–2 min con un nodo nuevo). Cubre también un mundo que se reinicia, por ejemplo por una interrupción
  spot.
- **El lobby nunca duerme** (`DESPERTADOR_NO_DUERMEN`).

| Archivo | Qué es |
| --- | --- |
| `src/main/java/.../Despertador.java` | El plugin: eventos de Velocity, ping, contador de inactividad y mensajes |
| `src/main/java/.../Kubernetes.java` | Cambia las réplicas de un StatefulSet con la cuenta de servicio del pod (sin bibliotecas) |
| `pom.xml` | Compila contra la API 4.2.0 de Velocity (Java 25), la misma versión que corre el proxy |
| `construir.sh` | Compila con Maven en Docker y deja `despertador.jar` |
| `despertador.jar` | El plugin compilado (en git; ~13 KB) |

Lo instala `modules/juego` (`var.despertador`): el jar en un ConfigMap montado en `/plugins` del proxy (la imagen lo
copia a `/server/plugins`), la cuenta de servicio `proxy` y un Role que solo permite escalar los mundos que duermen.
`activo = false` lo saca y deja todos los mundos arriba (por ejemplo, para el evento).

Configuración (variables de entorno del proxy, las pone el módulo): `DESPERTADOR_INACTIVIDAD_MINUTOS`,
`DESPERTADOR_ESPERA_MAXIMA_MINUTOS` (después avisa que no pudo; 8 en el plugin, 3 desde el módulo: `espera_maxima_minutos`), `DESPERTADOR_NO_DUERMEN` (prefijos) y
`DESPERTADOR_NOMBRES` (cómo se muestra cada mundo).

Al cambiar el código: `./construir.sh` y commitear el jar.
