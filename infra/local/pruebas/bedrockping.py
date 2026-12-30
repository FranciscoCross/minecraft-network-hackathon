#!/usr/bin/env python3
"""Ping de Minecraft Bedrock (RakNet "unconnected ping" por UDP), sin dependencias.

Es lo que hace el cliente Bedrock para mostrar un servidor en la lista: si contesta, el puerto UDP
llega hasta Geyser. Uso: bedrockping.py host[:puerto] [--intentos N]
Imprime el MOTD y los jugadores; sale con 1 si no hay respuesta.
"""
import argparse
import os
import socket
import struct
import sys
import time

MAGIC = bytes.fromhex("00ffff00fefefefefdfdfdfd12345678")


def ping(host, puerto, espera=2.0):
    paquete = b"\x01" + struct.pack(">q", int(time.time() * 1000)) + MAGIC + os.urandom(8)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(espera)
        t0 = time.monotonic()
        s.sendto(paquete, (host, puerto))
        datos, _ = s.recvfrom(4096)
        ms = (time.monotonic() - t0) * 1000
    if datos[0] != 0x1C:
        raise ValueError(f"respuesta inesperada 0x{datos[0]:02x}")
    # 0x1c | tiempo(8) | guid del servidor(8) | magic(16) | largo(2) | "MCPE;motd;protocolo;versión;jugadores;máximo;..."
    largo = struct.unpack(">H", datos[33:35])[0]
    campos = datos[35:35 + largo].decode("utf-8", "replace").split(";")
    return ms, campos


def main():
    p = argparse.ArgumentParser()
    p.add_argument("destino")
    p.add_argument("--intentos", type=int, default=3)
    a = p.parse_args()
    host, _, puerto = a.destino.partition(":")
    puerto = int(puerto or 19132)
    for i in range(a.intentos):
        try:
            ms, c = ping(host, puerto)
            print(f"OK {ms:.0f} ms | motd={c[1]!r} versión={c[3]} jugadores={c[4]}/{c[5]}")
            return 0
        except (socket.timeout, OSError, ValueError, IndexError) as e:
            print(f"intento {i + 1}: sin respuesta ({e})", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
