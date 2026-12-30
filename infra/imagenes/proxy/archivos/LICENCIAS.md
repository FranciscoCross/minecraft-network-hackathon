# Licencias de los archivos de la imagen del proxy

Archivos de terceros que van dentro de la imagen del proxy. Los `.jar` **no se incluyen en este repositorio**:
`descargar.sh` (lo llama `construir.sh`) los baja de la URL de `fuentes.txt` y verifica su sha256. Todos son de proyectos de código abierto cuyas licencias permiten
copiarlos y redistribuirlos con su aviso de licencia (carpeta `licencias/`); las copyleft (GPL, LGPL) piden además que
el código fuente esté disponible: es el del repositorio enlazado, en la versión indicada. Origen exacto y sha256 de
cada archivo: [`fuentes.txt`](fuentes.txt). Licencias consultadas el 14/10/2026 en las API de Modrinth y GitHub.

| Archivo | Proyecto y versión | Licencia | Código fuente | Texto |
| --- | --- | --- | --- | --- |
| `velocity-4.2.0-30.jar` | Velocity 4.2.0, build 30 | GPL-3.0 | [PaperMC/Velocity](https://github.com/PaperMC/Velocity) | `licencias/Velocity.txt` |
| `plugins/velocity-hub-1.10-SNAPSHOT.jar` | velocity-hub 1.10-SNAPSHOT | MIT (según Modrinth; el repositorio no trae archivo) | [stellarcielo/velocity-hub](https://github.com/stellarcielo/velocity-hub) | `licencias/velocity-hub.txt` |
| `plugins/LuckPerms-Velocity-5.5.71.jar` | LuckPerms 5.5.71 | MIT | [LuckPerms/LuckPerms](https://github.com/LuckPerms/LuckPerms) | `licencias/LuckPerms.txt` |
| `plugins/Geyser-Velocity-2.11.3-b1245.jar` | Geyser 2.11.3 build 1245 | MIT | [GeyserMC/Geyser](https://github.com/GeyserMC/Geyser) | `licencias/Geyser.txt` |
| `plugins/VelocityScoreboardAPI-2.1.1.jar` | VelocityScoreboardAPI 2.1.1 | Apache-2.0 | [NEZNAMY/VelocityScoreboardAPI](https://github.com/NEZNAMY/VelocityScoreboardAPI) | `licencias/VelocityScoreboardAPI.txt` |
| `plugins/TAB-6.2.0.jar` | TAB 6.2.0 | Apache-2.0 | [NEZNAMY/TAB](https://github.com/NEZNAMY/TAB) | `licencias/TAB.txt` |
| `plugins/Maintenance-Velocity-5.1.0.jar` | Maintenance 5.1.0 | GPL-3.0 | [kennytv/Maintenance](https://github.com/kennytv/Maintenance) | `licencias/Maintenance.txt` |
| `luckperms-libs/asm-9.8.jar`, `asm-commons-9.8.jar` | ASM 9.8 | BSD-3-Clause | [OW2 ASM](https://gitlab.ow2.org/asm/asm) | `licencias/asm.txt` |
| `luckperms-libs/jar-relocator-1.7.jar` | jar-relocator 1.7 | Apache-2.0 | [lucko/jar-relocator](https://github.com/lucko/jar-relocator) | `licencias/jar-relocator.txt` |
| `luckperms-libs/adventure-4.21.1.jar` | adventure (paquete de LuckPerms) 4.21.1 | MIT | [KyoriPowered/adventure](https://github.com/KyoriPowered/adventure) | `licencias/adventure.txt` |
| `luckperms-libs/event-3.0.0.jar` | event 3.0.0 | MIT | [KyoriPowered/event](https://github.com/KyoriPowered/event) | `licencias/event.txt` |
| `luckperms-libs/caffeine-3.2.0.jar` | Caffeine 3.2.0 | Apache-2.0 | [ben-manes/caffeine](https://github.com/ben-manes/caffeine) | `licencias/caffeine.txt` |
| `luckperms-libs/okio-1.17.6.jar`, `okhttp-3.14.9.jar` | Okio 1.17.6, OkHttp 3.14.9 | Apache-2.0 | [square/okio](https://github.com/square/okio), [square/okhttp](https://github.com/square/okhttp) | `licencias/okio.txt`, `licencias/okhttp.txt` |
| `luckperms-libs/bytebuddy-1.15.11.jar` | Byte Buddy 1.15.11 | Apache-2.0 | [raphw/byte-buddy](https://github.com/raphw/byte-buddy) | `licencias/byte-buddy.txt` |
| `luckperms-libs/mariadb-driver-3.5.2.jar` | MariaDB Connector/J 3.5.2 | LGPL-2.1 | [mariadb-corporation/mariadb-connector-j](https://github.com/mariadb-corporation/mariadb-connector-j) | `licencias/mariadb-connector-j.txt` |
| `luckperms-libs/hikari-6.3.0.jar` | HikariCP 6.3.0 | Apache-2.0 | [brettwooldridge/HikariCP](https://github.com/brettwooldridge/HikariCP) | `licencias/HikariCP.txt` |
| `luckperms-libs/configurate-core-3.7.3.jar`, `configurate-yaml-3.7.3.jar` | Configurate 3.7.3 | Apache-2.0 | [SpongePowered/Configurate](https://github.com/SpongePowered/Configurate) | `licencias/configurate.txt` |
| `luckperms-libs/snakeyaml-1.33.jar` | SnakeYAML 1.33 | Apache-2.0 | [snakeyaml/snakeyaml](https://github.com/snakeyaml/snakeyaml) | `licencias/snakeyaml.txt` |

Lo que no está: el cliente de Minecraft que Geyser baja para sus traducciones (`locales/`). Es de Mojang y el
[EULA de Minecraft](https://www.minecraft.net/en-us/eula) no permite distribuirlo. Igual Geyser necesita internet
al arrancar: sin red no puede preparar el cifrado de Bedrock y se apaga ("Unable to set up encryption"; probado el
14/10/2026). Velocity y Java siguen funcionando.

## Agregar o actualizar un archivo

1. Agregar o cambiar la línea en `fuentes.txt` (sha256, ruta y URL) y correr `descargar.sh`.
2. Sumar o actualizar su fila acá y el texto de su licencia en `licencias/`.
3. Subir la etiqueta (`../etiqueta`).
