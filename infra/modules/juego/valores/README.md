# Valores de cada servidor

Un archivo por servidor de `var.servidores`. Lo común (imagen, Paper 26.2, recursos, un nodo por
servidor, forwarding, métricas, disco) lo arma `juego.tf`; acá va solo lo propio. Claves:

| Clave | Qué es |
| --- | --- |
| `motd` | Descripción del servidor |
| `plugins` | URLs de plugins, además de los comunes (métricas, LuckPerms y Plan). Con la imagen precargada, el archivo tiene que estar en ella (se busca por el nombre del archivo de la URL) |
| `env` | Variables de la imagen itzg (modo de juego, dificultad, `RCON_CMDS_STARTUP`, distancias y `MAX_PLAYERS`, etc.) |
| `ajustes` | Claves de `config/paper-world-defaults.yml`, `spigot.yml` o `bukkit.yml`: `archivo: { ruta.de.la.clave: valor }`. Se suman a las comunes del módulo (`ajustes_comunes`) y se aplican en cada arranque (ver [Ajustes](#ajustes)) |
| `archivos` | `ruta en el contenedor: ruta en el repo` — se montan desde el ConfigMap `mcnet-archivos-<servidor>`, que va en el release del servidor (`extraDeploy`). No pueden tener `{{`: el chart pasa `extraDeploy` por `tpl` |
| `artefactos` | `ruta en el contenedor: clave en el bucket de artefactos` — los baja un initContainer |
| `puertos` | `nombre: { puerto, publico }`: puerto extra con su Service `<servidor>-<nombre>` (ej.: el mapa web). El puerto `plan` (8804) prende además la web de Plan en ese servidor |
| `respaldo` | `true` agrega el sidecar `mc-backup` del chart |
| `bienvenida` | Líneas del mensaje al entrar: texto, o `{ comando, texto }` para un comando que se puede clickear |
| `npcs` | NPCs de FancyNpcs (el plugin va en `plugins`): `nombre: { texto, en: [x, y, z, yaw], brillo, acciones }`. Se genera su `npcs.yml` |

Agregar un mundo: una entrada en `servidores` (tfvars) y un archivo `<nombre>.yaml` acá. En local, además, un
nodo de juego más (`NODOS_JUEGO` en `cluster.sh`).

## Ajustes

Para lo que no tiene variable en la imagen (todo lo de Paper, Spigot y Bukkit; `server.properties` va por `env`,
como `VIEW_DISTANCE`). Cada clave es la ruta en el YAML separada por puntos y su valor puede ser un número, texto,
booleano o un objeto:

```yaml
ajustes:
  spigot.yml:
    world-settings.default.mob-spawn-range: 4
  config/paper-world-defaults.yml:
    entities.spawning.despawn-ranges.monster.hard: { horizontal: 64, vertical: default }
```

El módulo arma un parche por servidor (`/patches/mcnet.json`, junto con el de Velocity) y la imagen lo aplica en
cada arranque, antes de Paper. La clave tiene que existir en el archivo (las de Paper están en
[su referencia](https://docs.papermc.io/paper/reference/world-configuration)); un archivo fuera de esos tres corta
el `plan`. Valores elegidos y medidos: [Rendimiento](../../../README.md#rendimiento).

## NPCs

Se declaran en `npcs` y no con comandos `npc` en `RCON_CMDS_STARTUP`: FancyNpcs vuelve a leer su `npcs.yml`
5 s después de activarse y descarta los NPCs creados antes, que es justo cuando corren esos comandos. Al
recrear el pod, el `npcs.yml` generado reemplaza al guardado: un NPC cambiado a mano en el juego vuelve a lo
declarado.

- `en`: `x, y, z` del centro del bloque (`.5`) y hacia dónde mira: `0` sur, `90` oeste, `180` norte, `-90` este.
- `brillo`: color del contorno (opcional).
- `acciones`: al hacer clic, en orden. Cada una es `tipo valor`: `send_to_server <servidor>`,
  `player_command <comando>` (como el jugador, sin `/`) o `console_command <comando>` (como la consola;
  `{player}` es quien hizo clic).

## Mensaje de bienvenida

Cada vez que alguien entra al servidor (también al llegar desde otro por el proxy) ve en el chat el nombre
del servidor, las líneas de `bienvenida` y los comandos de toda la red (`/lobby`, `/server`, `/msg`), que
agrega el módulo. Al hacer clic en un comando queda escrito en el chat, sin los `<argumentos>`.

Lo muestra una cadena de bloques de comandos en `x 0, y -60, z 0..31` de cada servidor (por eso todos tienen
`ENABLE_COMMAND_BLOCK`); no construir ahí. Los textos no pueden llevar comillas simples ni dobles. Los
jugadores de Bedrock ven el mensaje pero no pueden hacer clic.
