# modules/juego/tests/

`simulado.tftest.hcl`: `terraform test` del módulo con los proveedores de Helm y random simulados
(`mock_provider`). No necesita un clúster. Revisa lo que arma el módulo para cada servidor a partir de
`valores/`.

| Prueba | Qué comprueba |
| --- | --- |
| `huskhomes_en_survival` | HuskHomes solo en survival, desde la imagen, con `config.yml` y el archivo completo de mensajes en español montados y sin `spawn.yml` (lo escribe `/setspawn` en el disco). Los moderadores tienen el `/tp` de HuskHomes |
| `bienvenida` | La bienvenida de survival lista los comandos de casas y la de skyblock los de la isla (sin `/is spawn`, que no funciona sin isla de spawn), y ningún servidor pasa de las 31 líneas de la cadena de bloques de comandos |
| `plan_por_entorno` | Plan se configura por variables de entorno (un `config.yml` de `yamlencode` lo dejaba en SQLite): base compartida y 2 conexiones en cada servidor, web solo en el lobby, un nombre por réplica (`lobby-0`, `lobby-1`) y la contraseña desde el secreto; no se monta ningún archivo de Plan |
| `tab_servidor_en_la_lista` | Todos los grupos de TAB muestran el servidor al lado del nombre, y las réplicas del lobby se ven como `lobby` |
| `rendimiento` | Cada servidor monta su conjunto de parches (Velocity y los ajustes de Paper, Spigot y Bukkit) y lo usa; todos tienen `prevent-moving-into-unloaded-chunks`; survival con simulación 5 y `mob-spawn-range` 4; `max-players` 60 por réplica del lobby y 100 en el resto; Velocity sin límite de entradas por IP, con 1 GB de heap y sus flags; BlueMap con el render en pausa y solo el mapa del mundo. Corre como `apply` simulado: los valores del proxy llevan una contraseña aleatoria |
| `sin_fallas` | Sin fallas: el lobby bien escrito en Velocity, el heap del survival al 65 % y el mapa en el 8100 |
| `fallas` | Con http-mapa, solo el Service del mapa manda a otro puerto (el de Plan en el lobby, igual) |
| `respaldo_s3_e_imagen_proxy` | Con `respaldo_s3`, mc-backup sube a S3 con rclone (`env_auth`, sin volumen de respaldos); con `imagen_proxy`, el proxy usa el jar y los plugins de la imagen (`CUSTOM`, sin URL ni `VELOCITY_BUILD_ID`) |
| `bedrock_con_proxy_protocol` | Con `haproxy_protocol_bedrock`, Geyser espera PROXY protocol y la sonda de Bedrock (`sonda/sonda_bedrock.py`) lo manda; mc-monitor ya no hace el ping de Bedrock (no sabe mandar PROXY protocol en UDP) |

Se corre con `make probar` desde `infra/`, junto con las de `equipo/tests`.
