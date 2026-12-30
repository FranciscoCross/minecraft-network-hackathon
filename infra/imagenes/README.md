# imagenes/

Imágenes de contenedor propias de la hackatón.

| Carpeta | Qué hay |
| --- | --- |
| [`paper/`](paper/README.md) | Paper con el servidor y los plugins ya adentro (se bajan con `paper/archivos/descargar.sh`, con su sha256 y sus licencias): los servidores arrancan sin descargar nada. Se sube al ECR de `compartido` (`make imagen`) o se carga en k3d (`make -C infra/local imagen`) |
| [`proxy/`](proxy/README.md) | El proxy (Velocity) con sus plugins y las librerías de LuckPerms adentro (se bajan con `proxy/archivos/descargar.sh`, con su sha256 y sus licencias): arranca sin internet. Se sube al ECR de `compartido` con `make imagen` (solo EKS) |
