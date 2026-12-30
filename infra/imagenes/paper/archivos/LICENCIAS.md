# Licencias de los archivos de la imagen

Archivos de terceros que van dentro de la imagen de Paper. Los `.jar` **no se incluyen en este repositorio**:
`descargar.sh` (lo llama `construir.sh`) los baja de la URL de `fuentes.txt` y verifica su sha256. Todos son de proyectos de código abierto cuyas licencias
permiten copiarlos y redistribuirlos con su aviso de licencia (carpeta `licencias/`); las copyleft (GPL, EPL)
piden además que el código fuente esté disponible: es el del repositorio enlazado, en la versión indicada.
Origen exacto y sha256 de cada archivo: [`fuentes.txt`](fuentes.txt). Licencias consultadas el 13 y 14/10/2026
en las API de Modrinth y GitHub.

| Archivo | Proyecto y versión | Licencia | Código fuente | Texto |
| --- | --- | --- | --- | --- |
| `paper-26.2-134.jar` | Paper 26.2, build 134 | GPL-3.0 (algunas partes MIT) | [PaperMC/Paper](https://github.com/PaperMC/Paper) | `licencias/Paper-LICENSE.md`, `Paper-GPL.md`, `Paper-MIT.md` |
| `plugins/minecraft-prometheus-exporter-3.1.2.jar` | Minecraft Prometheus Exporter 3.1.2 | MIT | [sladkoff/minecraft-prometheus-exporter](https://github.com/sladkoff/minecraft-prometheus-exporter) | `licencias/minecraft-prometheus-exporter.txt` |
| `plugins/FancyNpcs-2.12.1.jar` | FancyNpcs 2.12.1 | MIT | [FancyInnovations/FancyPlugins](https://github.com/FancyInnovations/FancyPlugins) | `licencias/FancyNpcs.txt` |
| `plugins/IP-6.0.1.jar` | Infinite Parkour Reborn 6.0.1 | GPL-3.0 según su repositorio (Modrinth indica LGPL-3.0) | [LostUmbrella58/IP-Reborn](https://github.com/LostUmbrella58/IP-Reborn) | `licencias/IP-Reborn.txt` |
| `plugins/BentoBox-3.23.0.jar` | BentoBox 3.23.0 | EPL-2.0 | [BentoBoxWorld/BentoBox](https://github.com/BentoBoxWorld/BentoBox) | `licencias/BentoBox.txt` |
| `plugins/LuckPerms-Bukkit-5.5.71.jar` | LuckPerms 5.5.71 | MIT | [LuckPerms/LuckPerms](https://github.com/LuckPerms/LuckPerms) | `licencias/LuckPerms.txt` |
| `plugins/bluemap-5.27-paper.jar` | BlueMap 5.27 | MIT | [BlueMap-Minecraft/BlueMap](https://github.com/BlueMap-Minecraft/BlueMap) | `licencias/BlueMap.txt` |
| `plugins/CoreProtect-CE-24.1.jar` | CoreProtect CE 24.1 | Artistic-2.0 | [PlayPro/CoreProtect](https://github.com/PlayPro/CoreProtect) | `licencias/CoreProtect.txt` |
| `plugins/Chunky-Bukkit-1.5.3.jar` | Chunky 1.5.3 | GPL-3.0 | [pop4959/Chunky](https://github.com/pop4959/Chunky) | `licencias/Chunky.txt` |
| `plugins/Plan-5.8-build-3638.jar` | Plan (Player Analytics) 5.8 build 3638 | LGPL-3.0-or-later | [plan-player-analytics/Plan](https://github.com/plan-player-analytics/Plan) | `licencias/Plan.txt` (la LGPL remite a la GPL-3.0: `licencias/Paper-GPL.md`) |
| `plugins/HuskHomes-Paper-4.11.jar` | HuskHomes 4.11 | Apache-2.0 | [WiIIiam278/HuskHomes](https://github.com/WiIIiam278/HuskHomes) | `licencias/HuskHomes.txt` |
| `config/paper-global.yml`, `config/paper-world-defaults.yml`, `defaults/bukkit.yml`, `defaults/spigot.yml` | Configuraciones por defecto de Paper 26.2 | MIT | [Shonz1/minecraft-default-configs](https://github.com/Shonz1/minecraft-default-configs) | `licencias/minecraft-default-configs.txt` |

Lo que no está ni puede estar acá: el servidor de Minecraft y las texturas del cliente, de Mojang. Paper los baja
de Mojang el primer arranque de cada disco y BlueMap al armar el mapa web. El
[EULA de Minecraft](https://www.minecraft.net/en-us/eula) no permite distribuirlos: *"you must not distribute
anything we've made unless we specifically agree to it"*.

## Agregar o actualizar un archivo

1. Sumar (o cambiar) su línea en `fuentes.txt`: sha256, ruta y URL. Modrinth publica el sha512 en su API:
   verificarlo y calcular el sha256.
2. `./descargar.sh`: lo baja y verifica el hash. Borrar a mano el archivo de la versión anterior.
3. Revisar su licencia: sumar la fila de arriba y el texto en `licencias/`. Sin una licencia que permita
   redistribuirlo, no va en la imagen.
4. Subir la etiqueta en `../etiqueta` y, si es un plugin, poner su URL en `modules/juego/valores/<servidor>.yaml`
   (dentro de la imagen se busca por el nombre del archivo de la URL).
