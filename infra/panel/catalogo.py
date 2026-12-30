#!/usr/bin/env python3
"""Catálogo de fallas para el panel: el de fallas.sh (JSON por la entrada estándar) con lo que dice la guía de
organizadores (docs/03-fallas-hackaton.md): qué cambia, el síntoma (lo que se tiene que ver al sembrarla), la solución,
qué mira el validador, el atajo y las notas de cada una. Así el panel no repite textos que se desactualizan.

    fallas.sh catalogo | catalogo.py docs/03-fallas-hackaton.md > catalogo.json

Sale con 1 si una falla de fallas.sh no está en la guía.
"""
import json
import re
import sys


def limpiar(celda):
    """Markdown de una celda a texto con `código` (lo dibuja el panel): sin enlaces ni negritas."""
    celda = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", celda)
    return re.sub(r"\*\*([^*]+)\*\*", r"\1", celda).strip()


def celdas(linea):
    return [c.strip() for c in linea.strip().strip("|").split(" | ")]


def main():
    catalogo = json.load(sys.stdin)
    guia = open(sys.argv[1], encoding="utf-8").read()
    filas, chequeos, notas = {}, {}, {}
    lineas = guia.splitlines()
    for n, linea in enumerate(lineas):
        # Las dos tablas empiezan con el id entre comillas invertidas: | `sg-nlb` | ... La del validador tiene los puntos
        # en la segunda celda: | `sg-nlb` | 100 | Qué mira el chequeo | Atajo |. La de fallas, el detalle:
        # | `dns-srv` (necesita subdominio) | Qué cambia | Síntoma | Solución | Variantes |
        m = re.match(r"^\| `([a-z0-9]+(?:-[a-z0-9]+)*)`", linea)
        if m:
            c = celdas(linea)
            if len(c) > 1 and c[1].isdigit():
                chequeos[m.group(1)] = {"puntos": int(c[1]), "chequeo": limpiar(c[2]), "atajo": limpiar(c[3]) if len(c) > 3 else ""}
            elif len(c) >= 4:
                filas[m.group(1)] = {"cambia": limpiar(c[1]), "sintoma": limpiar(c[2]), "solucion": limpiar(c[3])}
            continue
        # Notas: párrafos que empiezan con el id en negrita (**ruta-nat con …**, **sg-nlb con …**), enteros (hasta la
        # línea en blanco). El id lleva al menos un guion: así no toma otros párrafos en negrita.
        m = re.match(r"^\*\*([a-z0-9]+(?:-[a-z0-9]+)+)[ :][^*]*\*\*\s*(.+)$", linea)
        if m:
            parrafo = [m.group(2)]
            for siguiente in lineas[n + 1:]:
                if not siguiente.strip() or siguiente.startswith(("#", "|", "- ", "**")):
                    break
                parrafo.append(siguiente.strip())
            notas.setdefault(m.group(1), []).append(limpiar(" ".join(parrafo)))
    faltan = []
    for f in catalogo:
        if f["id"] not in filas:
            faltan.append(f["id"])
            continue
        f.update(filas[f["id"]])
        f.update(chequeos.get(f["id"], {}))
        f["nota"] = " ".join(notas.get(f["id"], []))
    if faltan:
        sys.exit(f"Faltan en {sys.argv[1]}: {', '.join(faltan)}")
    json.dump(catalogo, sys.stdout, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
