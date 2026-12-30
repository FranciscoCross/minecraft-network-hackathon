#!/usr/bin/env python3
"""Trofeos fieles a las dos marcas: la mascota de Craftech como en el logo (mascota-fiel.scad) sobre bloques de Minecraft
con sus proporciones de 16 x 16 píxeles, sosteniendo un objeto del juego. Sin texto inventado en las caras del bloque:
el texto va en un cartel de pared, como en el juego.

    fiel-1  bloque de pasto + cartel  + diamante
    fiel-2  bloque de oro   + cartel  + espada de diamante
    fiel-3  mesa de crafteo (Craftech / crafting) + pico de diamante

    python3 generar_fiel.py
    openscad -D 'pieza="armado"' -o boceto.png fiel-1.scad

Cada pieza usa hasta 4 rollos del stock (PLA). Bloques de 64 mm (4 mm por píxel); la mascota es un cubo de 40 mm.
"""
import random

from generar import AQUI, COLORES, PICO, agregar, cubos, pixel_art, texto

PX, N = 4.0, 16

# Objetos del juego en pixel art propio (proporciones de Minecraft, no copias de sus texturas).
DIAMANTE = [  # gema: corona plana arriba, dos puntas al costado y la punta abajo
    "....KKKKKKKK....",
    "...KWWAAAAAAK...",
    "..KWAWAAAAATAK..",
    ".KWAAAAAAAAATTK.",
    "KAAAAAAAAAAAATTK",
    ".KTAAAAAAAAATTK.",
    "..KTAAAAAAATTK..",
    "...KTAAAAATTK...",
    "....KTAAATTK....",
    ".....KTATTK.....",
    "......KTTK......",
    ".......KK.......",
]
ESPADA = [
    ".............KKK",
    "............KWAK",
    "...........KWAK.",
    "..........KWAK..",
    ".........KWAK...",
    "........KWAK....",
    "...KK..KWAK.....",
    "...KTKKWAK......",
    "....KTAAK.......",
    ".....KTK........",
    "....KBKTK.......",
    "...KBK.KK.......",
    "..KBK...........",
    ".KTK............",
    ".KK.............",
]
OBJETO = {"K": "marino", "W": "blanco", "A": "cian", "T": "cian_oscuro", "B": "marron", "C": "cian"}


def cascara(color_de):
    """Bloque hueco de 16x16x16: color_de(cara, u, v) -> color; cara: arriba, abajo, frente, atras, izq, der."""
    vox = {}
    for x in range(N):
        for y in range(N):
            for z in range(N):
                if 0 < x < N - 1 and 0 < y < N - 1 and 0 < z < N - 1:
                    continue
                if z == N - 1: cara, u, v = "arriba", x, y
                elif z == 0: cara, u, v = "abajo", x, y
                elif y == 0: cara, u, v = "frente", x, z
                elif y == N - 1: cara, u, v = "atras", N - 1 - x, z
                elif x == 0: cara, u, v = "izq", N - 1 - y, z
                else: cara, u, v = "der", y, z
                vox[(x, y, z)] = color_de(cara, u, v)
    return cubos(vox, PX)


def relieve(cara_arriba=True, caras_lado=(), prob=0.2, semilla=5, zmax=N):
    """Píxeles que sobresalen 0,6 mm: la textura sin agregar colores (Minecraft tiene ruido en cada textura)."""
    r, out = random.Random(semilla), []
    if cara_arriba:
        for x in range(N):
            for y in range(N):
                if r.random() < prob:
                    out.append(f"translate([{x * PX},{y * PX},{N * PX}]) cube([{PX},{PX},0.6]);")
    for cara in caras_lado:
        for i in range(N):
            for z in range(1, zmax):
                if r.random() < prob:
                    p = {"frente": (i * PX, -0.6, z * PX, PX, 0.6, PX), "atras": (i * PX, N * PX, z * PX, PX, 0.6, PX),
                         "izq": (-0.6, i * PX, z * PX, 0.6, PX, PX), "der": (N * PX, i * PX, z * PX, 0.6, PX, PX)}[cara]
                    out.append("translate([%.2f,%.2f,%.2f]) cube([%.2f,%.2f,%.2f]);" % p)
    return out


def cartel(piezas, color_tabla, color_texto, lineas=("GANADORES", "HACKATON", "30.10.2026")):
    """Cartel de pared de Minecraft en el frente del bloque: una tabla de 60 x 30 x 3 mm con cuatro renglones."""
    agregar(piezas, color_tabla, ["translate([2,-3,14]) cube([60,3,30]);"])
    z = 14 + 30 - 9
    for t in lineas:
        agregar(piezas, color_texto, texto(t, 32, z, 1.1, y=-3.8, prof=0.8))
        z -= 8.5


def teton(piezas, color):
    agregar(piezas, color, [f"translate([{N * PX / 2},{N * PX / 2},{N * PX}]) cylinder(d=10,h=6,$fn=32);"])


# ------------------------------------------------------------------------------------------------ bloques
def pasto():
    # Lado: tierra con el pasto que cae de arriba en mechones de 1 a 4 píxeles, como en el juego.
    r = random.Random(21)
    caida = [r.choice([1, 1, 2, 2, 3, 4]) for _ in range(N * 4)]
    idx = {"frente": 0, "der": 1, "atras": 2, "izq": 3}

    def c(cara, u, v):
        if cara == "arriba": return "verde"
        if cara == "abajo": return "marron"
        return "verde" if v >= N - caida[idx[cara] * N + u] else "marron"
    p = cascara(c)
    agregar(p, "verde", relieve(True, (), 0.22, 3))
    agregar(p, "marron", relieve(False, ("izq", "der", "atras"), 0.16, 4, zmax=N - 4))
    cartel(p, "oro_oscuro", "marino")
    teton(p, "verde")
    return p


def bloque_oro():
    # Cara del bloque de oro: borde claro arriba y a la izquierda, oscuro abajo y a la derecha, y destellos adentro.
    def c(cara, u, v):
        if u == 0 or v == N - 1: return "amarillo"
        if u == N - 1 or v == 0: return "oro_oscuro"
        if (u, v) in ((2, 12), (3, 11), (3, 12), (12, 3), (11, 4), (6, 9), (9, 6)): return "amarillo"
        if (u, v) in ((13, 2), (12, 2), (4, 4), (11, 11)): return "oro_oscuro"
        return "oro"
    p = cascara(c)
    cartel(p, "oro_oscuro", "marino")
    teton(p, "oro")
    return p


def mesa_crafteo():
    # Arriba: tablones con la grilla de 3x3 del crafteo. Costados: el canto de la mesa arriba y tablones verticales;
    # adelante, colgadas, una sierra y un martillo (en plateado).
    herramientas = {
        # sierra: hoja plateada que se angosta hacia abajo, con dientes, y el mango chocolate arriba
        **{(u, v): "gris" for v in range(3, 10) for u in range(3, 6 if v < 6 else 7)},
        **{(7 if v >= 6 else 6, v): "marino" for v in range(3, 10, 2)},
        **{(u, v): "marron" for u in range(3, 7) for v in (10, 11)},
        # martillo: cabeza plateada, mango chocolate
        **{(u, v): "gris" for u in range(9, 14) for v in (10, 11)},
        **{(11, v): "marron" for v in range(3, 10)},
    }

    def c(cara, u, v):
        if cara == "arriba":
            borde = u in (0, N - 1) or v in (0, N - 1)
            grilla = (2 <= u <= 13 and 2 <= v <= 13) and (u in (2, 6, 9, 13) or v in (2, 6, 9, 13))
            if grilla: return "marino"
            if borde: return "marron"
            return "marron" if v % 4 == 3 else "oro_oscuro"
        if cara == "abajo": return "marron"
        if v >= N - 3: return "marron" if v == N - 3 else "oro_oscuro"   # el canto de la tabla
        if cara == "frente" and (u, v) in herramientas: return herramientas[(u, v)]
        if u in (0, N - 1): return "marron"                                # patas
        return "marron" if u % 4 == 3 else "oro_oscuro"                    # tablones verticales
    p = cascara(c)
    # Atrás, chiquito; espejado para que se lea mirando desde atrás.
    agregar(p, "marino", [f"mirror([1,0,0]) translate([{-N * PX},0,0]) {{ {l} }}" for l in texto("HACKATON 30.10.2026", 32, 22, 0.8, y=N * PX, prof=0.6)])
    teton(p, "oro_oscuro")
    return p


# ------------------------------------------------------------------------------------------------ armado
def modulo(nombre, piezas):
    lineas = []
    for c, cs in piezas.items():
        lineas.append(f'  if (color_sel == "" || color_sel == "{c}") color("{COLORES[c]}") union() {{')
        lineas += ["    " + x for x in cs]
        lineas.append("  }")
    return f"module {nombre}() {{\n" + "\n".join(lineas) + "\n}\n"


def escribir(n, titulo, base, objeto, pos_objeto, giro_objeto=0):
    """La mascota va centrada sobre el tetón; el objeto, en la pinza derecha (centro de la "C": x 34, z 59 de la mascota)."""
    scad = [f"// {titulo}. Generado por generar_fiel.py: no editar a mano.",
            "use <mascota-fiel.scad>",
            'pieza = "armado";  // armado | explotado | base | mascota | objeto', 'color_sel = "";', "",
            modulo("p_base", base), modulo("p_objeto", objeto),
            f"module armado(e=0) {{\n  p_base();\n  translate([32,32,64+e*30]) mascota_fiel();\n"
            f"  translate([{pos_objeto[0]},{pos_objeto[1]},{pos_objeto[2]}+e*60]) rotate([0,{giro_objeto},0]) p_objeto();\n}}\n",
            'if (pieza == "armado") armado();\nelse if (pieza == "explotado") armado(1);\n'
            'else if (pieza == "base") p_base();\nelse if (pieza == "mascota") mascota_fiel();\nelse if (pieza == "objeto") p_objeto();\n']
    (AQUI / f"fiel-{n}.scad").write_text("\n".join(scad))


def main():
    # Pinza derecha de la mascota: centro de la "C" en x = 32 + 34 = 66, z = 64 + 59 = 123; el objeto mide 6 mm de
    # espesor (y de -3 a 3) y su punta de abajo entra en la pinza.
    diamante = pixel_art(DIAMANTE, OBJETO, 3.0, 6.0)   # 48 x 36 mm; la punta (columnas 7 y 8) entra en la pinza
    escribir(1, "Mascota fiel, bloque de pasto y diamante", pasto(), diamante, (66 - 8 * 3.0, -3, 119))
    # 4 colores: el brillo de la hoja va en Acqua (sin blanco). Girada 45° para que quede en alto, con el pomo en la pinza.
    espada = pixel_art(ESPADA, {**OBJETO, "W": "cian"}, 3.5, 6.0)
    escribir(2, "Mascota fiel, bloque de oro y espada de diamante", bloque_oro(), espada, (66 - 4, -3, 118), -45)
    pico = pixel_art(PICO, {"K": "marino", "W": "blanco", "C": "cian", "B": "marron"}, 3.0, 6.0)
    escribir(3, "Mascota fiel sobre la mesa de crafteo, con el pico de diamante", mesa_crafteo(), pico, (66 - 24, -3, 116))
    print("fiel-1..3.scad escritos")


if __name__ == "__main__":
    main()
