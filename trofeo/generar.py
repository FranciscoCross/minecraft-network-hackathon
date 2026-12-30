#!/usr/bin/env python3
"""Trofeos de la hackatón: la mascota de Craftech con algo de Minecraft, en 3 piezas de hasta 4 colores cada una.

Genera un archivo de OpenSCAD por diseño (trofeo-<n>.scad). Cada pieza se imprime por separado y se pega:

    1. bloque    bloque de pasto + mascota en vóxeles + pico de diamante
    2. diamante  bloque de mineral de diamante + mascota + diamante gigante en las dos pinzas
    3. logro     losa de pasto + cartel de "logro desbloqueado" + cabeza de la mascota en relieve
    4. copa      bloque de pasto + copa dorada + mascota asomándose desde adentro

    python3 generar.py
    openscad -D 'pieza="armado"' -o boceto.png trofeo-1.scad
    openscad -D 'pieza="mascota"' -D 'color_sel="turquesa"' -o mascota-turquesa.stl trofeo-1.scad

Medidas en mm. El pixel art del pico y del diamante es propio, no copiado de las texturas de Minecraft.
"""
import random
from pathlib import Path

AQUI = Path(__file__).resolve().parent
# Cada color es un rollo del stock de la impresora (Snapmaker U1, PLA; inventario del 29/10/2026). FILAMENTO dice cuál.
COLORES = {
    "verde": "#377a26", "verde_oscuro": "#185314", "marron": "#63452c", "blanco": "#f4f4f0",
    "turquesa": "#409cc1", "marino": "#222226", "naranja": "#ff7800", "cian": "#8ff0a4", "cian_oscuro": "#409cc1",
    "gris": "#77767b", "gris_oscuro": "#222226", "fondo_logro": "#222226", "amarillo": "#f6d32d",
    "oro": "#ddc94b", "oro_oscuro": "#c64600", "rojo": "#ed333b", "violeta": "#9141ac", "rosa": "#f78af1",
}
FILAMENTO = {
    "verde": "Verde Militar (3N3)", "verde_oscuro": "Kriptonia (Printalot)", "marron": "Chocolate (Grilon)",
    "blanco": "Blanco (Filar, quedan 93 g)", "turquesa": "Turquesa (Grilon)", "marino": "Negro (3N3)", "naranja": "Naranja (3N3)",
    "cian": "Acqua (Printalot)", "cian_oscuro": "Turquesa (Grilon)", "gris": "Plateado (3N3)", "gris_oscuro": "Negro (3N3)",
    "fondo_logro": "Negro (3N3)", "amarillo": "Amarillo (3N3)", "oro": "Gold Silk (Gst3D)", "oro_oscuro": "Cobre (3N3)",
    "rojo": "Rojo (Hellbot)", "violeta": "Nebula Astra (Grilon)", "rosa": "Salmón (Grilon)",
}
HOLGURA = 0.3


# ------------------------------------------------------------------------------------------------ utilidades
def cubos(vox, tam):
    """{(x, y, z): color} -> {color: [cubos de OpenSCAD]}, uniendo vóxeles vecinos en x."""
    por_color, filas = {}, {}
    for (x, y, z), c in vox.items():
        filas.setdefault((y, z, c), []).append(x)
    for (y, z, c), xs in filas.items():
        xs.sort()
        ini = prev = xs[0]
        for x in xs[1:] + [None]:
            if x is not None and x == prev + 1:
                prev = x
                continue
            por_color.setdefault(c, []).append(
                f"translate([{ini * tam:.2f},{y * tam:.2f},{z * tam:.2f}]) cube([{(prev - ini + 1) * tam:.2f},{tam:.2f},{tam:.2f}]);")
            if x is not None:
                ini = prev = x
    return por_color


def agregar(piezas, color, lineas):
    piezas.setdefault(color, []).extend(lineas)
    return piezas


def pixel_art(filas, nombres, px, espesor, plano="xz"):
    """Pixel art extruido: en el plano xz (de pie, espesor en y) o xy (acostado, espesor en z)."""
    piezas, alto = {}, len(filas)
    for f, linea in enumerate(filas):
        for c, ch in enumerate(linea):
            if ch in nombres:
                pos = (c * px, 0, (alto - 1 - f) * px) if plano == "xz" else (c * px, (alto - 1 - f) * px, 0)
                tam = (px, espesor, px) if plano == "xz" else (px, px, espesor)
                agregar(piezas, nombres[ch], ["translate([%.2f,%.2f,%.2f]) cube([%.2f,%.2f,%.2f]);" % (pos + tam)])
    return piezas


FUENTE = {  # 3x5
    "A": ["010", "101", "111", "101", "101"], "B": ["110", "101", "110", "101", "110"], "C": ["011", "100", "100", "100", "011"],
    "D": ["110", "101", "101", "101", "110"], "E": ["111", "100", "110", "100", "111"], "G": ["011", "100", "101", "101", "011"],
    "H": ["101", "101", "111", "101", "101"], "I": ["111", "010", "010", "010", "111"], "K": ["101", "110", "100", "110", "101"],
    "L": ["100", "100", "100", "100", "111"], "N": ["101", "111", "111", "111", "101"], "O": ["010", "101", "101", "101", "010"],
    "Q": ["010", "101", "101", "110", "011"], "R": ["110", "101", "110", "101", "101"], "S": ["011", "100", "010", "001", "110"],
    "T": ["111", "010", "010", "010", "010"], "U": ["101", "101", "101", "101", "111"], "!": ["010", "010", "010", "000", "010"],
    "0": ["111", "101", "101", "101", "111"], "1": ["010", "110", "010", "010", "111"], "2": ["110", "001", "010", "100", "111"],
    "3": ["110", "001", "010", "001", "110"], "6": ["011", "100", "111", "101", "111"], ".": ["000", "000", "000", "000", "010"],
    " ": ["000", "000", "000", "000", "000"], "°": ["010", "101", "010", "000", "000"],
    "P": ["110", "101", "110", "100", "100"], "M": ["101", "111", "111", "101", "101"], "Z": ["111", "001", "010", "100", "111"],
    "W": ["101", "101", "111", "111", "101"], "Y": ["101", "101", "010", "010", "010"], "V": ["101", "101", "101", "101", "010"],
}


def texto(t, centro_x, base_z, px, y=-1.0, prof=1.0):
    """Texto pixelado en relieve sobre el plano xz (mirando hacia -y)."""
    ancho = len(t) * 4 * px - px
    x0, salida = centro_x - ancho / 2, []
    for i, ch in enumerate(t):
        for fila, bits in enumerate(FUENTE[ch]):
            for col, b in enumerate(bits):
                if b == "1":
                    salida.append("translate([%.2f,%.2f,%.2f]) cube([%.2f,%.2f,%.2f]);" % (
                        x0 + (i * 4 + col) * px, y, base_z + (4 - fila) * px, px, prof, px))
    return salida


# ------------------------------------------------------------------------------------------------ bloques de base
def bloque(tipo, n=16, px=4.0, lineas=(), tetones=(), semilla=7):
    """Bloque de Minecraft hueco (cáscara de un píxel). tipo: pasto o diamante (mineral). lineas: [(texto, z, px)]."""
    r = random.Random(semilla)
    vox = {}
    for x in range(n):
        for y in range(n):
            for z in range(n):
                if 0 < x < n - 1 and 0 < y < n - 1 and 0 < z < n - 1:
                    continue
                if tipo == "pasto":
                    arriba = z == n - 1
                    borde = z >= n - 3 - (1 if (x * 7 + y * 3) % 5 == 0 else 0)
                    vox[(x, y, z)] = ("verde_oscuro" if r.random() < 0.3 else "verde") if arriba or borde else "marron"
                elif tipo == "tnt":  # rojo con rayas, banda clara al medio y la tapa gris con la mecha
                    if z == n - 1 or z == 0:
                        vox[(x, y, z)] = "gris"
                    elif 6 <= z <= 10:
                        vox[(x, y, z)] = "gris"
                    else:
                        lateral = x if y in (0, n - 1) else y
                        vox[(x, y, z)] = "marino" if lateral % 4 == 3 else "rojo"
                else:  # piedra con vetas de diamante
                    vox[(x, y, z)] = "gris_oscuro" if r.random() < 0.28 else "gris"
    if tipo == "diamante":  # manchas de diamante en las caras visibles (de 2x2 con borde)
        for _ in range(26):
            cara = r.randrange(5)
            a, b = r.randrange(1, n - 3), r.randrange(1, n - 3)
            for da in (0, 1):
                for db in (0, 1):
                    p = {0: (a + da, 0, b + db), 1: (a + da, n - 1, b + db), 2: (0, a + da, b + db), 3: (n - 1, a + da, b + db),
                         4: (a + da, b + db, n - 1)}[cara]
                    if cara == 0 and 2 <= b + db <= 9:  # adelante queda el texto
                        continue
                    vox[p] = "cian" if (da + db) % 2 == 0 else "blanco"
    piezas = cubos(vox, px)
    if tipo == "pasto":  # textura de la tierra en relieve, sin otro color
        rel = []
        for cara in range(4):
            for i in range(n):
                for z in range(1, n - 4):
                    if r.random() < 0.18 and not (cara == 0 and 2 <= z <= 9):
                        p = [(i * px, -0.6, z * px, px, 0.6, px), (i * px, n * px, z * px, px, 0.6, px),
                             (-0.6, i * px, z * px, 0.6, px, px), (n * px, i * px, z * px, 0.6, px, px)][cara]
                        rel.append("translate([%.2f,%.2f,%.2f]) cube([%.2f,%.2f,%.2f]);" % p)
        agregar(piezas, "marron", rel)
    if tipo == "tnt":  # mecha en la tapa
        agregar(piezas, "marino", [f"translate([{n * px / 2 - 2},{n * px / 2 - 2},{n * px}]) cube([4,4,6]);"])
    for (t, z, tpx) in lineas:
        agregar(piezas, "marino" if tipo == "tnt" else "blanco", texto(t, n * px / 2, z, tpx))
    tet_color = {"pasto": "verde", "tnt": "gris"}.get(tipo, "gris")
    for (x0, y0, ax, ay, alto) in tetones:
        agregar(piezas, tet_color, [f"translate([{x0},{y0},{n * px}]) cube([{ax},{ay},{alto}]);"])
    return piezas


def losa_pasto(largo, fondo, alto_px=3, px=4.0, ranura=None):
    """Losa de pasto (media altura) con una ranura para pararse el cartel. ranura: (x, y, ancho, prof, alto)."""
    r = random.Random(3)
    nx, ny = int(largo / px), int(fondo / px)
    vox = {}
    for x in range(nx):
        for y in range(ny):
            for z in range(alto_px):
                vox[(x, y, z)] = ("verde_oscuro" if r.random() < 0.3 else "verde") if z >= alto_px - 1 else "marron"
    piezas = cubos(vox, px)
    if ranura:  # la ranura se resta en el módulo (ver escribir)
        piezas["_resta"] = ["translate([%.2f,%.2f,%.2f]) cube([%.2f,%.2f,%.2f]);" % ranura]
    return piezas


# ------------------------------------------------------------------------------------------------ la mascota
def mascota(n=10, px=4.0, brazos=True, hueco_pinza=4, alto_brazo=8):
    """El robot de Craftech en vóxeles: cubo con aristas marino, ojo blanco y naranja y brazos en alto con pinzas."""
    vox = {}
    for x in range(n):
        for y in range(n):
            for z in range(n):
                if 0 < x < n - 1 and 0 < y < n - 1 and 0 < z < n - 1:
                    continue
                vox[(x, y, z)] = "marino" if sum(v in (0, n - 1) for v in (x, y, z)) >= 2 else "turquesa"
    c, esc = (n - 1) / 2, n / 10
    for x in range(1, n - 1):
        for z in range(1, n - 1):
            d = ((x - c) ** 2 + (z - c) ** 2) ** 0.5
            if d <= 1.6 * esc:
                vox[(x, 0, z)] = "naranja"
            elif d <= 3.1 * esc:
                vox[(x, 0, z)] = "blanco"
    if brazos:
        ym = n // 2 - 1
        z_sal = int(n * 0.6)
        for lado in (-1, 1):
            cols = [-3, -2] if lado < 0 else [n + 1, n + 2]
            puente = [-1] if lado < 0 else [n]
            for z in (z_sal, z_sal + 1):
                for y in (ym, ym + 1):
                    for x in puente + ([cols[1]] if lado < 0 else [cols[0]]):
                        vox[(x, y, z)] = "turquesa"
            for z in range(z_sal, n + alto_brazo - 3):
                for y in (ym, ym + 1):
                    for x in cols:
                        vox[(x, y, z)] = "marino" if z % 2 == 0 else "turquesa"
            zp = n + alto_brazo - 3
            medio = (cols[0] + cols[1]) / 2
            x_izq, x_der = int(medio - hueco_pinza / 2 - 0.5), int(medio + hueco_pinza / 2 + 0.5)
            for y in range(ym - 1, ym + 3):
                for x in range(x_izq, x_der + 1):
                    vox[(x, y, zp)] = "turquesa"
                for x in (x_izq, x_der):
                    for z in (zp + 1, zp + 2, zp + 3):
                        vox[(x, y, z)] = "turquesa"
    return cubos(vox, px)


def agujeros_mascota(pos):
    """Agujeros en la base de la mascota para los tetones: pos = [(x, y, ancho, fondo, alto)] en coordenadas de la mascota."""
    return "".join("translate([%.2f,%.2f,-0.01]) cube([%.2f,%.2f,%.2f]);" % (x - HOLGURA, y - HOLGURA, a + 2 * HOLGURA, b + 2 * HOLGURA, h + HOLGURA)
                   for (x, y, a, b, h) in pos)


# ------------------------------------------------------------------------------------------------ pixel art propio
PICO = [
    "....KKKKKKKK....", "..KKWWCCCCCCKK..", ".KWWCCCCCCCCCCK.", "KWCCCKKKKKKCCCCK", "KCCKK.KBBK.KKCCK", "KCK...KBBK...KCK",
    "KK....KBBK....KK", "......KBBK......", "......KBBK......", "......KBBK......", "......KBBK......", "......KBBK......",
    "......KBBK......", "......KBBK......", "......KBBK......", "......KKKK......",
]
DIAMANTE = [
    ".....KKKKKKKKK.....",
    "....KWWWCCCCCCK....",
    "...KWWCCCCCCCDDK...",
    "..KWCCCCCCCCCCDDK..",
    ".KCCCCCCCCCCCCCDDK.",
    "KKKKKKKKKKKKKKKKKKK",
    ".KCCCCCCCCCCCCCDDK.",
    "..KCCCCCCCCCCCDDK..",
    "...KCCCCCCCCCDDK...",
    "....KCCCCCCCDDK....",
    ".....KCCCCCDDK.....",
    "......KCCCDDK......",
    ".......KCCDK.......",
    "........KDK........",
    ".........K.........",
]
COPA = [  # de frente; se extruye con profundidad y se le agrega el hueco de arriba en escribir()
    "KKKKKKKKKKKKKKKK",
    "KOOOOOOOOOOOOOOK",
    ".KOOOOOOOOOOOOK.",
    ".KOOOOOOOOOOODK.",
    "..KOOOOOOOOODK..",
    "...KOOOOOOODK...",
    "....KKOOOODKK...",
    "......KOOK......",
    "......KODK......",
    ".....KOOODK.....",
    "...KKKKKKKKKK...",
    "...KOOOOOOODK...",
    "...KKKKKKKKKK...",
]


# Cabezas de mob para marcar la mesa de cada equipo (caras propias de 8x8, inspiradas en los mobs).
CARAS = {
    "creeper": (["GDGGGGDG", "GGDGGDGG", "GKKGGKKG", "GKKGGKKG", "GGGKKGGG", "GGKKKKGG", "GGKKKKGG", "GDKGGKDG"],
                {"G": "verde", "D": "verde_oscuro", "K": "marino"}, "verde", "marino"),
    "enderman": (["KKKKKKKK", "KKKKKKKK", "KKKKKKKK", "KKKKKKKK", "PRPKKPRP", "KKKKKKKK", "KKKKKKKK", "KKKKKKKK"],
                 {"K": "marino", "P": "violeta", "R": "rosa"}, "marino", "violeta"),
    "zombie": (["DDDDDDDD", "DGGDDGGD", "GGGGGGGG", "GKKGGKKG", "GGGDDGGG", "GGDGGDGG", "GGDDDDGG", "GGGGGGGG"],
               {"G": "verde", "D": "verde_oscuro", "K": "marino"}, "verde", "marino"),
    "skeleton": (["SSSSSSSS", "SSSSSSSS", "SKKSSKKS", "SKKSSKKS", "SSSKKSSS", "SSSSSSSS", "SKKKKKKS", "SSSSSSSS"],
                 {"S": "gris", "K": "marino"}, "gris", "marino"),
    "wither": (["KKKKKKKK", "KKKKKKKK", "KSSKKSSK", "KBSKKSBK", "KKKKKKKK", "KKKKKKKK", "KSKSKSKK", "KKKKKKKK"],
               {"K": "marino", "S": "gris", "B": "blanco"}, "marino", "gris"),
}


def cabeza_mob(nombre, px=5.0):
    filas, nombres, fondo, letra = CARAS[nombre]
    n = 8
    vox = {}
    for x in range(n):
        for y in range(n):
            for z in range(n):
                if 0 < x < n - 1 and 0 < y < n - 1 and 0 < z < n - 1:
                    continue
                vox[(x, y, z)] = fondo
    for f, linea in enumerate(filas):
        for c, ch in enumerate(linea):
            vox[(c, 0, n - 1 - f)] = nombres[ch]
    piezas = cubos(vox, px)
    # El nombre del equipo atrás, en relieve (mirando hacia +y).
    t = nombre.upper()
    tpx = min(1.6, (n * px - 4) / (len(t) * 4 - 1))
    letras = texto(t, n * px / 2, n * px / 2 - 2.5 * tpx, tpx, y=n * px, prof=1.0)
    agregar(piezas, letra, [f"mirror([1,0,0]) translate([{-n * px},0,0]) {{ {l} }}" for l in letras])
    return piezas


# Llavero de la mascota de frente, para cada participante (pixel art propio, 3 mm por píxel, con un agujero arriba).
LLAVERO = [
    ".T.T..........T.T.",
    ".TTT..........TTT.",
    "..K.....KK.....K..",
    "..T....KKKK....T..",
    "..K.....KK.....K..",
    "..T..KKKKKKKK..T..",
    "..TTTKTTTTTTKTTT..",
    ".....KTWWWWTK.....",
    ".....KWWNNWWK.....",
    ".....KWWNNWWK.....",
    ".....KTWWWWTK.....",
    ".....KTTTTTTK.....",
    ".....KKKKKKKK.....",
]


def llavero():
    p = pixel_art(LLAVERO, {"T": "turquesa", "K": "marino", "W": "blanco", "N": "naranja"}, 3.0, 4.0, plano="xy")
    alto = len(LLAVERO)
    p["_resta"] = [f"translate([{9 * 3},{(alto - 1 - 3) * 3 + 1.5},-1]) cylinder(d=4,h=6,$fn=24);"]
    return p


# ------------------------------------------------------------------------------------------------ OpenSCAD
def modulo(nombre, piezas):
    resta = piezas.pop("_resta", None)
    lineas = []
    for c, cs in piezas.items():
        lineas.append(f'  if (color_sel == "" || color_sel == "{c}") color("{COLORES[c]}") difference() {{ union() {{')
        lineas += ["    " + x for x in cs]
        lineas.append("  } " + ("".join(resta) if resta else "") + " }")
    return f"module {nombre}() {{\n" + "\n".join(lineas) + "\n}\n"


def escribir(n, titulo, piezas, armado, sep):
    """piezas: {nombre: dict de colores}; armado: {nombre: (x, y, z)}; sep: {nombre: desplazamiento z del despiece}."""
    scad = [f"// {titulo}. Generado por generar.py: no editar a mano.", 'pieza = "armado";  // armado | explotado | ' + " | ".join(piezas),
            'color_sel = "";', ""]
    for nom, p in piezas.items():
        scad.append(modulo(f"p_{nom}", dict(p)))
    cuerpo = "\n".join(f"  translate([{x},{y},{z}+e*{sep.get(nom, 0)}]) p_{nom}();" for nom, (x, y, z) in armado.items())
    scad.append(f"module armado(e=0) {{\n{cuerpo}\n}}\n")
    ramas = ['if (pieza == "armado") armado();', 'else if (pieza == "explotado") armado(1);']
    ramas += [f'else if (pieza == "{nom}") p_{nom}();' for nom in piezas]
    scad.append("\n".join(ramas) + "\n")
    (AQUI / f"trofeo-{n}.scad").write_text("\n".join(scad))


def main():
    texto_base = [("HACKATON", 26, 1.5), ("30.10.2026", 15, 1.2)]
    tet = [(16, 28, 8, 8, 4), (40, 28, 8, 8, 4)]           # tetones de la base de 64 mm
    agu = [(4, 16, 8, 8, 4), (28, 16, 8, 8, 4)]            # sus agujeros, en coordenadas de la mascota (desplazada 12 mm)

    # 1. La mascota hecha bloque
    m = mascota()
    m["_resta"] = [agujeros_mascota(agu)]
    escribir(1, "La mascota hecha bloque", {
        "base": bloque("pasto", lineas=texto_base, tetones=tet),
        "mascota": m,
        "pico": pixel_art(PICO, {"K": "marino", "W": "blanco", "C": "cian", "B": "marron"}, 3.0, 9.0),
    }, {"base": (0, 0, 0), "mascota": (12, 12, 64), "pico": (36, 27.5, 128)}, {"mascota": 30, "pico": 60})

    # 2. Trofeo de diamante: la mascota sostiene un diamante con las dos pinzas
    m2 = mascota()
    m2["_resta"] = [agujeros_mascota(agu)]
    escribir(2, "Trofeo de diamante", {
        "base": bloque("diamante", lineas=texto_base, tetones=tet, semilla=11),
        "mascota": m2,
        "diamante": pixel_art(DIAMANTE, {"K": "marino", "W": "blanco", "C": "cian", "D": "cian_oscuro"}, 4.0, 10.0),
    }, {"base": (0, 0, 0), "mascota": (12, 12, 64), "diamante": (-6, 27, 104)}, {"mascota": 30, "diamante": 70})

    # 3. Logro desbloqueado: cartel de pie en una losa de pasto, con la cabeza de la mascota en relieve
    ancho, alto, esp = 156.0, 52.0, 6.0
    cartel = {}
    agregar(cartel, "fondo_logro", [f"cube([{ancho},{esp},{alto}]);"])
    agregar(cartel, "gris", [f"translate([0,-1,0]) difference() {{ cube([{ancho},1,{alto}]); translate([3,-1,3]) cube([{ancho - 6},3,{alto - 6}]); }}"])
    agregar(cartel, "amarillo", texto("LOGRO DESBLOQUEADO!", 104, 33, 1.3, y=-1.5, prof=1.5))
    agregar(cartel, "blanco", texto("GANADORES HACKATON", 104, 19, 1.3, y=-1.5, prof=1.5) + texto("30.10.2026", 104, 7, 1.2, y=-1.5, prof=1.5))
    agregar(cartel, "gris", ["translate([8,-1,8]) cube([38,1,38]);"])  # el cuadro del ícono
    cabeza = mascota(n=8, px=4.0, brazos=False)
    escribir(3, "Logro desbloqueado", {
        "losa": losa_pasto(180, 48, ranura=(12, 18 - HOLGURA, 4, ancho + 2 * HOLGURA, esp + 2 * HOLGURA, 8.01)),
        "cartel": cartel,
        "cabeza": cabeza,
    }, {"losa": (0, 0, 0), "cartel": (12.3, 18, 4), "cabeza": (23.3, 18 - 32 - 1, 15)}, {"cartel": 30, "cabeza": 0})

    # 4. Copa con la mascota asomándose: copa dorada extruida, con un hueco arriba donde va la mascota chica
    copa = pixel_art(COPA, {"K": "oro_oscuro", "O": "oro", "D": "marron"}, 4.0, 40.0)
    copa["_resta"] = ["translate([12,6,44]) cube([40,28,20]);"]  # hueco de 8 mm de hondo en el borde de la copa
    agregar(copa, "blanco", texto("1°", 32, 30, 2.0, y=-1, prof=1))
    chica = mascota(n=8, px=3.5, brazos=True, hueco_pinza=3, alto_brazo=6)
    escribir(4, "Copa con la mascota", {
        "base": bloque("pasto", lineas=texto_base),
        "copa": copa,
        "mascota": chica,
    }, {"base": (0, 0, 0), "copa": (0, 12, 64), "mascota": (18, 18, 64 + 44)}, {"copa": 30, "mascota": 70})
    # 5. TNT: la mascota sobre un bloque de TNT, con el pico de diamante
    m5 = mascota()
    m5["_resta"] = [agujeros_mascota(agu)]
    escribir(5, "La mascota sobre TNT", {
        "base": bloque("tnt", lineas=[("HACKATON", 31, 1.6)], tetones=tet),
        "mascota": m5,
        "pico": pixel_art(PICO, {"K": "marino", "W": "blanco", "C": "cian", "B": "marron"}, 3.0, 9.0),
    }, {"base": (0, 0, 0), "mascota": (12, 12, 64), "pico": (36, 27.5, 128)}, {"mascota": 30, "pico": 60})

    # 6. Cabezas de mob para la mesa de cada equipo
    escribir(6, "Cabezas de mob por equipo", {nom: cabeza_mob(nom) for nom in CARAS},
             {nom: (i * 52, 0, 0) for i, nom in enumerate(CARAS)}, {})

    # 7. Llavero de la mascota
    escribir(7, "Llavero de la mascota", {"llavero": llavero()}, {"llavero": (0, 0, 0)}, {})
    print("trofeo-1..7.scad escritos")


if __name__ == "__main__":
    main()
