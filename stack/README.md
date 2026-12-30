# Stack de la red Minecraft

Proxy Velocity 4.2.0 + lobby, minijuego, survival y skyblock (Paper 26.2 build 134), respaldos del survival
(`mc-backup`), `mc-monitor`, node-exporter, Prometheus y Grafana. El mismo Compose corre
en local y en la instancia de cada equipo.

Es la versión de una sola máquina de la red que corre en EKS (`infra/`). Tiene los mismos plugins y ajustes de
rendimiento, con estas diferencias: un solo proxy y un solo lobby, sin MariaDB ni Valkey (Plan guarda en el
SQLite de cada servidor y Maintenance, en el disco del proxy), sin LuckPerms y sin despertador (los servidores no
se apagan).

## En local

```bash
cd stack
./externos/descargar.sh  # verifica el mapa del lobby y el addon de skyblock ; los baja si faltan
cp .env.example .env     # PROXY_HAPROXY_PROTOCOL=false: en local no hay NLB
./render.sh              # genera run/ y completa los secretos en .env
docker compose up -d
./verificar.sh 127.0.0.1:25565
```

- Cliente de Minecraft Java 26.2: conectarse a `localhost` (con `MC_ONLINE_MODE=false` no hace falta cuenta).
- Grafana: http://localhost:3000, usuario `admin`, contraseña `GRAFANA_ADMIN_PASSWORD` de `.env`. Dashboards: *Red Minecraft* y *Node Exporter Full*.
- Plan (estadísticas de jugadores): http://localhost:8804, sin usuario. Escucha solo en `127.0.0.1`: en la instancia, verlo por un túnel SSH.
- Consola del proxy: `docker attach mcnet-proxy-1` (salir con Ctrl-P Ctrl-Q, no con Ctrl-C). Desde ahí,
  `maintenance on` / `maintenance off` cierran y abren la red con un mensaje en español; `maintenance help` lista el resto.
- Necesita unos 12 GB de RAM libres (tope de 14 GB). Con menos, bajar `MEMORIA_HEAP`, `MEMORIA_LIMITE` y `SURVIVAL_MEMORIA_LIMITE` en `.env`.

Para probar una falla en local, cambiar su variable en `.env`, correr `./render.sh` y
`docker compose up -d --force-recreate`.

## Lobby

- Mapa **Server HUB** de DarkRossi (construido por remcov1 y Kymma), de [Planet Minecraft](https://www.planetminecraft.com/project/server-hub-3494648/). El autor permite usarlo en servidores ("Anyone may use this for their server network, no need to ask permission!"), pero no dice nada de redistribuirlo. Por eso **no se incluye en este repositorio**: `externos/descargar.sh` lo baja de la página del autor y verifica su hash (ver [`externos/LICENCIAS.md`](externos/LICENCIAS.md)). En AWS viaja en el bucket privado de artefactos.
- Es de 2015 (1.8). La primera vez Paper lo migra a 26.2 (espera 30 s antes de migrar).
- `RCON_CMDS_STARTUP` del servicio `lobby` arma en cada arranque el spawn, el cartel de bienvenida y los NPCs (FancyNpcs): **Minijuego** en la pasarela norte, **Survival** en la sur y **Skyblock** en la este. Clic al NPC = cambio de servidor.
- `/lobby` o `/hub` vuelven al lobby desde cualquier servidor (plugin velocity-hub en el proxy).

## Minijuego

- [Infinite Parkour Reborn](https://modrinth.com/plugin/infinite-parkour-reborn) 6.0.1 (LGPL-3.0, [código](https://github.com/LostUmbrella58/IP-Reborn)): parkour generado al azar, sin mapa.
- `plantillas/ip/config.yml` es su configuración por defecto con el modo proxy activado: quien llega al servidor entra directo al parkour y al salir vuelve a `lobby`. Se monta antes del primer arranque porque un parche no sirve (el archivo no existe hasta que el plugin arranca por primera vez).

## Survival

- [HuskHomes](https://modrinth.com/plugin/huskhomes) 4.11 (Apache-2.0): `/sethome`, `/home`, `/homes`, `/tpa`, `/tpaccept`, `/back`, `/rtp`, `/spawn` y `/warp`. Hasta 3 casas por jugador; cada teletransporte espera 3 s quieto.
- `/setspawn` y `/setwarp` son para operadores (`docker compose exec survival rcon-cli op <jugador>`). Las casas, el spawn y los warps quedan en el SQLite del survival, en su volumen: sobreviven a los reinicios y entran en el respaldo.
- `plantillas/huskhomes/`: configuración y traducción al español corregida.

## Rendimiento

Mismos valores que en EKS (detalle en [`infra/README.md`](../infra/README.md), sección Rendimiento): distancia de visión y de simulación 6/4 (survival 7/5, skyblock 6/5), 100 jugadores por servidor, y `plantillas/paper/mundos.json` con los ajustes de Paper y Spigot para survival y skyblock (aparición de criaturas, guardado de chunks, fusión de objetos).

## Skyblock

- [BentoBox](https://modrinth.com/plugin/bentobox) 3.23.0 con el addon [BSkyBlock](https://modrinth.com/plugin/bskyblock) 1.20.0 (los dos EPL-2.0): cada jugador recibe su propia isla flotante.
- BSkyBlock declara soporte hasta 26.1.1; probado en Paper 26.2 sin errores.
- El addon va en `plugins/BentoBox/addons/`, donde `PLUGINS` no llega: está en `externos/` (`descargar.sh` verifica su SHA-512) y se monta ahí.
- `plantillas/bskyblock/config.yml` es su configuración por defecto con `create-island-on-first-login` activado: la isla se crea sola 2 s después de la primera entrada.
- `plantillas/bskyblock/bentobox-config.yml` pone BentoBox en español para los jugadores nuevos (la traducción es la de BentoBox, con algún error menor).
- Cada isla nueva se arma en tres mundos (superior, infierno y fin). Si la creación pesa con muchos jugadores, se puede limitar a la superior en `config.yml` del addon; cambia el juego, por eso no está hecho.
