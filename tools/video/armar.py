#!/usr/bin/env python3
"""Arma el video final con ffmpeg a partir de un guion (guion-*.json), el video real del evento, las escenas capturadas
(capturar.mjs) y la música (musica.py).

    python3 armar.py --guion <guion.json> --video <video del evento.mp4> --build <carpeta de capturar.mjs> --salida <final.mp4>

Por escena:
  video    el tramo del video real (vertical, 2160x3840) con el texto encima (<id>.mov, con alfa), según "disposicion":
           lleno    cubre todo el cuadro; en 16:9, una franja del video vertical elegida con "encuadre" (0 a 1)
           lateral  en un recuadro de 530x942 a la derecha, sobre el mismo video desenfocado (video horizontal)
  html     la escena completa tal cual (<id>.mp4)
  tablero  el tablero en 16:9 (<id>-16x9.mp4) con su texto: a todo el cuadro en un video horizontal; en uno vertical,
           recorrido de izquierda a derecha sobre una copia desenfocada

Después concatena, suma la música con el volumen normalizado a -14 LUFS (lo habitual en redes) y deja el MP4 listo
para subir (H.264, AAC, faststart).
"""
import argparse
import json
import subprocess
import sys
from pathlib import Path

AQUI = Path(__file__).resolve().parent


def ffmpeg(*args):
    cmd = ["ffmpeg", "-v", "error", "-y", *map(str, args)]
    r = subprocess.run(cmd)
    if r.returncode:
        sys.exit(f"falló: {' '.join(cmd)}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--guion", required=True, help="guion-vertical.json o guion-horizontal.json")
    ap.add_argument("--video", required=True, help="video real del evento (vertical)")
    ap.add_argument("--build", default=str(AQUI / "build"), help="carpeta con lo que generó capturar.mjs")
    ap.add_argument("--salida", required=True, help="MP4 final")
    a = ap.parse_args()

    g = json.loads(Path(a.guion).read_text())
    W, H, FPS = g["ancho"], g["alto"], g["fps"]
    build = Path(a.build).resolve()   # absoluta: la lista de concat resuelve rutas desde su propia carpeta
    tramos = build / "tramos"
    tramos.mkdir(parents=True, exist_ok=True)
    x264 = ["-c:v", "libx264", "-preset", "medium", "-crf", "14", "-pix_fmt", "yuv420p", "-r", FPS, "-an"]

    lista = []
    for e in g["escenas"]:
        dur, sal = e["dur"], tramos / f"{e['id']}.mp4"
        # "velocidad" < 1: cámara lenta para dar más tiempo de lectura cuando el tramo del video real es corto (se usan
        # dur × velocidad segundos del original). Los cuadros que faltan se interpolan siguiendo el movimiento.
        vel = e.get("velocidad", 1)
        lento = f"setpts=PTS/{vel}," if vel != 1 else f"fps={FPS},"   # en cámara lenta, framerate pone los cuadros
        # Interpolación con compensación de movimiento: mezclar cuadros (framerate) dejaba imágenes fantasma.
        suave = f",minterpolate=fps={FPS}:mi_mode=mci:mc_mode=aobmc:me_mode=bidir:vsbmc=1" if vel != 1 else ""
        if "video" in e and e.get("disposicion") == "lateral":
            # Recuadro: el mismo hueco que deja .recuadro en escenas-16x9.html (left 1290, top 69, 530x942).
            ffmpeg("-ss", e["video"], "-t", round(dur * vel, 3), "-i", a.video, "-i", build / f"{e['id']}.mov",
                   "-filter_complex",
                   f"[0:v]{lento}split[a][b];"
                   f"[a]scale={W}:-2,crop={W}:{H},boxblur=40:3,eq=brightness=-0.2:saturation=0.8[fondo];"
                   f"[b]scale=530:942:flags=lanczos,setsar=1{suave}[r];"
                   f"[fondo][r]overlay=1290:69[v];[v][1:v]overlay=0:0:eof_action=pass,format=yuv420p",
                   "-t", dur, *x264, sal)
        elif "video" in e:
            # Lleno: el video cubre todo el cuadro. En 16:9 se recorta una franja del video vertical; "encuadre" dice
            # dónde (0 arriba, 1 abajo) y, con dos valores, la franja se desplaza de uno a otro durante la escena.
            y0, y1 = (e.get("encuadre", 0.5),) * 2 if not isinstance(e.get("encuadre"), list) else e["encuadre"]
            ffmpeg("-ss", e["video"], "-t", round(dur * vel, 3), "-i", a.video, "-i", build / f"{e['id']}.mov",
                   "-filter_complex",
                   f"[0:v]{lento}scale={W}:{H}:force_original_aspect_ratio=increase:flags=lanczos,"
                   f"crop={W}:{H}:(iw-ow)/2:'(ih-oh)*({y0}+({y1}-{y0})*min(t/{dur},1))',setsar=1{suave}[v];"
                   f"[v][1:v]overlay=0:0:eof_action=pass,format=yuv420p",
                   "-t", dur, *x264, sal)
        elif e.get("tablero") and W > H:
            # Tablero en un video horizontal: a todo el cuadro, con su texto encima.
            ffmpeg("-i", build / f"{e['id']}-16x9.mp4", "-i", build / f"{e['id']}.mov",
                   "-filter_complex", f"[0:v]scale={W}:{H}:flags=lanczos,setsar=1[t];[t][1:v]overlay=0:0,format=yuv420p",
                   "-t", dur, *x264, sal)
        elif e.get("tablero"):
            # El tablero (1920x1080) a 1000 px de alto (≈1778 de ancho), debajo del texto: se recorre de izquierda a derecha.
            alto_t = 1000
            ancho_t = round(1920 * alto_t / 1080 / 2) * 2
            recorrido = ancho_t - W
            ffmpeg("-i", build / f"{e['id']}-16x9.mp4", "-i", build / f"{e['id']}.mov",
                   "-filter_complex",
                   f"[0:v]split[a][b];"
                   f"[a]scale=-2:{H},crop={W}:{H},boxblur=30:2,eq=brightness=-0.18[fondo];"
                   f"[b]scale={ancho_t}:{alto_t}:flags=lanczos[t];"
                   f"[fondo][t]overlay=x='-{recorrido}*(0.5-0.5*cos(PI*min(t/{dur},1)))':y=640[v];"
                   f"[v][1:v]overlay=0:0,format=yuv420p",
                   "-t", dur, *x264, sal)
        elif e.get("insertos"):
            # Escena HTML con videos encima (por ejemplo, el tablero animado dentro de la pantalla de "el kit"): cada
            # inserto es {archivo, desde, hasta, x, y, ancho, alto}, en segundos de la escena y píxeles del cuadro.
            entradas, filtro, previo = ["-i", build / f"{e['id']}.mp4"], "", "0:v"
            for k, ins in enumerate(e["insertos"], 1):
                entradas += ["-itsoffset", ins["desde"], "-i", build / ins["archivo"]]
                filtro += (f"[{k}:v]scale={ins['ancho']}:{ins['alto']}:force_original_aspect_ratio=increase,"
                           f"crop={ins['ancho']}:{ins['alto']},setsar=1[i{k}];"
                           f"[{previo}][i{k}]overlay={ins['x']}:{ins['y']}:eof_action=pass:"
                           f"enable='between(t,{ins['desde']},{ins['hasta']})'[v{k}];")
                previo = f"v{k}"
            ffmpeg(*entradas, "-filter_complex", filtro + f"[{previo}]format=yuv420p", "-t", dur, *x264, sal)
        else:
            ffmpeg("-i", build / f"{e['id']}.mp4", "-t", dur, *x264, sal)
        lista.append(sal)
        print(f"{e['id']}: {sal}")

    (tramos / "lista.txt").write_text("".join(f"file '{p}'\n" for p in lista))
    musica = build / "musica.wav"
    subprocess.run([sys.executable, AQUI / "musica.py", a.guion, musica], check=True, stdout=subprocess.DEVNULL)
    total = sum(e["dur"] for e in g["escenas"])
    ffmpeg("-f", "concat", "-safe", "0", "-i", tramos / "lista.txt", "-i", musica,
           "-filter_complex", "[1:a]loudnorm=I=-14:TP=-1.5:LRA=11,aresample=48000[a]",
           "-map", "0:v", "-map", "[a]", "-t", total,
           "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-profile:v", "high", "-pix_fmt", "yuv420p",
           "-r", FPS, "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", a.salida)
    print(a.salida)


if __name__ == "__main__":
    main()
