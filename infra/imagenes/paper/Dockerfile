# syntax=docker/dockerfile:1.10.0
# Imagen de Paper con todo lo que el arranque descargaba: el servidor, los plugins y las
# configuraciones por defecto (en archivos/). Sin esto, cada arranque consulta la API de Paper, revisa cada
# plugin por red y baja las configuraciones de GitHub (~10 s de los ~20 s de preparación).
# Construir: infra/imagenes/paper/construir.sh. Al cambiar una versión, subir la etiqueta en el
# archivo etiqueta (la leen el script, infra/local e infra/equipo).
FROM itzg/minecraft-server:2026.9.1-java25

# Paper 26.2 build 134, los plugins y las configuraciones por defecto de Paper están en archivos/ (los baja
# archivos/descargar.sh), con su sha256 y origen (archivos/fuentes.txt) y su licencia (archivos/LICENCIAS.md). construir.sh los
# verifica antes de construir: fuera de la imagen base, no se baja nada.
COPY archivos/paper-26.2-134.jar /opt/mcnet/
COPY archivos/plugins/ /opt/mcnet/plugins/
# Configuraciones por defecto de Paper (las mismas que baja la imagen), para que el parche de
# Velocity encuentre paper-global.yml en un disco nuevo. La imagen copia /config a /data/config
# solo si el destino es más viejo: fecha 0 para que nunca pisen las que ya escribió Paper.
COPY archivos/config/ /config/
# bukkit.yml y spigot.yml por defecto: la imagen los copia a /data solo si no existen (APPLY_EXTRA_FILES), antes
# de aplicar los parches (PATCH_DEFINITIONS, módulo juego). Sin esto, en un disco nuevo no existen todavía y la
# imagen saltea sus parches hasta el segundo arranque.
COPY archivos/defaults/ /opt/mcnet/defaults/
RUN chmod -R a+rX /opt/mcnet /config && touch -d @0 /config/*.yml

# Que el arranque use lo de arriba en vez de ir a la red.
ENV PAPER_CUSTOM_JAR=/opt/mcnet/paper-26.2-134.jar \
    SKIP_DOWNLOAD_DEFAULTS=true \
    APPLY_EXTRA_FILES=/opt/mcnet/defaults/bukkit.yml,/opt/mcnet/defaults/spigot.yml
