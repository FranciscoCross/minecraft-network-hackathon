# Imagen de Paper precargada

`itzg/minecraft-server` con Paper 26.2 build 134, los plugins de `modules/juego/valores/` y las
configuraciones por defecto de Paper adentro. No están en el repositorio: `construir.sh` los baja a [`archivos/`](archivos/) y verifica su sha256 y origen
(`archivos/fuentes.txt`); su licencia está en [`archivos/LICENCIAS.md`](archivos/LICENCIAS.md). Una vez bajados,
construir la imagen no baja nada más que la imagen base. Con
`imagen_paper.precargada = true`, el módulo juego usa los plugins de `/opt/mcnet/plugins/` en lugar de
las URL, y el arranque no sale a la red.

```bash
infra/imagenes/paper/construir.sh          # construir
infra/imagenes/paper/construir.sh --k3d    # construir y cargar en el clúster local (make -C infra/local imagen)
make -C infra imagen                       # construir y subir a ECR (repositorio de infra/compartido)
```

La etiqueta vive en `etiqueta`; la leen este script, `infra/local` e `infra/equipo`. Las etiquetas de ECR son
inmutables: cada cambio de la imagen lleva una etiqueta nueva.

Medido con 1 núcleo, el mismo mundo: preparación 19,5 s → 9 s; total hasta "Done" 41 s → 29 s.

Configuraciones por defecto en un disco nuevo: `paper-global.yml` y `paper-world-defaults.yml` van en `/config`
(la imagen base las copia a `/data/config`); `bukkit.yml` y `spigot.yml`, en `/opt/mcnet/defaults`, y
`APPLY_EXTRA_FILES` las copia a `/data` si no existen. Así los parches del módulo juego (Velocity y ajustes de
rendimiento) se aplican desde el primer arranque: si el archivo no existe, la imagen saltea el parche
([PatchSetProcessor](https://github.com/itzg/mc-image-helper/blob/main/src/main/java/me/itzg/helpers/patch/PatchSetProcessor.java)).

Para agregar o actualizar un plugin: ver [`archivos/LICENCIAS.md`](archivos/LICENCIAS.md#agregar-o-actualizar-un-archivo).

Sigue saliendo a la red solo el primer arranque de un disco nuevo: Paper baja el servidor de Mojang
para armarse (queda en el disco).
