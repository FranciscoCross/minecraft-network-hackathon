# Imagen del proxy precargada

`itzg/mc-proxy` con Velocity 4.2.0 (build 30), los plugins del proxy (velocity-hub, LuckPerms, Geyser,
VelocityScoreboardAPI, TAB y Maintenance) y las librerías que LuckPerms baja la primera vez. No están en el
repositorio: `construir.sh` los baja a [`archivos/`](archivos/) y verifica su sha256 y origen (`archivos/fuentes.txt`);
su licencia está en [`archivos/LICENCIAS.md`](archivos/LICENCIAS.md). Una vez bajados, construir la imagen no baja
nada más que la imagen base.

```bash
infra/imagenes/proxy/construir.sh          # construir
make -C infra imagen                       # construir y subir a ECR (repositorio mcnet/proxy de infra/compartido)
```

Con `imagen_proxy` en el módulo juego (`infra/equipo` la pasa si existe el repositorio), el proxy arranca con
`TYPE=CUSTOM` y el jar de la imagen: no consulta la API de PaperMC ni baja plugins. Antes bajaba ~40 MB en cada
arranque, y con la laptop cargada una vez pasó los 80 s de su sonda y Kubernetes lo reinició.

La etiqueta vive en `etiqueta` (`<versión de Velocity>-<build>-<revisión de la imagen>`); la leen este script y
`infra/equipo`. Las etiquetas de ECR son inmutables: cada cambio de la imagen lleva una etiqueta nueva.

**Probado el 14/10/2026** con `docker run --network none` y la configuración que genera el módulo: Velocity arranca
en ~5 s con los 6 plugins y LuckPerms sin bajar nada. Lo que sigue queriendo internet:

- velocity-hub busca versiones nuevas al arrancar; sin red, avisa en el log y sigue.
- Geyser se apaga si arranca sin internet (*"Unable to set up encryption"*: no llega a la API de Minecraft) y Bedrock
  queda sin servicio; Java sigue. En EKS hay salida por el NAT, salvo con la falla A5 sembrada.

**En local (k3d) no se usa.** El chart del proxy fija `imagePullPolicy: Always` (no se puede cambiar por valores), así
que el kubelet siempre consulta el registro, y k3d tiene las imágenes importadas, no en un registro. `infra/local`
sigue con la imagen de itzg, que baja todo al arrancar. Por lo mismo, en EKS un pod nuevo del proxy necesita llegar a
ECR aunque el nodo ya tenga la imagen (lo usa la falla A5).

Para agregar o actualizar un plugin o una librería: editar `archivos/fuentes.txt`, correr `archivos/descargar.sh`
(verifica el sha256), sumar su licencia a `archivos/LICENCIAS.md` y a `archivos/licencias/`, y subir la etiqueta.
Las librerías de LuckPerms tienen que coincidir con las que pide esa versión de LuckPerms (las verifica por sha256 y,
si no coinciden, las vuelve a bajar).
