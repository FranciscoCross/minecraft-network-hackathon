#!/usr/bin/env python3
"""Cliente simulado de la hackatón: usuarios que intentan entrar todo el tiempo y un cliente que escribe lo que ven.

Una falla que nadie prueba no existe para el cliente: si nadie entra por el nombre, un SRV roto no molesta a nadie. Por
eso, en cada ciclo del validador, este módulo:

1. Sondea cada equipo desde afuera, como un jugador (sondear): ping de Java por <equipo>.<dominio> (SRV, como el
   cliente de Java) y por play., Bedrock por UDP y un login sin cuenta que llega al lobby y corta en la fase de
   configuración, antes de entrar al mundo (nadie lo ve en el chat). Desde la laptop, tres rondas por ciclo (uno por
   minuto), para no perder los cortes cortos (de un minuto); en el panel, una ronda por ciclo y un ciclo cada ~15 s.
2. Lee lo que el cliente notaría sin jugar (senales): reinicios del survival,
   y mundos que no levantan.
3. Convierte síntomas en mensajes (actualizar): una queja cuando el síntoma se mantiene CONFIRMAR_S, insiste a
   los 10 y a los 15 minutos y, cuando se normaliza, agradece y pide que le expliquen qué pasó. Hasta que el equipo
   contesta ese pedido, no abre un tema nuevo (la queja queda retenida). Los mensajes describen
   lo que ve el usuario, nunca la causa, y saltan también si un equipo rompe algo mientras arregla otra cosa.

Los mensajes quedan en el canal de cada equipo (Canal: DynamoDB, pk "cliente#<equipo>"; desde la laptop, canal.json):
el equipo los lee y responde en cliente.html, y la organización los ve en el panel y puede escribir como el cliente
(lo que haga falta: MANUALES).

    python3 validador.py --una-vez --cliente     un ciclo con las sondas, desde la laptop (imprime los mensajes nuevos)
"""
import json
import os
import random
import re
import socket
import struct
import time
import zlib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import secuencia

AQUI = Path(__file__).resolve().parent

# Protocolo de Minecraft Java del login: el de la versión de Paper (el proxy acepta varias y anuncia la más nueva que
# conoce, así que no sale del ping). 776 es Paper 26.2 (ping a lobby-0 de staff, 16/10/2026); el panel lo pasa según
# imagenes/paper/etiqueta. 0: sin sonda de login.
PROTOCOLO_JAVA = int(os.environ.get("PROTOCOLO_JAVA", 776))
USUARIO_SONDA = "SondaDelCliente"  # hasta 16 caracteres; solo aparece en los logs del proxy y del lobby
RONDAS = int(os.environ.get("CLIENTE_RONDAS", 3))  # por ciclo: el panel corre una, con ciclos de ~15 s
ENTRE_RONDAS = float(os.environ.get("CLIENTE_ENTRE_RONDAS", 18))  # segundos: un corte corto dura cerca de 60 s
ESPERA = 3.0
CONFIRMAR_S = 60  # segundos seguidos con el síntoma antes de la queja (dos ciclos de un minuto): más que un corte corto
NORMAL = 1  # ciclos sin el síntoma antes de cerrar: el cliente agradece en el ciclo en que el validador da la falla por resuelta
INSISTIR_MIN = (10, 15)
# Qué ve el cliente con cada falla del juego (secuencia.JUEGO; docs/03 y ensayo con 5 equipos del 29/10/2026). Una queja
# cuyo síntoma ya se fue espera al validador solo si alguna falla pendiente puede causarlo: con la secuencia hay casi
# siempre una pendiente, y la hora no alcanza para saber de cuál es la queja (la de una regresión se abre después de
# sembrar la siguiente). Con una falla fuera de esta lista se decide por la hora (pendiente_desde).
SINTOMAS_FALLA = {
    "sg-nlb": {"nadie_entra", "pc_no_entra", "celular_no_entra"},
    "dns-play": {"nadie_entra", "pc_no_entra", "celular_no_entra"},
    "http-mapa": {"mapa_no_anda"},
    "dns-srv": {"nombre_no_entra"},
    "host-grafana": {"grafana_no_anda"},
    "nacl-udp": {"celular_no_entra"},
    "sg-db": {"login_rechazado", "pc_se_corta", "nadie_entra"},
    "ruta-nat": {"mundo_no_levanta"},
}
# La queja que el cliente manda al toque por la falla de la secuencia en juego, antes de que las sondas la vean (la siembra
# puede no haber terminado): el síntoma principal de cada falla y los datos que su texto necesita.
QUEJA_DE_FALLA = {
    "sg-nlb": ("nadie_entra", {}),
    "dns-play": ("nadie_entra", {}),
    "http-mapa": ("mapa_no_anda", {"codigo": 502}),
    "dns-srv": ("nombre_no_entra", {"como": "sin_respuesta"}),
    "host-grafana": ("grafana_no_anda", {"codigo": 404}),
    "nacl-udp": ("celular_no_entra", {}),
    "sg-db": ("login_rechazado", {"motivo": "[LP] A database error occurred whilst loading permissions data"}),
    "ruta-nat": ("mundo_no_levanta", {"mundos": ["pvp"]}),  # fallas.sh despierta PvP en un nodo nuevo
}
# Después de cerrar la queja con el validador, cuánto no se vuelve a quejar del mismo síntoma si la sonda lo sigue viendo
# (el TTL de 60 s del DNS, el ALB, un mundo que tarda en despertar).
SILENCIO_S = 360  # el backoff del pull de imagen (ruta-nat) llega a 5 minutos
CORTE_MAX_S = 130  # entre el primer y el último ciclo sin entrada de un corte corto (≈ 60 s). Más largo es una caída (nadie_entra)
CORTES_VENTANA_S = 15 * 60  # sin cortes en 15 minutos, se terminaron
HISTORIAL = 80  # ciclos: los 15 minutos de CORTES_VENTANA_S con ciclos de ~15 s


def ahora():
    return time.time()


# ---------------------------------------------------------------------------------------------------------------
# Protocolo de Minecraft Java, lo justo para el ping y el login (https://minecraft.wiki/w/Java_Edition_protocol)

def varint(n):
    n &= 0xFFFFFFFF
    out = b""
    while True:
        b, n = n & 0x7F, n >> 7
        out += bytes([b | (0x80 if n else 0)])
        if not n:
            return out


def leer_varint(buf, i=0):
    n = 0
    for k in range(5):
        b = buf[i]
        i += 1
        n |= (b & 0x7F) << (7 * k)
        if not b & 0x80:
            return n, i
    raise ValueError("varint inválido")


def cadena(s):
    b = s.encode()
    return varint(len(b)) + b


class Conexion:
    """Una conexión de Minecraft Java: paquetes con largo, con compresión cuando el servidor la pide. proxy_v2: manda
    antes un encabezado PROXY v2 (para probar contra el proxy por port-forward, sin el NLB)."""

    def __init__(self, host, puerto, espera=ESPERA, proxy_v2=False):
        self.s = socket.create_connection((host, puerto), timeout=espera)
        self.s.settimeout(espera)
        self.umbral = -1
        if proxy_v2:
            dir_ = socket.inet_aton("203.0.113.9") + socket.inet_aton("10.0.0.1") + struct.pack(">HH", 40000, puerto)
            self.s.sendall(b"\r\n\r\n\x00\r\nQUIT\n" + bytes([0x21, 0x11]) + struct.pack(">H", len(dir_)) + dir_)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.s.close()

    def recibir(self, n):
        d = b""
        while len(d) < n:
            p = self.s.recv(n - len(d))
            if not p:
                raise ConnectionError("conexión cerrada")
            d += p
        return d

    def enviar(self, pid, datos=b""):
        cuerpo = varint(pid) + datos
        if self.umbral >= 0:
            cuerpo = varint(len(cuerpo)) + zlib.compress(cuerpo) if len(cuerpo) >= self.umbral else varint(0) + cuerpo
        self.s.sendall(varint(len(cuerpo)) + cuerpo)

    def leer(self):
        largo, k = 0, 0
        while True:
            b = self.recibir(1)[0]
            largo |= (b & 0x7F) << (7 * k)
            k += 1
            if not b & 0x80:
                break
        datos = self.recibir(largo)
        if self.umbral >= 0:
            sin, i = leer_varint(datos)
            datos = zlib.decompress(datos[i:]) if sin else datos[i:]
        pid, i = leer_varint(datos)
        return pid, datos[i:]

    def saludo(self, host, puerto, protocolo, siguiente):
        self.enviar(0, varint(protocolo) + cadena(host) + struct.pack(">H", puerto) + varint(siguiente))


def java_estado(host, puerto=25565, protocolo=None, espera=ESPERA, proxy_v2=False):
    """Server list ping: lo que hace el juego para mostrar el servidor en la lista."""
    with Conexion(host, puerto, espera, proxy_v2) as c:
        c.saludo(host, puerto, protocolo or PROTOCOLO_JAVA or 776, 1)
        c.enviar(0)
        _, d = c.leer()
        largo, i = leer_varint(d)
        return json.loads(d[i:i + largo])


def texto_componente(c):
    """Texto de un componente de chat de Minecraft (JSON o NBT ya leído)."""
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return "".join(texto_componente(x) for x in c)
    if isinstance(c, dict):
        t = c.get("text") or c.get("translate") or ""
        if c.get("with"):
            t += " " + " ".join(texto_componente(x) for x in c["with"])
        return t + "".join(texto_componente(x) for x in c.get("extra", []))
    return ""


def leer_nbt(b, i, tipo):
    """Un valor NBT (https://minecraft.wiki/w/NBT_format): lo justo para el motivo de una desconexión."""
    fijos = {1: 1, 2: 2, 3: 4, 4: 8, 5: 4, 6: 8}
    if tipo in fijos:
        return None, i + fijos[tipo]
    if tipo in (7, 11, 12):
        n = struct.unpack(">i", b[i:i + 4])[0]
        return None, i + 4 + n * {7: 1, 11: 4, 12: 8}[tipo]
    if tipo == 8:
        n = struct.unpack(">H", b[i:i + 2])[0]
        return b[i + 2:i + 2 + n].decode("utf-8", "replace"), i + 2 + n
    if tipo == 9:
        sub, n = b[i], struct.unpack(">i", b[i + 1:i + 5])[0]
        i, lista = i + 5, []
        for _ in range(max(n, 0)):
            v, i = leer_nbt(b, i, sub)
            lista.append(v)
        return lista, i
    if tipo == 10:
        d = {}
        while b[i] != 0:
            sub = b[i]
            nombre, i = leer_nbt(b, i + 1, 8)
            d[nombre], i = leer_nbt(b, i, sub)
        return d, i + 1
    raise ValueError(f"NBT tipo {tipo}")


def motivo_desconexion(d, fase):
    """Texto del paquete de desconexión: en el login es JSON; en la configuración, NBT sin nombre (1.20.3+)."""
    try:
        if fase == "login":
            largo, i = leer_varint(d)
            return texto_componente(json.loads(d[i:i + largo])).strip()
        return texto_componente(leer_nbt(d, 1, d[0])[0]).strip()
    except Exception:
        return re.sub(r"[^\w .,:;!?¿¡()'\"-]", "", d.decode("utf-8", "replace"))[:200].strip()


def java_login(host, puerto=25565, protocolo=None, usuario=USUARIO_SONDA, espera=25.0, proxy_v2=False):
    """Login sin cuenta (el proxy no usa online-mode) hasta que el lobby responde en la fase de configuración; corta
    ahí, antes de entrar al mundo. ("ok", ""), ("rechazado", motivo) o (clasificación del error, detalle).
    Conecta con ESPERA, pero cada respuesta puede tardar hasta `espera`: con sg-db, el proxy y el lobby esperan a
    la base (5 s cada intento de LuckPerms) y el rechazo llega a los ~15 s (medido el 28/10/2026)."""
    t0 = time.monotonic()
    try:
        with Conexion(host, puerto, ESPERA, proxy_v2) as c:
            c.s.settimeout(espera)
            c.saludo(host, puerto, protocolo or PROTOCOLO_JAVA, 2)
            c.enviar(0, cadena(usuario) + b"\x00" * 16)  # UUID: el proxy lo calcula del nombre
            fase = "login"
            while time.monotonic() - t0 < espera:
                pid, d = c.leer()
                if fase == "login":
                    if pid == 0x00:
                        return "rechazado", motivo_desconexion(d, fase)
                    if pid == 0x01:
                        return "cifrado", "el proxy pide cuenta (online-mode)"
                    if pid == 0x03:
                        c.umbral = leer_varint(d)[0]
                    elif pid == 0x02:
                        c.enviar(0x03)  # login acknowledged: pasa a configuración
                        fase = "configuracion"
                elif pid == 0x02:
                    return "rechazado", motivo_desconexion(d, fase)
                elif pid == 0x0E:  # known packs: lo manda el lobby, así que el proxy lo alcanzó
                    return "ok", ""
            return "lento", f"{espera:.0f} s sin llegar al lobby"
    except Exception as err:
        return clasificar(err), str(err)[:120]


def clasificar(err):
    """Lo que ve el jugador según cómo falla la conexión."""
    if isinstance(err, socket.gaierror):
        return "sin_dns"  # "Unknown host"
    if isinstance(err, TimeoutError):
        return "sin_respuesta"  # "Timed out"
    if isinstance(err, ConnectionRefusedError):
        return "rechazada"  # "Connection refused"
    return "cortada"  # se cierra o se resetea a mitad del protocolo: el juego desconecta apenas conecta


# ---------------------------------------------------------------------------------------------------------------
# DNS: el cliente de Java busca el SRV _minecraft._tcp.<nombre> y, si no hay, el A de <nombre>. Python no consulta SRV:
# una consulta mínima por UDP al resolvedor del sistema (como el de un jugador, con su caché y el TTL del registro).

def resolvedor():
    try:
        for linea in Path("/etc/resolv.conf").read_text().splitlines():
            p = linea.split()
            if len(p) >= 2 and p[0] == "nameserver" and ":" not in p[1]:
                return p[1]
    except OSError:
        pass
    return "1.1.1.1"


def _nombre(datos, i):
    partes, fin = [], None
    while True:
        n = datos[i]
        if n == 0:
            return ".".join(partes), (fin if fin is not None else i + 1)
        if n & 0xC0 == 0xC0:  # puntero (compresión)
            if fin is None:
                fin = i + 2
            i = struct.unpack(">H", datos[i:i + 2])[0] & 0x3FFF
            continue
        partes.append(datos[i + 1:i + 1 + n].decode())
        i += 1 + n


def consultar_srv(nombre, servidor=None, espera=2.0):
    """[(prioridad, peso, puerto, destino)] del SRV; [] si no existe."""
    ident = random.randrange(65536)
    pregunta = b"".join(bytes([len(p)]) + p.encode() for p in nombre.rstrip(".").split(".")) + b"\x00" + struct.pack(">HH", 33, 1)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(espera)
        s.sendto(struct.pack(">HHHHHH", ident, 0x0100, 1, 0, 0, 0) + pregunta, (servidor or resolvedor(), 53))
        while True:
            datos, _ = s.recvfrom(4096)
            if struct.unpack(">H", datos[:2])[0] == ident:
                break
    banderas, qd, an = struct.unpack(">HHH", datos[2:8])
    if banderas & 0xF == 3:  # NXDOMAIN
        return []
    if banderas & 0xF:
        raise RuntimeError(f"DNS respondió el código {banderas & 0xF}")
    i = 12
    for _ in range(qd):
        i = _nombre(datos, i)[1] + 4
    salida = []
    for _ in range(an):
        i = _nombre(datos, i)[1]
        tipo, _, _, largo = struct.unpack(">HHIH", datos[i:i + 10])
        i += 10
        if tipo == 33:
            prio, peso, puerto = struct.unpack(">HHH", datos[i:i + 6])
            salida.append((prio, peso, puerto, _nombre(datos, i + 6)[0]))
        i += largo
    return sorted(salida)


# ---------------------------------------------------------------------------------------------------------------
# Sondas y señales

def intento(funcion):
    try:
        funcion()
        return "ok"
    except Exception as err:
        return clasificar(err)


def bedrock(host, puerto=19132):
    try:
        import bedrockping  # en la Lambda, al lado; desde la laptop, en infra/local/pruebas
    except ImportError:
        import sys
        sys.path.append(str(AQUI.parent / "local" / "pruebas"))
        import bedrockping
    for _ in range(2):  # UDP: un paquete perdido no es una caída
        try:
            bedrockping.ping(host, puerto, espera=2)
            return "ok"
        except Exception:
            continue
    return "sin_respuesta"


def por_nombre(direccion):
    """Lo que ve quien escribe <equipo>.<dominio> sin puerto: SRV y, si no hay, el A del nombre."""
    try:
        srv = consultar_srv(f"_minecraft._tcp.{direccion}")
    except Exception:
        return None  # el DNS de la sonda no respondió: sin dato
    host, puerto = (srv[0][3], srv[0][2]) if srv else (direccion, 25565)
    return intento(lambda: java_estado(host, puerto))


def mapa_web(url, espera=8.0):
    """Lo que ve quien abre el mapa (o Grafana) en el navegador: el código HTTP (200, 502…) o cómo falla la conexión."""
    import urllib.error
    import urllib.request
    try:
        with urllib.request.urlopen(urllib.request.Request(url, method="GET"), timeout=espera) as r:
            return r.status
    except urllib.error.HTTPError as err:
        return err.code
    except Exception as err:  # URLError trae la causa (tiempo agotado, rechazada, sin DNS) en reason
        razon = getattr(err, "reason", err)
        return clasificar(razon if isinstance(razon, BaseException) else err)


def sondear(java, bedrock_host, nombre=None, rondas=RONDAS, entre=ENTRE_RONDAS, mapa=None, grafana=None):
    """Rondas de sondas a la entrada de un equipo. java/bedrock_host: play.<equipo>.<dominio> (o el NLB sin dominio);
    nombre: <equipo>.<dominio>, para el SRV; mapa y grafana: sus URL. Cada ronda corre en paralelo y las rondas van
    cada `entre` segundos."""
    obs = {"java": [], "bedrock": [], "nombre": None, "login": None, "mapa": None, "grafana": None}
    inicio = time.monotonic()
    with ThreadPoolExecutor(max_workers=4) as ex:
        for r in range(rondas):
            time.sleep(max(0, inicio + r * entre - time.monotonic()))
            fj = ex.submit(intento, lambda: java_estado(java))
            fb = ex.submit(bedrock, bedrock_host)
            fn = ex.submit(por_nombre, nombre) if r == 0 and nombre else None
            fl = ex.submit(java_login, java) if r == 0 and PROTOCOLO_JAVA else None
            fm = ex.submit(mapa_web, mapa) if r == 0 and mapa else None
            fg = ex.submit(mapa_web, grafana) if r == 0 and grafana else None
            obs["java"].append(fj.result())
            obs["bedrock"].append(fb.result())
            if fn:
                obs["nombre"] = fn.result()
            if fl:
                obs["login"] = list(fl.result())
            if fm:
                obs["mapa"] = fm.result()
            if fg:
                obs["grafana"] = fg.result()
    return obs


def _fin_reciente(estado_contenedor, segundos=600):
    import calendar
    fin = ((estado_contenedor.get("lastState") or {}).get("terminated") or {}).get("finishedAt")
    return bool(fin) and ahora() - calendar.timegm(time.strptime(fin, "%Y-%m-%dT%H:%M:%SZ")) < segundos


def senales(e):
    """Lo que el cliente nota sin jugar, desde el clúster (e: validador.Equipo). Cada valor: un dict con el detalle si
    pasa, False si no y None si no se pudo mirar (un mundo dormido)."""
    s = {}
    try:
        pods = {p["metadata"]["name"]: p for p in e.kj("get", "pods")["items"]}
    except Exception:
        return s
    estados = lambda p: (p.get("status", {}).get("containerStatuses") or []) + (p.get("status", {}).get("initContainerStatuses") or [])
    def reinicia(c):  # en CrashLoopBackOff o terminado hace menos de 5 minutos
        return ((c.get("state") or {}).get("waiting") or {}).get("reason") == "CrashLoopBackOff" or _fin_reciente(c, 300)
    cont = next((c for c in estados(pods.get("survival-0", {})) if c["name"] == "survival"), None)
    if cont:
        s["survival_reinicia"] = {"reinicios": cont.get("restartCount", 0)} if reinicia(cont) else False
    # Mundos que no levantan (A5: el nodo nuevo no baja la imagen). Solo pods de StatefulSet (<mundo>-<n>): el proxy
    # tiene otra réplica y el jugador no lo nota.
    trabados = sorted({m.group(1) for n, p in pods.items() if (m := re.match(r"^([a-z]+)-\d+$", n)) and any(
        ((c.get("state") or {}).get("waiting") or {}).get("reason") in ("ErrImagePull", "ImagePullBackOff") for c in estados(p))})
    s["mundo_no_levanta"] = {"mundos": trabados} if trabados else False
    return s


# ---------------------------------------------------------------------------------------------------------------
# De lo observado a los síntomas

MOTIVOS_DE_LA_SONDA = re.compile(r"already connected|outdated|incompatible|unsupported|versi[oó]n", re.I)


def estado_entrada(obs):
    """Resumen de la entrada en el ciclo, para el historial de cortes: ok, parcial (en alguna ronda no entró nadie),
    caida (en ninguna) o None. Una ronda mala es Java y Bedrock sin entrar a la vez, como en un corte de la entrada: así un
    paquete UDP perdido o una falla de un solo protocolo no parecen un corte."""
    rondas = list(zip(obs.get("java") or [], obs.get("bedrock") or []))
    if not rondas:
        return None
    malas = [j != "ok" and b != "ok" for j, b in rondas]
    return "ok" if not any(malas) else "caida" if all(malas) else "parcial"


def cortes(historial, t):
    """Cortes cortos y repetidos de la entrada: tramos de hasta CORTE_MAX_S sin entrada completa, entre ciclos
    sanos, en los últimos CORTES_VENTANA_S. [(inicio, fin)]."""
    tramos, actual, antes_ok = [], None, False
    for ts, est in historial:
        if est is None:  # sin dato o un hueco: corta el tramo
            actual, antes_ok = None, False
        elif est == "ok":
            if actual and antes_ok and actual[-1] - actual[0] <= CORTE_MAX_S:
                tramos.append((actual[0], actual[-1]))
            actual, antes_ok = None, True
        else:
            actual = (actual or []) + [ts]
    return [x for x in tramos if t - x[1] <= CORTES_VENTANA_S]


def sintomas(obs, sen, historial, t):
    """{síntoma: detalle (dict) si está, False si no}; los que no se pudieron mirar no aparecen."""
    s = {}
    java, bed = obs.get("java") or [], obs.get("bedrock") or []
    if java and bed:
        java_ok, bed_ok = "ok" in java, "ok" in bed
        s["nadie_entra"] = {} if not java_ok and not bed_ok else False
        s["pc_se_corta"] = {} if not java_ok and bed_ok and "cortada" in java else False
        s["pc_no_entra"] = {} if not java_ok and bed_ok and "cortada" not in java else False
        s["celular_no_entra"] = {} if java_ok and not bed_ok else False
        # El nombre y el login se prueban en la primera ronda: se comparan con play. en esa misma ronda. Si no, un
        # reinicio del proxy en esa ronda parecía "por el nombre no entra, por play. sí" (ensayo del 21/10/2026).
        if java[0] == "ok":
            nombre = obs.get("nombre")
            if nombre is not None:
                s["nombre_no_entra"] = {"como": nombre} if nombre != "ok" else False
            login = obs.get("login")
            if login and login[0] in ("ok", "rechazado") and not (login[0] == "rechazado" and MOTIVOS_DE_LA_SONDA.search(login[1])):
                s["login_rechazado"] = {"motivo": login[1]} if login[0] == "rechazado" else False
    # El mapa web: un error HTTP (4xx, 5xx) o sin conexión. Una redirección (3xx) o un 200 es que anda.
    mapa = obs.get("mapa")
    if mapa is not None:
        s["mapa_no_anda"] = False if isinstance(mapa, int) and mapa < 400 else {"codigo": mapa}
    grafana = obs.get("grafana")
    if grafana is not None:
        s["grafana_no_anda"] = False if isinstance(grafana, int) and grafana < 400 else {"codigo": grafana}
    tramos = cortes(historial, t)
    if any(e is not None for ts, e in historial if t - ts <= 180):
        s["cortes"] = {"cortes": len(tramos), "cada": cada_cuanto(tramos)} if tramos else False
    for k, v in sen.items():
        if v is not None:
            s[k] = v
    return s


def cada_cuanto(tramos):
    if len(tramos) < 2:
        return None
    difs = sorted(b[0] - a[0] for a, b in zip(tramos, tramos[1:]))
    return round(difs[len(difs) // 2] / 60)


# ---------------------------------------------------------------------------------------------------------------
# Mensajes: lo que escribe el cliente (lo que ve el usuario, nunca la causa). {direccion}: <equipo>.<dominio>; {play}:
# la dirección con play. Variantes: una por equipo, para que dos equipos no reciban el mismo texto.

MENSAJES = {
    "nadie_entra": {
        "titulo": "No entra nadie (Java ni Bedrock)",
        "queja": ["Hola. Desde hace unos minutos no puede entrar nadie: desde PC no conecta ni con {direccion} ni con {play}, y desde Bedrock (celular, tablet o consola) tampoco. El juego se queda conectando hasta que da error de tiempo de espera. ¿Pueden revisar? Es urgente.",
                  "Buenas. La red está caída para todos: los jugadores de PC (Java) y de Bedrock (celular, tablet y consola) no logran conectarse por ninguna de las dos direcciones ({direccion} y {play}). Se queda cargando y después da error de tiempo de espera. ¿Qué está pasando?"],
        "insiste": ["Seguimos sin poder entrar. Los jugadores ya se están quejando en las redes. ¿Tienen alguna novedad?",
                    "Pasaron 15 minutos y la red sigue caída para todos. Necesitamos saber cuándo vuelve y qué le decimos a la comunidad."],
    },
    "pc_no_entra": {
        "titulo": "Java no entra; Bedrock sí",
        "queja": ["Los jugadores de PC (Java) no pueden entrar: se queda conectando y da error de tiempo de espera. Los de Bedrock (celular, tablet y consola) entran bien. ¿Pueden revisar?"],
        "insiste": ["En PC sigue sin entrar nadie. ¿Hay novedades?", "Ya van 15 minutos sin jugadores de PC, que son la mayoría. Necesitamos una estimación."],
    },
    "pc_se_corta": {
        "titulo": "Java se desconecta al entrar; Bedrock anda",
        "queja": ["Los jugadores de PC no pueden entrar: apenas conectan, el juego los desconecta. En Bedrock (celular, tablet y consola) funciona con normalidad. ¿Cambiaron algo?",
                  "Desde PC el servidor aparece, pero al entrar los desconecta enseguida. Desde Bedrock (celular, tablet o consola) entran sin problema. ¿Qué puede ser?"],
        "insiste": ["En PC siguen sin poder entrar: conectan y se cae. ¿Novedades?", "Ya van 15 minutos sin jugadores de PC. ¿Cuándo se soluciona?"],
    },
    "nombre_no_entra": {
        "titulo": "No entra por el nombre sin puerto; por play. sí",
        "queja": ["Varios jugadores de PC dicen que no pueden conectarse desde Minecraft con la dirección de siempre, {direccion}{como}. Uno probó con {play} y así sí entró. Desde Bedrock (celular, tablet o consola) entran sin problema. ¿Qué cambió?",
                  "Nos escriben jugadores de PC que no pueden conectarse desde Minecraft con {direccion}{como}. Les dijimos que prueben con {play} y así entran, pero la dirección que tenemos publicada en todos lados es la primera."],
        "insiste": ["La dirección {direccion} sigue sin funcionar. No podemos pedirle a toda la comunidad que la cambie.",
                    "Ya van 15 minutos y la dirección oficial sigue sin funcionar. ¿Cuándo vuelve?"],
    },
    "login_rechazado": {
        "titulo": "Conectan y los saca con un mensaje",
        "queja": ["Los jugadores conectan, pero el servidor los saca enseguida con este mensaje: “{motivo}”. Nos mandaron esta captura. ¿Qué significa?",
                  "No se puede jugar: al entrar aparece “{motivo}” y vuelven al menú. Les pasa a todos."],
        "cambio": ["Algo cambió: ahora al entrar les sale otro error, “{motivo}”. ¿Es lo mismo o es otra cosa?"],
        "insiste": ["Siguen sin poder entrar: “{motivo}”. ¿Hay novedades?", "Ya van 15 minutos con el mismo error al entrar. ¿Cuándo se soluciona?"],
    },
    "cortes": {
        "titulo": "Cortes de un minuto cada tanto",
        "queja": ["Hace un rato se cortó todo cerca de un minuto y después volvió solo. ¿Pasó algo de su lado?",
                  "Hace un momento nadie pudo entrar durante un minuto; después volvió a funcionar sin que hiciéramos nada. ¿Lo vieron?"],
        "insiste": ["Los cortes siguen: ya van {cortes}{cada}. Duran cerca de un minuto; los que ya estaban jugando no se caen, pero nadie puede entrar. Algunos dicen que es su internet, pero les pasa a todos a la vez.",
                    "Otro corte. Esto ya es un patrón{cada} y los jugadores lo notan. ¿Encontraron qué es?"],
    },
    "survival_reinicia": {
        "titulo": "El Survival se reinicia y echa a los jugadores",
        "queja": ["El Survival saca a los jugadores a cada rato: entran, juegan un poco y el servidor se reinicia. Los demás modos funcionan bien.",
                  "El Survival se cae solo cada pocos minutos y los saca a todos. Los jugadores tienen miedo de perder lo que construyeron."],
        "insiste": ["El Survival se sigue reiniciando. ¿Novedades?", "Ya van 15 minutos con el Survival inestable. Es el modo que más se juega."],
    },
    "celular_no_entra": {
        "titulo": "Bedrock no entra; Java sí",
        "queja": ["Los jugadores de Bedrock (celular, tablet y consola) no pueden conectarse a {play}: se queda cargando y no entra. Desde PC (Java) entran sin problema. ¿Pueden revisar?",
                  "Desde Bedrock (celular, tablet o consola) no entra nadie: Minecraft se queda conectando a {play} y después da error. En PC funciona normal. ¿Cambiaron algo?"],
        "insiste": ["Los de Bedrock siguen sin poder entrar. ¿Hay novedades?", "Ya van 15 minutos sin jugadores de Bedrock (celular, tablet y consola). ¿Cuándo se soluciona?"],
    },
    "mapa_no_anda": {
        "titulo": "El mapa web del Survival da error",
        "queja": ["El mapa web del Survival no funciona: {error}. El juego anda, pero los jugadores usan el mapa para ubicarse. ¿Pueden revisar?",
                  "Nos avisan que el mapa no carga: al abrirlo, el navegador {error}. ¿Qué pasó con el mapa?"],
        "insiste": ["El mapa web sigue sin funcionar. ¿Novedades?", "Ya van 15 minutos sin el mapa web. ¿Cuándo vuelve?"],
    },
    "grafana_no_anda": {
        "titulo": "Grafana da error",
        "queja": ["No podemos abrir Grafana: {error}. Lo usamos para ver cómo anda la red durante el evento. ¿Pueden revisar?",
                  "Grafana dejó de abrir: al entrar, el navegador {error}. El mapa web sí abre. ¿Qué pasó?"],
        "insiste": ["Grafana sigue sin abrir. ¿Novedades?", "Ya van 15 minutos sin Grafana. No podemos seguir el evento."],
    },
    "mundo_no_levanta": {
        "titulo": "Un mundo no levanta",
        "queja": ["Cuando eligen {mundos}, se quedan esperando en el lobby con “Levantando…” y no pasa nada. El lobby funciona bien. Nos mandaron esta captura."],
        "seguimiento": ["Ahora es peor: después de esperar, a los que eligen {mundos} les aparece “No se pudo levantar {mundos}. Prueba de nuevo en un rato o avisa a la organización.” ¿Qué está pasando?"],
        "insiste": ["{mundos} sigue sin levantar. ¿Novedades?", "Ya van 15 minutos sin poder entrar a {mundos}."],
    },
}
CIERRE = ["Ahora parece que funciona, gracias. ¿Nos cuentan qué pasó y qué hicieron? Lo necesitamos para explicarle a la comunidad.",
          "Volvió a funcionar, gracias. Para nuestro reporte: ¿cuál fue la causa y cómo se evita que vuelva a pasar?"]
VUELVE = "Volvió a pasar lo mismo que antes. "

# Para que la organización escriba como el cliente lo que las sondas no ven (A5 con el mundo dormido).
MANUALES = {
    "mundo": "Cuando alguien elige Survival o PvP, se queda esperando en el lobby con “Levantando…” y a los pocos minutos le aparece que no se pudo levantar. Antes funcionaba.",
    "explicacion": "¿Nos pueden mandar un resumen de lo que pasó hoy, qué lo causó y qué hicieron? Lo vamos a compartir con la comunidad.",
}


NOMBRES_MUNDOS = {"pvp": "PvP", "minijuego": "el Minijuego"}


def texto(sintoma, tipo, detalle, equipo, direccion, play, n=0):
    if tipo == "cierre":
        opciones = CIERRE
    else:
        opciones = MENSAJES[sintoma].get(tipo) or MENSAJES[sintoma]["queja"]
    elegido = opciones[n] if tipo == "insiste" and n < len(opciones) else opciones[sum(map(ord, equipo + sintoma)) % len(opciones)]
    como = {"sin_dns": " (les dice que no encuentra el servidor)", "sin_respuesta": " (se queda conectando)",
            "rechazada": " (dice que rechazó la conexión)", "cortada": " (conecta y se cae)"}
    datos = dict(detalle or {})
    codigo = datos.get("codigo")
    datos["error"] = (f"muestra un error {codigo}" if isinstance(codigo, int) else
                      {"sin_respuesta": "se queda cargando sin responder", "rechazada": "dice que rechazó la conexión",
                       "sin_dns": "dice que no encuentra la página"}.get(codigo, "no responde"))
    datos.update(direccion=direccion, play=play, mapa=f"https://mapa.{direccion}", como=como.get(datos.get("como"), ""),
                 mundos=" y ".join(NOMBRES_MUNDOS.get(m, m.capitalize()) for m in datos.get("mundos", [])) or "un mundo",
                 cada=f", más o menos cada {datos['cada']} minutos" if datos.get("cada") else "",
                 cortes=f"{datos.get('cortes', 1)} cortes" if datos.get("cortes", 1) != 1 else "un corte")
    return elegido.format(**datos)


# Captura de lo que ve el jugador, en la queja de cada síntoma: el equipo entiende el problema sin abrir el juego. Son
# archivos de panel/sitio/capturas/ (el canal los muestra debajo del texto).
CAPTURAS = {
    "nadie_entra": "nadie-entra.png",
    "nombre_no_entra": "nombre-no-entra.png",
    "mundo_no_levanta": "levantando-mundo.png",
    "login_rechazado": "error-base-datos.png",
}
# Un segundo mensaje a los N minutos de la queja, con otra captura: lo que el jugador ve después (ruta-nat: primero
# "Levantando…" y, a los 3 minutos del despertador, "No se pudo levantar").
SEGUIMIENTOS = {
    "mundo_no_levanta": (3, "no-se-pudo-levantar.png"),
}
# Lo que el cliente ve en el navegador: el canal lo muestra como enlace para que el equipo lo abra (y vea el error).
ENLACES = {
    "mapa_no_anda": "https://mapa.{direccion}/",
    "grafana_no_anda": "https://grafana.{direccion}/",
}


def pedido_pendiente(mensajes):
    """Hay un pedido de explicación del cliente (el cierre o uno de la organización) posterior a la última respuesta del
    equipo. La misma regla que habilita la respuesta en el canal (panel/lambda/api.py)."""
    pedidos = [m["ts"] for m in mensajes if m.get("de") == "cliente" and (m.get("tipo") == "cierre" or m.get("pide_respuesta") is True)]
    respuestas = [m["ts"] for m in mensajes if m.get("de") == "equipo"]
    return bool(pedidos) and (not respuestas or max(respuestas) < max(pedidos))


def actualizar(seg, equipo, obs, sen, direccion, play, t=None, verificando=False, esperando=False, regresion=False,
               pendiente_desde=None, pendientes_sintomas=None, en_juego=None, resuelta=None, cancelada=None):
    """Avanza el seguimiento de un equipo (seg: dict que se guarda entre ciclos) y devuelve los mensajes nuevos.
    verificando: el validador todavía no da por arreglada alguna falla del equipo (en verificación, o rota aunque el
    síntoma que ve el cliente se haya ido, como abrir solo TCP en sg-nlb). El cliente agradece recién cuando no queda
    ninguna, así el cierre llega junto con los puntos y no antes. pendiente_desde: cuándo se sembró la más vieja de esas
    fallas; una queja abierta antes es de una falla anterior, ya resuelta, y se cierra sola (con la secuencia siempre hay
    una falla pendiente: sin esto, "PvP no levanta" de ruta-nat quedaba abierta hasta arreglar la falla siguiente;
    ensayo con 5 equipos del 29/10/2026). pendientes_sintomas: los síntomas que pueden causar las fallas pendientes
    (SINTOMAS_FALLA); si se conocen, deciden en lugar de la hora.
    regresion: una falla que el validador había dado por resuelta se volvió a romper: la queja dice "Volvió a pasar".
    esperando: el cliente pidió una explicación y el equipo no contestó. No abre un tema nuevo hasta que contesten: la
    queja queda retenida y sale en el primer ciclo después de la respuesta, si el síntoma sigue.
    en_juego: la falla de la secuencia que está en juego (sembrada y sin resolver). Sin pedido pendiente, el cliente se
    queja de ella al toque, con su síntoma esperado (QUEJA_DE_FALLA), aunque la siembra no haya terminado: sin tiempo
    muerto entre la respuesta y el problema siguiente. Una sola vez por falla.
    resuelta: la falla de esa queja al toque, ya resuelta por el validador. El cliente agradece en ese mismo ciclo, junto
    con los puntos y la plata frenada, aunque la sonda todavía vea el síntoma; durante SILENCIO_S no se vuelve a quejar
    de lo mismo.
    cancelada: la falla de la queja al toque salió del registro sin aplicarse (la siembra falló y fallas.sh restauró el
    registro, o la organización la reparó): la queja se cierra sin mensaje y la próxima siembra vuelve a quejarse."""
    t = int(t or ahora())
    historial = seg.setdefault("historial", [])
    if historial and t - historial[-1][0] > 150:  # el validador estuvo apagado: el historial no es continuo
        historial.append([t - 1, None])
    historial.append([t, estado_entrada(obs)])
    del historial[:-HISTORIAL]
    cierra = resuelta in QUEJA_DE_FALLA and seg.get("anticipada") == resuelta and seg.get("cerrada") != resuelta
    if cierra:  # la caída de la falla que se arregló no es un "corte" del servicio
        del historial[:-1]
    activos = sintomas(obs, sen, historial, t)
    abiertos, nuevos = seg.setdefault("sintomas", {}), []

    def mensaje(sintoma, tipo, txt, captura=None):
        m = {"id": f"{t}-{random.randrange(16 ** 4):04x}", "ts": t, "de": "cliente", "tipo": tipo, "sintoma": sintoma, "texto": txt}
        if captura or (tipo == "queja" and sintoma in CAPTURAS):
            m["captura"] = captura or CAPTURAS[sintoma]
        if tipo in ("queja", "insiste") and sintoma in ENLACES and direccion:
            m["enlace"] = ENLACES[sintoma].format(direccion=direccion)
        nuevos.append(m)

    if cancelada in QUEJA_DE_FALLA and seg.get("anticipada") == cancelada:
        seg["anticipada"] = None
        st = abiertos.get(QUEJA_DE_FALLA[cancelada][0])
        if st and st["abierto"]:
            st.update(abierto=False, racha=0, normal=0)

    if en_juego in QUEJA_DE_FALLA and not esperando and seg.get("anticipada") != en_juego:
        sintoma, detalle = QUEJA_DE_FALLA[en_juego]
        st = abiertos.setdefault(sintoma, {"racha": 0, "normal": 0, "abierto": False})
        seg["anticipada"] = en_juego
        if not st["abierto"]:
            # firma None: el motivo real (el que vean las sondas) se toma sin mandar un "cambio".
            st.update(abierto=True, desde=t, insistencias=0, detalle=detalle, firma=None, seguido=False, racha=1,
                      racha_desde=t - CONFIRMAR_S, normal=0)
            mensaje(sintoma, "queja", texto(sintoma, "queja", detalle, equipo, direccion, play))

    if cierra:
        seg["cerrada"] = resuelta
        sintoma = QUEJA_DE_FALLA[resuelta][0]
        st = abiertos.get(sintoma)
        if st and st["abierto"]:
            st.update(abierto=False, cerrado=t, racha=0, normal=0, silencio_hasta=t + SILENCIO_S)
            mensaje(sintoma, "cierre", texto(sintoma, "cierre", st.get("detalle"), equipo, direccion, play))

    for sintoma, detalle in activos.items():
        st = abiertos.setdefault(sintoma, {"racha": 0, "normal": 0, "abierto": False})
        if detalle is False:
            st["racha"] = 0
            if st["abierto"]:
                st["normal"] += 1
                if pendientes_sintomas is not None:
                    de_la_pendiente = verificando and sintoma in pendientes_sintomas
                else:
                    de_la_pendiente = verificando and (pendiente_desde is None or st.get("desde", 0) >= pendiente_desde)
                if st["normal"] >= (1 if sintoma == "cortes" else NORMAL) and not de_la_pendiente:  # cortes mira 15 min atrás
                    st.update(abierto=False, cerrado=t)
                    mensaje(sintoma, "cierre", texto(sintoma, "cierre", st.get("detalle"), equipo, direccion, play))
            continue
        if not st["abierto"] and t < st.get("silencio_hasta", 0) and not regresion:  # una regresión rompe el silencio
            continue
        if not st["racha"]:
            st["racha_desde"] = t
        st["racha"], st["normal"] = st["racha"] + 1, 0
        firma = detalle.get("motivo") or (",".join(detalle["mundos"]) if "mundos" in detalle else None)
        if not st["abierto"]:
            if (sintoma == "cortes" or t - st.get("racha_desde", t) >= CONFIRMAR_S) and not esperando:
                st.update(abierto=True, desde=t, insistencias=0, detalle=detalle, firma=firma, seguido=False)
                txt = texto(sintoma, "queja", detalle, equipo, direccion, play)
                # Si ya había pasado, sin el saludo: "Volvió a pasar lo mismo que antes. Desde hace unos minutos…".
                # Solo si es la misma falla otra vez: dos fallas distintas pueden dar el mismo síntoma (sg-nlb y dns-play).
                mensaje(sintoma, "queja", (VUELVE + re.sub(r"^(Hola|Buenas)\. ", "", txt)) if st.get("cerrado") and regresion else txt)
            continue
        if firma and st.get("firma") is None:  # queja al toque: el primer motivo que ven las sondas no es un cambio
            st["firma"] = firma
        if firma and firma != st.get("firma") and "cambio" in MENSAJES[sintoma]:
            # El motivo nuevo tiene que mantenerse CONFIRMAR_S: mientras el lobby se reinicia (al reparar B2, por
            # ejemplo) el proxy da otro error durante un ciclo, y eso no es un cambio (ensayo del 21/10/2026).
            if st.get("firma_nueva") != firma:
                st.update(firma_nueva=firma, firma_nueva_desde=t)
                continue
            if t - st.get("firma_nueva_desde", t) < CONFIRMAR_S:
                continue
            st.update(firma=firma, firma_nueva=None, detalle=detalle)
            mensaje(sintoma, "cambio", texto(sintoma, "cambio", detalle, equipo, direccion, play))
            continue
        st["firma_nueva"] = None
        if sintoma in SEGUIMIENTOS and not st.get("seguido") and t - st["desde"] >= SEGUIMIENTOS[sintoma][0] * 60:
            st.update(seguido=True, detalle=detalle)
            mensaje(sintoma, "seguimiento", texto(sintoma, "seguimiento", detalle, equipo, direccion, play), SEGUIMIENTOS[sintoma][1])
            continue
        n = st.get("insistencias", 0)
        nuevos_cortes = sintoma == "cortes" and detalle.get("cortes", 0) > st.get("detalle", {}).get("cortes", 0) + 1
        if n < len(INSISTIR_MIN) and (t - st["desde"] >= INSISTIR_MIN[n] * 60 or nuevos_cortes):
            st.update(insistencias=n + 1, detalle=detalle)
            mensaje(sintoma, "insiste", texto(sintoma, "insiste", detalle, equipo, direccion, play, n))
        elif sintoma != "cortes":
            st["detalle"] = detalle
    seg["ultimo"] = t
    seg["ultimas"] = {"sondas": obs, "senales": {k: v for k, v in sen.items() if v is not None}, "sintomas": {k: v for k, v in activos.items() if v is not False}}
    return nuevos


DESPEDIDA = ("Les escribimos para agradecerles: hoy la red pasó por de todo y nos ayudaron a resolver cada problema y a "
             "explicárselo a la comunidad. Ya está todo funcionando. ¡Gracias por el trabajo!")


def despedida(seg, terminado, esperando, t=None):
    """El mensaje final, una sola vez: el equipo resolvió todas las fallas del juego, contestó la última explicación y no
    queda ninguna queja abierta. Sin esto, al terminar el cliente se callaba (ensayo del 29/10/2026)."""
    abiertas = any(st.get("abierto") for st in seg.get("sintomas", {}).values())
    if not terminado or esperando or abiertas or seg.get("despedida"):
        return []
    t = int(t or ahora())
    seg["despedida"] = t
    return [{"id": f"{t}-{random.randrange(16 ** 4):04x}", "ts": t, "de": "cliente", "tipo": "fin", "texto": DESPEDIDA}]


# ---------------------------------------------------------------------------------------------------------------
# Canal de cada equipo: los mensajes (del cliente, del equipo y los que escribe la organización como el cliente) y el
# seguimiento de los síntomas. En DynamoDB, un ítem por equipo (pk "cliente#<equipo>"): mensajes es una lista de JSON
# que solo crece (list_append: el validador y la API escriben a la vez sin pisarse); seguimiento lo escribe solo el
# validador.

class Canal:
    def __init__(self, modo):
        self.tabla = os.environ.get("TABLA_ESTADO") if modo == "lambda" else None
        self.archivo = AQUI / "canal.json"

    def _local(self):
        return json.loads(self.archivo.read_text()) if self.archivo.exists() else {}

    def seguimiento(self, equipo):
        if self.tabla:
            import boto3
            item = boto3.client("dynamodb").get_item(TableName=self.tabla, Key={"pk": {"S": f"cliente#{equipo}"}},
                                                     ProjectionExpression="seguimiento").get("Item", {})
            return json.loads(item["seguimiento"]["S"]) if "seguimiento" in item else {}
        return self._local().get(equipo, {}).get("seguimiento", {})

    def mensajes(self, equipo):
        if self.tabla:
            import boto3
            item = boto3.client("dynamodb").get_item(TableName=self.tabla, Key={"pk": {"S": f"cliente#{equipo}"}},
                                                     ProjectionExpression="mensajes").get("Item", {})
            return [json.loads(m["S"]) for m in item.get("mensajes", {}).get("L", [])]
        return self._local().get(equipo, {}).get("mensajes", [])

    def guardar(self, equipo, seguimiento, nuevos):
        if self.tabla:
            import boto3
            boto3.client("dynamodb").update_item(
                TableName=self.tabla, Key={"pk": {"S": f"cliente#{equipo}"}},
                UpdateExpression="SET seguimiento = :s, mensajes = list_append(if_not_exists(mensajes, :v), :m)",
                ExpressionAttributeValues={":s": {"S": json.dumps(seguimiento)}, ":v": {"L": []},
                                           ":m": {"L": [{"S": json.dumps(m, ensure_ascii=False)} for m in nuevos]}})
            return
        todo = self._local()
        canal = todo.setdefault(equipo, {"mensajes": []})
        canal["seguimiento"] = seguimiento
        canal["mensajes"] += nuevos
        self.archivo.write_text(json.dumps(todo, indent=1, ensure_ascii=False))


class Cliente:
    """Un ciclo del cliente simulado sobre los equipos de un validador.Validador: empezar() larga las sondas (corren
    mientras el validador hace sus chequeos) y terminar() lee las señales, actualiza el seguimiento y guarda."""

    def __init__(self, v, dominio=None, retener=False):
        """retener: el juego se está preparando (secuencia.py): ni quejas ni caída hasta que arranque para todos."""
        import validador
        self.v, self.dominio, self.retener = v, dominio if dominio is not None else validador.compartido("dominio"), retener
        self.canal = Canal(v.modo)
        self.ex, self.futuros = None, {}

    def direcciones(self, nombre, e):
        if self.dominio:
            return f"{nombre}.{self.dominio}", f"play.{nombre}.{self.dominio}"
        dns = e.nlb()["DNSName"]
        return None, dns

    def empezar(self):
        equipos = {n: e for n, e in self.v.equipos.items() if not e.error}
        # Antes del ciclo del validador: con un pedido sin contestar, la falla nueva todavía no suma caída.
        for n in equipos:
            try:
                self.v.en_espera[n] = self.retener or pedido_pendiente(self.canal.mensajes(n))
            except Exception as err:  # sin canal: cuenta como siempre
                print({"cliente": n, "sin_canal": str(err)[:120]})
        self.ex = ThreadPoolExecutor(max_workers=max(1, len(equipos)))
        for n, e in equipos.items():
            try:
                direccion, play = self.direcciones(n, e)
            except Exception as err:  # sin NLB todavía
                print({"cliente": n, "sin_direccion": str(err)[:120]})
                continue
            # Sin dominio no hay mapa ni Grafana por HTTPS.
            mapa, grafana = (f"https://mapa.{direccion}/", f"https://grafana.{direccion}/") if direccion else (None, None)
            self.futuros[n] = (direccion, play, self.ex.submit(sondear, play, play, direccion, mapa=mapa, grafana=grafana))

    def terminar(self):
        salida, guardar = {}, False
        for n, (direccion, play, futuro) in self.futuros.items():
            try:
                obs = futuro.result()
                sen = senales(self.v.equipos[n])
                seg = self.canal.seguimiento(n)
                fallas = self.v.estado["equipos"].get(n, {}).get("fallas", {})
                # Sin arreglar todavía: en verificación, rota, vuelta a romper, o vista rota y tapada por otra.
                pendientes = {f: d for f, d in fallas.items() if d.get("estado") in ("verificando", "rota", "regresion")
                              or (d.get("estado") == "oculta" and d.get("vista_rota"))}
                # La falla de la secuencia en juego (sembrada y sin resolver), aunque su siembra no haya terminado: el
                # cliente se queja de ella al toque y esa queja no se cierra hasta que el validador la dé por resuelta.
                sembradas = set(self.v.estado["equipos"].get(n, {}).get("sembradas", []))
                en_juego = next((f for f in secuencia.JUEGO if f in sembradas
                                 and fallas.get(f, {}).get("estado") not in secuencia.TERMINADAS), None)
                if en_juego:
                    pendientes.setdefault(en_juego, fallas.get(en_juego, {}))
                # La falla de la última queja al toque, si el validador ya la dio por resuelta: el cierre sale ahora.
                anticipada = seg.get("anticipada")
                resuelta = anticipada if fallas.get(anticipada, {}).get("estado") in secuencia.TERMINADAS else None
                # Salió del registro sin llegar a aplicarse: la siembra falló (o la repararon desde el panel).
                d_ant = fallas.get(anticipada, {})
                cancelada = anticipada if anticipada and not resuelta and anticipada not in sembradas and not d_ant.get("vista_rota") else None
                if cancelada and d_ant.pop("visible_desde", None):
                    guardar = True
                verificando = bool(pendientes)
                pendiente_desde = min((d.get("sembrada") or 0 for d in pendientes.values()), default=None) or None
                conocidas = all(f in SINTOMAS_FALLA for f in pendientes)
                esperando = self.retener or pedido_pendiente(self.canal.mensajes(n))
                nuevos = actualizar(seg, n, obs, sen, direccion or play, play, verificando=verificando,
                                    pendiente_desde=pendiente_desde,
                                    pendientes_sintomas=set().union(*(SINTOMAS_FALLA[f] for f in pendientes)) if conocidas else None,
                                    esperando=esperando, en_juego=en_juego, resuelta=resuelta, cancelada=cancelada,
                                    regresion=any(d.get("estado") == "regresion" for d in fallas.values()))
                # La plata corre desde la queja al toque, aunque el validador todavía no la vea rota (la siembra
                # sigue aplicándose): el mensaje y el panel de costo arrancan juntos.
                al_toque = next((m["ts"] for m in nuevos if m["tipo"] == "queja" and en_juego in QUEJA_DE_FALLA
                                 and m["sintoma"] == QUEJA_DE_FALLA[en_juego][0]), None)
                if al_toque and en_juego in fallas and not fallas[en_juego].get("visible_desde"):
                    fallas[en_juego]["visible_desde"] = al_toque
                    guardar = True
                terminado = all(fallas.get(f, {}).get("estado") in secuencia.TERMINADAS for f in secuencia.JUEGO)
                nuevos += despedida(seg, terminado, esperando or any(m["tipo"] == "cierre" for m in nuevos))
                self.canal.guardar(n, seg, nuevos)
                salida[n] = {"sondas": obs, "abiertos": sorted(k for k, s in seg["sintomas"].items() if s["abierto"]),
                             "nuevos": [m["texto"] for m in nuevos]}
            except Exception as err:  # un equipo con problemas no corta a los demás
                salida[n] = {"error": repr(err)[:200]}
        self.ex.shutdown(wait=False)
        if guardar and hasattr(self.v, "almacen"):
            self.v.almacen.guardar(self.v.estado)
        return salida
