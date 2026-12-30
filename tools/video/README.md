# Videos de la hackatón

Cuatro videos (dos en español y dos en inglés) armados con el video real de la primera edición y las pantallas del juego (arquitectura, capturas de lo que
veían los jugadores, el canal del cliente, el panel y el tablero). Texto en pantalla (se entienden sin sonido), música
chiptune original y volumen normalizado a −14 LUFS. H.264 + AAC.

| Guion | Formato | Para qué |
| --- | --- | --- |
| [`guion-horizontal.json`](guion-horizontal.json) | 1920×1080, 90 s | Mostrar la hackatón a otros equipos o empresas: qué se aprende, desafíos, elementos y jugabilidad |
| [`guion-vertical.json`](guion-vertical.json) | 1080×1920, 60 s | Promoción interna en Craftech (celular, historias) |
| [`guion-horizontal-en.json`](guion-horizontal-en.json) | 1920×1080, 142 s | En inglés, con la estructura rearmada (ver abajo) |
| [`guion-vertical-en.json`](guion-vertical-en.json) | 1080×1920, 84 s | En inglés, versión corta de la misma estructura |

**Ninguno muestra soluciones.** El horizontal nombra el tema de cada desafío (DNS, firewall, UDP…) junto al síntoma,
pero nunca la causa ni el arreglo; el vertical, solo síntomas. Así el juego sirve para las próximas ediciones.

## Guion horizontal (90 s)

| Tiempo | Escena | Qué se ve |
| --- | --- | --- |
| 0–6 s | `portada` | Video real (la presentación) y "Hackatón Minecraft: troubleshooting de red en AWS" |
| 6–14 s | `escenario` | El cliente ficticio y su arquitectura en AWS |
| 14–26 s | `aprende` | 01 · Qué se aprende: puertos, DNS, firewalls, ruteo, HTTP y balanceadores, Kubernetes y observabilidad |
| 26–40 s | `desafios` | 02 · Desafíos: los 8 síntomas con su tema |
| 40–60 s | `elementos` | 03 · Elementos: infra por equipo, panel, validador, canal del cliente, tablero y material |
| 60–80 s | `paso1`…`paso5` | 04 · Jugabilidad: los cinco pasos de cada problema, sobre el video real |
| 80–84 s | `festejo` | Video real del festejo. "Gana quien resuelve todo primero… y después lo explica todo" |
| 84–90 s | `cierre` | "¿La jugamos con tu equipo?" con duración, equipos, desafíos y costo estimado |

En las escenas de video real, el video vertical va en un recuadro a la derecha sobre una copia desenfocada.

## Versiones en inglés

No son una traducción del horizontal: se rearmaron para enganchar más.

- **Arranque en plena crisis:** 12,5 s con cuatro tomas reales cortas (el tablero en rojo, las quejas del cliente, el equipo
  buscando) y recién después el título.
- **Gente desde el principio:** las tomas reales van a pantalla completa (`"disposicion": "lleno"` con `"encuadre"`, la
  franja del video vertical que se ve) y se intercalan entre los bloques, en vez de quedar todas al final.
- **Menos texto y cortes más seguidos:** una idea por pantalla y escenas más cortas.
- **Tablero en vivo** antes del festejo: un equipo resuelve y suma puntos.

| Tiempo (horizontal) | Escena | Qué se ve |
| --- | --- | --- |
| 0–12,5 s | `gancho1`…`gancho4` | "We're losing $15 a minute" · quejas del cliente · "Something in the network broke" · "Find it. Fix it. Explain it." |
| 12,5–20 s | `titulo` | "The Minecraft Network Hackathon" sobre la toma del arranque |
| 20–44,5 s | `escenario`, `aprende` | El escenario y 01 · What you learn |
| 44,5–68,5 s | `corte1`, `desafios`, `corte2` | "Hands on the keyboard", 02 · Challenges y el tablero en vivo (nítido, en inglés): "Every minute down costs money" |
| 68,5–99 s | `elementos` | 03 · The kit (5 s por elemento; el tablero, animado) |
| 99–121 s | `paso1`…`paso5` | 04 · Gameplay, a pantalla completa |
| 121–127 s | `tablero` | El tablero en vivo: un equipo resuelve |
| 127–133 s | `festejo` | Los compañeros festejando: "The fastest team to fix everything wins… then explains it all" |
| 133–142 s | `cierre` | Invitación: "Bring the hackathon to your team", con un bloque de pasto y una nube pixelados (Minecraft + AWS) |

Los tiempos dan para leer a unas 3 palabras por segundo (las guías de subtítulos para TV hablan de 160 a 180 palabras
por minuto). Donde el tramo del video real es más corto que la escena, va en cámara lenta (`"velocidad"` en el guion,
con cuadros intermedios interpolados por movimiento). El vertical en inglés dura 84 s con la misma lógica.

Las pantallas reales (tablero, panel, diapositiva) se traducen al capturarlas con [`textos-en.json`](textos-en.json):
frases exactas, reemplazos por expresión regular y parches al código del tablero (el formato de los montos). Los archivos
del repo no cambian. `PENDIENTES=1 node capturar.mjs …` lista los textos que quedaron sin traducir (incluye los que no se
ven, como los diálogos ocultos del panel). Lo que sigue en español: lo que se lee en las tomas reales (la TV del evento)
y los diagramas de arquitectura.

## Archivos

| Archivo | Qué hace |
| --- | --- |
| `guion-*.json` | Escenas, duración, tramo del video real, imágenes de apoyo (`recursos`) y forma de la música (`musica`) |
| `escenas.html`, `escenas-16x9.html`, `escenas-en.html`, `escenas-16x9-en.html` | Las escenas de cada formato e idioma (cada una se ve sola en el navegador con `#<id>`) |
| `canal-demo.html`, `canal-demo-en.html` | El canal del cliente real (su hoja de estilo) con mensajes de ejemplo del cliente simulado |
| `textos-en.json` | Traducción de las pantallas reales para los videos en inglés |
| `capturar.mjs` | Captura las escenas cuadro por cuadro con Playwright, y las imágenes de apoyo: panel de la organización y tablero con datos simulados (el panel, sin la grilla de fallas) y la diapositiva "Cómo se juega" |
| `musica.py` | Música chiptune sintetizada (numpy), 120 BPM, con la forma que pide el guion: sin licencias de terceros |
| `armar.py` | Monta todo con ffmpeg: video real + textos, escenas, música, MP4 final |

## Cómo generarlos

Requisitos: node, ffmpeg, python3 con numpy. El video real del evento no está en el repositorio (pesa 1,2 GB; vertical
2160×3840, 60 s): `armar.py` lo recibe con `--video`.

```bash
cd tools/video
npm install                       # playwright
npx playwright install chromium   # o CHROMIUM=/ruta/al/chrome si ya hay uno
node capturar.mjs guion-horizontal.json build/h          # ≈ 5 min; con nombres de escena, solo esas
python3 armar.py --guion guion-horizontal.json --video <ruta-del-video>.mp4 --build build/h --salida build/h/demo.mp4
```

Para los otros, lo mismo con su guion (el vertical, ≈ 2 min; los de inglés, ≈ 6 y 5 min). `build/` y `node_modules/` no se versionan.

## Notas

- Las animaciones son CSS: `capturar.mjs` las pausa y las adelanta a mano en cada cuadro, así el resultado no depende de
  la velocidad de la máquina. El tablero usa el reloj simulado de Playwright (`page.clock`).
- Los datos de las pantallas son de ejemplo: la infra del evento ya no existe. En el tablero se saca a Wither: en el
  evento jugaron cuatro equipos.
- El costo del cierre (≈ US$ 1,1 por hora por equipo) es la estimación de [`infra/README.md`](../../infra/README.md#costo).
