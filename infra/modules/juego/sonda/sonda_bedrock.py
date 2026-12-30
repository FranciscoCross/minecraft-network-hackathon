"""Sonda de Bedrock para Prometheus: en cada lectura, un ping de RakNet (unconnected ping) a Geyser, en el proxy.

Reemplaza el ping de Bedrock de mc-monitor, que no sabe mandar PROXY protocol en UDP: detrás del NLB, Geyser lo espera
(haproxy_protocol_bedrock) y descarta lo que llega sin el encabezado. Publica las mismas métricas que mc-monitor
(minecraft_status_*), así la alerta ServidorNoResponde y el dashboard no cambian. Solo la biblioteca estándar.

Variables: DESTINO (host:puerto), PROXY_PROTOCOL (true/false), NOMBRE (server_host, proxy-bedrock), PUERTO_METRICAS.
"""
import os
import socket
import struct
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST, PUERTO = os.environ["DESTINO"].rsplit(":", 1)
PROXY = os.environ.get("PROXY_PROTOCOL", "false").lower() == "true"
NOMBRE = os.environ.get("NOMBRE", "proxy-bedrock")
MAGIA = bytes.fromhex("00ffff00fefefefefdfdfdfd12345678")  # la de RakNet
FIRMA_PP2 = b"\r\n\r\n\x00\r\nQUIT\n"


def ping():
    """(segundos, campos de la respuesta) o (None, None) si Geyser no responde."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(2)
    try:
        s.connect((HOST, int(PUERTO)))  # resuelve el nombre del Service en cada lectura
        datos = b"\x01" + struct.pack(">q", int(time.time() * 1000)) + MAGIA + struct.pack(">q", 0x6D636E6574)
        if PROXY:
            # PROXY protocol v2, comando PROXY, IPv4 sobre UDP: origen y destino de este socket.
            origen, puerto_origen = s.getsockname()
            destino, _ = s.getpeername()
            direcciones = socket.inet_aton(origen) + socket.inet_aton(destino) + struct.pack(">HH", puerto_origen, int(PUERTO))
            datos = FIRMA_PP2 + bytes([0x21, 0x12]) + struct.pack(">H", len(direcciones)) + direcciones + datos
        for _ in range(2):
            inicio = time.monotonic()
            s.send(datos)
            try:
                respuesta = s.recv(2048)
            except socket.timeout:
                continue
            if respuesta[:1] == b"\x1c":
                # 0x1c, tiempo (8), GUID (8), magia (16), largo (2) y "MCPE;motd;protocolo;versión;en línea;máximo;..."
                return time.monotonic() - inicio, respuesta[35:].decode("utf-8", "replace").split(";")
        return None, None
    except OSError:
        return None, None
    finally:
        s.close()


def metricas():
    segundos, campos = ping()
    version = campos[3].replace('"', "").replace("\\", "") if campos and len(campos) > 3 else ""
    etiquetas = f'server_host="{NOMBRE}",server_port="{PUERTO}",server_edition="bedrock",server_version="{version}"'
    lineas = ["# TYPE minecraft_status_healthy gauge", f"minecraft_status_healthy{{{etiquetas}}} {0 if segundos is None else 1}"]
    if segundos is not None:
        lineas += ["# TYPE minecraft_status_response_time_seconds gauge",
                   f"minecraft_status_response_time_seconds{{{etiquetas}}} {segundos:.4f}"]
        if len(campos) > 5 and campos[4].isdigit() and campos[5].isdigit():
            lineas += ["# TYPE minecraft_status_players_online_count gauge",
                       f"minecraft_status_players_online_count{{{etiquetas}}} {campos[4]}",
                       "# TYPE minecraft_status_players_max_count gauge",
                       f"minecraft_status_players_max_count{{{etiquetas}}} {campos[5]}"]
    return ("\n".join(lineas) + "\n").encode()


class Manejador(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in ("/metrics", "/"):
            self.send_error(404)
            return
        cuerpo = metricas()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.end_headers()
        self.wfile.write(cuerpo)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", int(os.environ.get("PUERTO_METRICAS", "8082"))), Manejador).serve_forever()
