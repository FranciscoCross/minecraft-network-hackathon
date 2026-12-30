#!/usr/bin/env python3
"""Música de los videos: una pista chiptune original sintetizada acá mismo (sin muestras ni pistas de terceros, así que
no hay licencias de por medio). 120 BPM: un compás cada 2 s, así los cortes del guion caen en tiempos.

    python3 musica.py <guion.json> <salida.wav>

La forma sale de la clave "musica" del guion: una lista de [desde, hasta, tipo] en segundos. Tipos:
  intro     bajo que late en La, bombo, sirena y una subida en el último compás
  groove    bajo, arpegio y batería en La menor (Am F C G)
  melodia   groove con melodía
  tension   Dm y Am con bombo en negras
  redoble   redoble de caja que crece y subida
  festejo   Do mayor (C G Am F) con fanfarria y platillo
  final     acorde de Do mayor que queda sonando hasta el final
Requiere numpy.
"""
import json
import sys
import wave

import numpy as np

if len(sys.argv) != 3:
    sys.exit("uso: python3 musica.py <guion.json> <salida.wav>")
with open(sys.argv[1]) as f:
    PLAN = json.load(f)["musica"]

SR = 44100
BPM = 120
BEAT = 60 / BPM
DUR = float(max(h for _, h, _ in PLAN))
N = int(SR * DUR)
rng = np.random.default_rng(30)

izq = np.zeros(N)
der = np.zeros(N)


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


def env(n, a=0.005, d=0.08, s=0.6, r=0.05):
    t = np.arange(n) / SR
    largo = n / SR
    e = np.where(t < a, t / a, s + (1 - s) * np.exp(-(t - a) / d))
    cola = np.clip((largo - t) / r, 0, 1)
    return e * cola


def poner(señal, t, vol=1.0, pan=0.0):
    i = int(t * SR)
    if i >= N:
        return
    s = señal[: N - i] * vol
    izq[i : i + len(s)] += s * (1 - pan) / 2 * 2 ** 0.5
    der[i : i + len(s)] += s * (1 + pan) / 2 * 2 ** 0.5


def cuadrada(f, dur, ciclo=0.5, **kw):
    n = int(dur * SR)
    fase = (np.arange(n) * f / SR) % 1
    return np.where(fase < ciclo, 1.0, -1.0) * env(n, **kw)


def triangular(f, dur, **kw):
    n = int(dur * SR)
    fase = (np.arange(n) * f / SR) % 1
    return (4 * np.abs(fase - 0.5) - 1) * env(n, **kw)


def bombo(t, vol=0.9):
    n = int(0.22 * SR)
    tt = np.arange(n) / SR
    f = 45 + 110 * np.exp(-tt / 0.03)
    poner(np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tt / 0.07), t, vol)


def caja(t, vol=0.45):
    n = int(0.18 * SR)
    tt = np.arange(n) / SR
    ruido = rng.uniform(-1, 1, n)
    tono = np.sin(2 * np.pi * 190 * tt)
    poner((ruido * 0.8 + tono * 0.4) * np.exp(-tt / 0.05), t, vol)


def platillo(t, vol=0.12, largo=0.05, pan=0.2):
    n = int(0.25 * SR)
    tt = np.arange(n) / SR
    ruido = np.diff(rng.uniform(-1, 1, n + 1))   # derivada del ruido: se queda con los agudos
    poner(ruido * np.exp(-tt / largo), t, vol, pan)


def subida(t0, t1, vol=0.25):
    n = int((t1 - t0) * SR)
    tt = np.linspace(0, 1, n)
    ruido = np.diff(rng.uniform(-1, 1, n + 1)) * 0.6 + rng.uniform(-1, 1, n) * 0.4 * (1 - tt)
    poner(ruido * tt ** 2, t0, vol)


# Acordes (notas MIDI) y bajo
ACORDES = {
    "Am": (57, 60, 64), "F": (53, 57, 60), "C": (55, 60, 64), "G": (55, 59, 62),
    "Dm": (57, 62, 65),
}
RAIZ = {"Am": 45, "F": 41, "C": 48, "G": 43, "Dm": 50}


def compas_bajo(t, acorde, vol=0.32, patron="corcheas"):
    r = RAIZ[acorde]
    if patron == "late":   # negras, para la alerta
        for k in range(4):
            poner(triangular(hz(r), BEAT * 0.9, d=0.2, s=0.5), t + k * BEAT, vol)
        return
    for k in range(8):
        nota = r + (12 if k % 2 else 0)
        poner(triangular(hz(nota), BEAT / 2 * 0.9, d=0.1, s=0.5), t + k * BEAT / 2, vol)


def compas_arpegio(t, acorde, vol=0.06, pan=-0.35):
    notas = ACORDES[acorde]
    for k in range(16):
        m = notas[k % 3] + 12 * ((k // 3) % 2)
        poner(cuadrada(hz(m), BEAT / 4 * 0.8, ciclo=0.25, d=0.04, s=0.3), t + k * BEAT / 4, vol, pan)


def compas_bateria(t, caja_en=(1, 3), lleno=True):
    for k in range(4):
        if k in (0, 2) or lleno:
            bombo(t + k * BEAT, 0.9 if k in (0, 2) else 0.5)
        if k in caja_en:
            caja(t + k * BEAT)
    for k in range(8):
        platillo(t + k * BEAT / 2, 0.10 if k % 2 else 0.14)


def melodia(t, notas, vol=0.09, paso=BEAT / 2, pan=0.3):
    """notas: lista de (MIDI o None, duración en pasos)."""
    for m, d in notas:
        if m is not None:
            s = cuadrada(hz(m), paso * d * 0.92, ciclo=0.5, d=0.12, s=0.55, r=0.04)
            poner(s, t, vol, pan)
            poner(s, t + 0.375, vol * 0.35, -pan)   # eco de un tiempo y medio
        t += paso * d


# Frases de la melodía (corcheas), una por compás
FRASE = {
    "Am": [(69, 1), (72, 1), (76, 1), (81, 2), (79, 1), (76, 1), (74, 1)],
    "F": [(77, 1), (76, 1), (72, 1), (69, 2), (72, 1), (74, 1), (76, 1)],
    "C": [(76, 1), (79, 1), (76, 1), (72, 1), (74, 1), (76, 1), (79, 2)],
    "G": [(83, 2), (81, 1), (79, 1), (74, 2), (79, 1), (81, 1)],
}
FANFARRIA = {
    "C": [(67, 1), (72, 1), (76, 1), (79, 5)],
    "G": [(79, 1), (77, 1), (74, 1), (71, 1), (74, 4)],
    "Am": [(72, 1), (76, 1), (81, 2), (79, 2), (76, 2)],
    "F": [(77, 2), (76, 2), (74, 2), (72, 1), (74, 1)],
}

SECUENCIA = ["Am", "F", "C", "G"]
FEST = ["C", "G", "Am", "F"]


def compases(desde, hasta):
    """Inicios de compás (2 s) completos dentro de la sección."""
    t = desde
    while t + 2 <= hasta + 1e-9:
        yield t
        t += 2


def intro(desde, hasta):
    for t in compases(desde, hasta):
        compas_bajo(t, "Am", vol=0.34, patron="late")
        for k in range(4):
            bombo(t + k * BEAT, 0.7)
            poner(cuadrada(hz(81 if k % 2 == 0 else 76), BEAT * 0.85, ciclo=0.25, d=0.3, s=0.7), t + k * BEAT, 0.05, 0.25)
    subida(max(desde, hasta - 2), hasta, 0.22)


def groove(desde, hasta, con_melodia):
    for c, t in enumerate(compases(desde, hasta)):
        acorde = SECUENCIA[c % 4]
        compas_bajo(t, acorde)
        compas_arpegio(t, acorde)
        compas_bateria(t, lleno=c >= 1)
        if con_melodia:
            melodia(t, FRASE[acorde])
        elif c % 4 == 3:   # redoble corto cada cuatro compases
            for k in range(4):
                caja(t + 1.5 + k * BEAT / 8, 0.25 + k * 0.05)


def tension(desde, hasta):
    for c, t in enumerate(compases(desde, hasta)):
        acorde = ["Dm", "Am"][c % 2]
        compas_bajo(t, acorde, vol=0.3)
        compas_arpegio(t, acorde, vol=0.07)
        for k in range(4):
            bombo(t + k * BEAT, 0.8)


def redoble(desde, hasta):
    n = int(round((hasta - desde) / (BEAT / 4)))
    for k in range(n):   # semicorcheas que crecen hasta el final de la sección
        caja(desde + k * BEAT / 4, 0.15 + 0.4 * k / max(n - 1, 1))
    subida(desde, hasta, 0.3)


def festejo(desde, hasta):
    platillo(desde, 0.45, largo=0.6)
    for c, t in enumerate(compases(desde, hasta)):
        acorde = FEST[c % 4]
        compas_bajo(t, acorde, vol=0.34)
        compas_arpegio(t, acorde, vol=0.07, pan=-0.4)
        compas_bateria(t)
        melodia(t, FANFARRIA[acorde], vol=0.11)


def final(desde, hasta):
    platillo(desde, 0.4, largo=1.2)
    bombo(desde, 1.0)
    largo = hasta - desde
    for m in (48, 60, 64, 67, 72):   # acorde de Do mayor
        poner(cuadrada(hz(m), largo, ciclo=0.5, d=1.2, s=0.25, r=min(1.0, largo / 2)), desde, 0.05)
        poner(triangular(hz(m), largo, d=1.5, s=0.3, r=min(1.0, largo / 2)), desde, 0.12)


TIPOS = {"intro": intro, "groove": lambda d, h: groove(d, h, False), "melodia": lambda d, h: groove(d, h, True),
         "tension": tension, "redoble": redoble, "festejo": festejo, "final": final}
for desde, hasta, tipo in PLAN:
    TIPOS[tipo](desde, hasta)

# Mezcla: normalizar, saturación suave y fundido al final
mezcla = np.stack([izq, der], axis=1)
mezcla /= np.max(np.abs(mezcla)) + 1e-9
mezcla = np.tanh(mezcla * 1.3) / np.tanh(1.3)
fin = int(1.0 * SR)
mezcla[-fin:] *= np.linspace(1, 0, fin)[:, None]

salida = sys.argv[2]
with wave.open(salida, "wb") as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(SR)
    w.writeframes((mezcla * 0.89 * 32767).astype("<i2").tobytes())
print(salida)
