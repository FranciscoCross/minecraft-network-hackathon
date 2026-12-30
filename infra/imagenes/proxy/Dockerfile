# syntax=docker/dockerfile:1.10.0
# Imagen del proxy con todo lo que el arranque descargaba: Velocity, los plugins y las librerías de LuckPerms (en
# archivos/, los baja archivos/descargar.sh, con su sha256 y origen en archivos/fuentes.txt y su licencia en archivos/LICENCIAS.md). Así el
# proxy arranca sin internet y rápido (antes bajaba ~40 MB en cada arranque; con la laptop cargada, una vez pasó los
# 80 s de su sonda y Kubernetes lo reinició).
# Construir: infra/imagenes/proxy/construir.sh. Al cambiar una versión, subir la etiqueta en el archivo etiqueta.
FROM itzg/mc-proxy:2026.9.2-java25

# El jar fuera de /server (es un volumen del chart): TYPE=CUSTOM con BUNGEE_JAR_FILE no consulta la API de PaperMC.
COPY archivos/velocity-4.2.0-30.jar /opt/mcnet/velocity.jar
# La imagen copia /plugins a /server/plugins al arrancar (cp -ru): los plugins y las librerías que LuckPerms baja la
# primera vez (las verifica con su sha256; las versiones -remapped las genera él, sin red).
COPY archivos/plugins/ /plugins/
COPY archivos/luckperms-libs/ /plugins/luckperms/libs/
RUN chmod -R a+rX /opt/mcnet /plugins

ENV TYPE=CUSTOM \
    CUSTOM_FAMILY=velocity \
    BUNGEE_JAR_FILE=/opt/mcnet/velocity.jar
