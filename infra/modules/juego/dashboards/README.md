# modules/juego/dashboards/

`red-minecraft.json`: dashboard de Grafana **"Red Minecraft"**. El módulo `juego` lo carga en un ConfigMap
con la etiqueta `grafana_dashboard=1` y Grafana lo levanta solo.

Filas: Resumen, Saturación por servidor, Escalado vertical, Por mundo, Jugadores, Rendimiento del juego,
Memoria de la JVM, Mundo, Disponibilidad, Contenedores, Red y disco por contenedor, Nodos, y Servicios y logs.

Usa las mismas etiquetas que el stack de Docker Compose (`job="paper"`, `servidor`, `server_host`), así que
también sirve con `stack/grafana`. Para cambiarlo: editarlo en Grafana, exportar el JSON y reemplazar este
archivo.
