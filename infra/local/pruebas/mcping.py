#!/usr/bin/env python3
"""Ping del protocolo de Minecraft (server list ping), sin dependencias.

    mcping.py host[:puerto]                 # un ping; sale con 0 si responde
    mcping.py host[:puerto] --cada 0.5 --durante 60
        # pinguea cada 0.5 s durante 60 s e informa cortes: cuántos pings fallaron y la caída más larga
"""
import argparse
import json
import socket
import struct
import sys
import time


def varint(n):
    out = b""
    while True:
        b = n & 0x7F
        n >>= 7
        out += struct.pack("B", b | (0x80 if n else 0))
        if not n:
            return out


def leer_varint(s):
    n = 0
    for i in range(5):
        b = s.recv(1)
        if not b:
            raise ConnectionError("conexión cerrada")
        n |= (b[0] & 0x7F) << (7 * i)
        if not b[0] & 0x80:
            return n
    raise ValueError("varint inválido")


def ping(host, puerto, timeout=2.0):
    t0 = time.monotonic()
    with socket.create_connection((host, puerto), timeout=timeout) as s:
        s.settimeout(timeout)
        h = host.encode()
        hand = varint(0) + varint(775) + varint(len(h)) + h + struct.pack(">H", puerto) + varint(1)
        s.sendall(varint(len(hand)) + hand + varint(1) + varint(0))
        leer_varint(s)  # largo del paquete
        leer_varint(s)  # id
        largo = leer_varint(s)
        datos = b""
        while len(datos) < largo:
            parte = s.recv(largo - len(datos))
            if not parte:
                raise ConnectionError("respuesta incompleta")
            datos += parte
    info = json.loads(datos)
    return (time.monotonic() - t0) * 1000, info


def main():
    a = argparse.ArgumentParser()
    a.add_argument("destino")
    a.add_argument("--cada", type=float)
    a.add_argument("--durante", type=float, default=60)
    args = a.parse_args()
    host, _, puerto = args.destino.partition(":")
    puerto = int(puerto or 25565)

    if not args.cada:
        try:
            ms, info = ping(host, puerto)
            print(f"{args.destino}: {info.get('version', {}).get('name')} jugadores={info.get('players', {}).get('online')} {ms:.0f} ms")
        except Exception as e:
            print(f"{args.destino}: sin respuesta ({e})")
            sys.exit(1)
        return

    fin = time.monotonic() + args.durante
    total = fallas = 0
    caida_inicio = None
    caida_max = 0.0
    while time.monotonic() < fin:
        total += 1
        try:
            ping(host, puerto, timeout=min(2.0, args.cada * 4))
            if caida_inicio is not None:
                d = time.monotonic() - caida_inicio
                caida_max = max(caida_max, d)
                print(f"{time.strftime('%H:%M:%S')} volvió tras {d:.1f} s", flush=True)
                caida_inicio = None
        except Exception as e:
            fallas += 1
            if caida_inicio is None:
                caida_inicio = time.monotonic()
                print(f"{time.strftime('%H:%M:%S')} cayó ({e})", flush=True)
        time.sleep(args.cada)
    if caida_inicio is not None:
        caida_max = max(caida_max, time.monotonic() - caida_inicio)
        print("seguía caído al terminar")
    print(f"RESUMEN pings={total} fallidos={fallas} caída_más_larga={caida_max:.1f}s")
    sys.exit(1 if caida_inicio is not None else 0)


if __name__ == "__main__":
    main()
