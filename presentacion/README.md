# presentacion/

Diapositivas de la hackatón (reveal.js con el tema de Craftech): la dinámica del juego, el cliente y su servicio, los
accesos y la retrospectiva con los temas. Todo está en esta carpeta (`dist/` trae reveal.js), así que funciona sin
internet.

> La retrospectiva tiene las soluciones: no mostrarla antes del cierre.

## Cómo abrirla

Para presentar, con un servidor local (así funciona la ventana de notas del presentador):

```bash
cd presentacion && python3 -m http.server 8000
```

Y en Chrome, `http://localhost:8000`. Ctrl+C en la terminal para cortar el servidor.

Para solo mirarla, alcanza con abrir el archivo:

```bash
google-chrome presentacion/index.html
```

## Teclas

| Tecla | Qué hace |
| --- | --- |
| F | Pantalla completa (Esc para salir) |
| S | Notas del presentador en otra ventana (si Chrome la bloquea, permitir ventanas emergentes para `localhost`) |
| Flechas o espacio | Avanzar y retroceder |
| Esc | Vista general de todas las diapositivas |

## Archivos

| Archivo | Qué es |
| --- | --- |
| `index.html` | Las diapositivas |
| `estilo.css` | El estilo de los banners del evento (no incluidos en este repositorio; se generan con `tools/banners/`) encima del tema de Craftech: fondo con rayos, títulos en Poppins, etiquetas pixeladas, paneles tipo inventario |
| `sprites.js` | Dibuja los sprites de Minecraft de los banners (bloques, servidor en llamas, bicho, pico, lupa, corazones) en cada `<svg class="deco" data-deco="…">`. Adaptado de `tools/banners/banner.html` |
| `fuentes/` | Poppins y Press Start 2P (licencia OFL, en `fuentes/OFL-*.txt`), para que funcione sin internet |
| `img/arquitectura-servicio.svg` | El diagrama de `docs/img/arquitectura-servicio.svg` con la letra más grande. Si cambia el diagrama, regenerarlo desde la raíz del repo con `ESCALA_TEXTO=1.2 python3 tools/arquitectura/arch_servicio.py presentacion/img/arquitectura-servicio.svg` |
| `img/canal.png` | Captura del canal del cliente con un mensaje de bienvenida |
| `img/mascota-sticker.png` | Copia de `assets/logo/mascota-sticker.png` |
| `dist/` | reveal.js y el tema `craftech.css` (no se editan) |
