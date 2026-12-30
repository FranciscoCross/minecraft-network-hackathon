# Generadores de imágenes

Todo se genera con HTML/SVG y se renderiza a PNG con Playwright (Chromium), salvo el diagrama de cada equipo, que
usa `rsvg-convert` (paquete librsvg).

## Preparación

```bash
pip install playwright && playwright install chromium   # si no está instalado
./tools/setup.sh                                         # fuentes e íconos (no se versionan)
```

## Banners del evento (`tools/banners/`)

- `banner.html`: un solo archivo con las seis escenas (A a F). Cada escena se elige con el hash de la URL (`banner.html#A`).
- `render.py`: renderiza las escenas pedidas a `out/<escena>.png` (2400×1350).
- `sheet.py`: arma la lámina comparativa.

```bash
cd tools/banners
mkdir -p out
python3 render.py "$PWD" A E          # genera out/A.png y out/E.png
python3 sheet.py out out/00-comparativa.png
```

Textos, colores y escenas se editan directamente en `banner.html` (funciones `V.A` a `V.F`). La mascota se toma de `assets/logo/mascota-sticker.png`.

## Ciclo de una falla (`tools/fallas/`)

`secuencia.html` dibuja el ciclo de una falla en la secuencia del juego: la siembra, la queja retenida hasta la
respuesta, el arreglo visto en el chequeo siguiente (cada unos 15 s) y la falla resuelta, con el cierre del cliente y la siembra de la
siguiente (`docs/img/secuencia-fallas.png`, en la sección "Orden" de `docs/03-fallas-hackaton.md`). Se edita a mano y
se renderiza con Chrome headless:

```bash
google-chrome --headless=new --hide-scrollbars --force-device-scale-factor=1 --window-size=1344,620 \
  --screenshot=docs/img/secuencia-fallas.png "file://$PWD/tools/fallas/secuencia.html"
```

## Diagrama de arquitectura (`tools/arquitectura/`)

```bash
cd tools/arquitectura
python3 arch.py arch.svg
python3 rsvg.py "$PWD/arch.svg" arch.png 1920 1470
```

Infraestructura de cada equipo (lo que despliega `infra/`), sin fallas marcadas:

```bash
cd tools/arquitectura
python3 arch_equipo.py ../../docs/img/arquitectura-equipo-eks.svg
rsvg-convert -w 2880 ../../docs/img/arquitectura-equipo-eks.svg -o ../../docs/img/arquitectura-equipo-eks.png
```

Vista de servicio de cada equipo (DNS, balanceadores, proxy, servidores, bases y monitoreo). Se muestra a
participantes: no lleva el puerto del SRV, el origen del security group, la salida a internet ni Grafana detrás del
ALB, que son las fallas `dns-srv`, `sg-nlb`, `ruta-nat` y `host-grafana`.

```bash
cd tools/arquitectura
python3 arch_servicio.py ../../docs/img/arquitectura-servicio.svg
google-chrome --headless --hide-scrollbars --window-size=1920,1030 --force-device-scale-factor=1.5 \
  --screenshot="$PWD/../../docs/img/arquitectura-servicio.png" "file://$PWD/../../docs/img/arquitectura-servicio.svg"
# La copia de la presentación, con la letra más grande
ESCALA_TEXTO=1.2 python3 arch_servicio.py ../../presentacion/img/arquitectura-servicio.svg
```

Usa los íconos oficiales de arquitectura de AWS desde el paquete `aws-icons`.

## El día del evento (`tools/abrir-evento.sh`)

Abre en una ventana nueva de Firefox el panel de costo con los puntos (para el proyector), el panel de la organización y la presentación. El panel sale de `PANEL` (por defecto, el de [`docs/07`](../docs/07-guion-evento.md)).

```bash
tools/abrir-evento.sh
```

## Panel de costo de la caída (`tools/panel/`)

`index.html` es el panel que se proyecta en la TV durante el evento: cada equipo acumula US$ 15 por minuto mientras está caído. Funciona de dos maneras.

**Publicado (automático, el del evento).** El panel de la organización lo publica como su portada, `https://panel.<dominio>/` (y también en `costo.html`; `infra/panel/sitio.tf`, con `make panel`). Desde ahí, en el mismo origen que la API, lee cada 15 segundos el tablero (`api/tablero`) y funciona solo, sin botones:

- **Puntos:** los de cada equipo según el validador, debajo de su nombre. Cuando suben, el contador late y salta el "+N".
- **Pérdida:** la caída la mide el validador (`validador.caida`). Cada falla suma desde que el equipo la ve hasta que el validador la da por resuelta, en el mismo ciclo en que el cliente agradece; una regresión vuelve a sumar. La falla nueva de la secuencia empieza a sumar cuando el equipo responde la explicación de la anterior: hasta ahí, su queja está retenida. Suman todas las fallas del catálogo. Mientras un equipo tiene un problema sin arreglar, su tarjeta dice "Caído" y el monto crece a US$ 15 por minuto; cuando lo arregla, dice "En línea", el monto se frena y festeja. El reloj de arriba es el tiempo de juego, desde "Comenzar el juego" en el panel; "Detener el juego" lo frena (al reanudar, cuenta la pausa). Cuando un equipo resuelve todos los problemas, la portada lo festeja a pantalla completa ("¡Logro desbloqueado!", el nombre del equipo, su lugar de llegada, puntos y pérdida), con fanfarria y fuegos artificiales durante 15 s (clic o Esc para cerrar; si terminan dos a la vez, de a uno). Después su columna queda dorada, con un trofeo y "¡Terminó! · N.º". El festejo sale solo en el momento en que termina: al recargar la página, la columna queda dorada sin repetirlo.
- **Barra de vida:** un corazón por problema del evento (`problemas` del tablero), lleno cuando el validador lo da por resuelto; el que se acaba de llenar late.

Los equipos se buscan en el tablero por nombre: `TEAMS` tiene que coincidir con la lista de equipos (sin importar mayúsculas).

**Manual (archivo suelto).** Abierto sin el panel no hay API: cada equipo arranca con Iniciar y se detiene a mano, sin puntos ni barra de vida. No necesita servidor ni conexión a internet:

```bash
google-chrome tools/panel/index.html
```

También se puede abrir con doble clic en el archivo o arrastrándolo a una ventana del navegador. Con la notebook conectada a la TV, mover la ventana a esa pantalla y pasar a pantalla completa con la tecla F.

- **Iniciar** arranca a todos los equipos a la vez. **Detener** (o las teclas 1 a 6) congela el monto y el tiempo de un equipo y muestra su puesto de llegada.
- **Deshacer** reanuda un equipo detenido por error: como el equipo no había terminado, el tiempo que estuvo detenido vuelve a contar y el monto salta hacia adelante.
- Cuando todos los equipos están detenidos aparece el ranking final, ordenado de menor a mayor pérdida.
- **Reiniciar** pide un segundo clic de confirmación y vuelve todo a cero.
- **Pantalla completa** o la tecla F.
- **Botón del parlante** o la tecla M: silencia o activa el sonido. Los sonidos imitan a Minecraft: mecha y explosión de TNT al iniciar; en cada minuto, una explosión chica, una alarma de bloques musicales y orbes de experiencia; y un arpegio estilo subida de nivel cuando un equipo se detiene. Se generan en el navegador, sin archivos del juego. Chrome no reproduce audio hasta que alguien hace clic o presiona una tecla en la página ([política de autoplay](https://developer.chrome.com/blog/autoplay)): el clic en Iniciar alcanza, pero si se recarga la página a mitad del evento hay que hacer clic en cualquier parte para que vuelva a sonar. El volumen se ajusta en la constante `VOLUME`.

El estado se guarda en el navegador y todo se calcula a partir del reloj, así que recargar la página o cerrar y volver a abrir la pestaña no pierde el conteo. Cada equipo tiene una barra vertical que crece con la pérdida y suelta dos monedas por segundo; en cada minuto (US$ 15) hay una explosión de esmeraldas, un destello rojo y un sacudón. La altura alcanza para 2,5 horas de caída y, si algún equipo se pasa, la escala se amplía. Los nombres de los equipos, el costo por minuto y esa duración se cambian en las constantes `TEAMS`, `USD_PER_MINUTE` y `SCALE_MINUTES` al principio del script; el tablero se adapta a la cantidad de equipos. Las fuentes Poppins y JetBrains Mono se usan si se corrió `setup.sh`; si no, el panel usa las fuentes del sistema.
