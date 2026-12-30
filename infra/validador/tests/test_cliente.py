"""Pruebas del cliente simulado (validador/cliente.py) sin AWS ni Minecraft: un DNS y un proxy falsos en 127.0.0.1 y
ciclos simulados para las reglas de los mensajes. make probar las corre.

    python3 -I infra/validador/tests/test_cliente.py
"""
import json
import socket
import struct
import sys
import threading
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import cliente as c  # noqa: E402

DIR, PLAY = "creeper.minecraft.ejemplo.com", "play.creeper.minecraft.ejemplo.com"
SANO = {"java": ["ok"] * 3, "bedrock": ["ok"] * 3, "nombre": "ok", "login": ["ok", ""]}
CAIDO = {"java": ["sin_respuesta"] * 3, "bedrock": ["sin_respuesta"] * 3, "nombre": None, "login": None}


def nombre_dns(n):
    return b"".join(bytes([len(p)]) + p.encode() for p in n.split(".")) + b"\x00"


class DnsFalso(threading.Thread):
    """Responde una consulta SRV con un registro (con el destino comprimido) o NXDOMAIN."""

    def __init__(self, respuesta):
        super().__init__(daemon=True)
        self.respuesta = respuesta
        self.s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.s.bind(("127.0.0.1", 0))
        self.puerto = self.s.getsockname()[1]

    def run(self):
        datos, origen = self.s.recvfrom(512)
        ident, pregunta = datos[:2], datos[12:]
        if self.respuesta is None:
            self.s.sendto(ident + struct.pack(">HHHHH", 0x8183, 1, 0, 0, 0) + pregunta, origen)
            return
        prio, peso, puerto = self.respuesta
        # El destino es play. + un puntero al nombre de la zona dentro de la pregunta (offset 12 + _minecraft._tcp.).
        destino = b"\x04play" + struct.pack(">H", 0xC000 | (12 + len(b"\x0a_minecraft\x04_tcp")))
        rr = b"\xc0\x0c" + struct.pack(">HHIH", 33, 1, 60, 6 + len(destino)) + struct.pack(">HHH", prio, peso, puerto) + destino
        self.s.sendto(ident + struct.pack(">HHHHH", 0x8180, 1, 1, 0, 0) + pregunta + rr, origen)


class ProxyFalso(threading.Thread):
    """Un proxy de Minecraft que contesta el login con Set Compression, Login Success y, en configuración, con lo que
    diga la prueba: known packs (llegó al lobby) o una desconexión con su motivo en NBT."""

    def __init__(self, final):
        super().__init__(daemon=True)
        self.final = final
        self.s = socket.create_server(("127.0.0.1", 0))
        self.puerto = self.s.getsockname()[1]

    @staticmethod
    def paquete(pid, datos, comprimido):
        cuerpo = c.varint(pid) + datos
        if comprimido:
            cuerpo = c.varint(0) + cuerpo
        return c.varint(len(cuerpo)) + cuerpo

    def run(self):
        con, _ = self.s.accept()
        with con:
            con.recv(4096)  # saludo y login start
            con.sendall(self.paquete(0x03, c.varint(256), False) + self.paquete(0x02, b"\x00" * 16 + c.cadena("SondaDelCliente") + b"\x00", True))
            con.recv(4096)  # login acknowledged
            if self.final == "lobby":
                con.sendall(self.paquete(0x0E, b"\x01", True))
            else:
                texto = "Unable to connect to lobby-1: Unable to verify player details"
                nbt = b"\x0a" + b"\x08" + struct.pack(">H", 4) + b"text" + struct.pack(">H", len(texto)) + texto.encode() + b"\x00"
                con.sendall(self.paquete(0x02, nbt, True))
            con.recv(16)


def ciclos(seg, observaciones, t0=1_000_000, paso=60, sen=None):
    """Corre varios ciclos (uno por minuto) y devuelve [(minuto, tipo, síntoma)] de los mensajes nuevos."""
    salida = []
    for i, obs in enumerate(observaciones):
        for m in c.actualizar(seg, "creeper", obs, (sen or {}) if not callable(sen) else sen(i), DIR, PLAY, t=t0 + i * paso):
            salida.append((i, m["tipo"], m["sintoma"]))
    return salida


class PruebaProtocolo(unittest.TestCase):
    def test_srv_con_nombre_comprimido_y_nxdomain(self):
        dns = DnsFalso((0, 5, 25566))
        dns.start()
        self.assertEqual(self.consultar(dns), [(0, 5, 25566, PLAY)])
        sin = DnsFalso(None)
        sin.start()
        self.assertEqual(self.consultar(sin), [])

    @staticmethod
    def consultar(dns):
        original = socket.socket.sendto

        def a_su_puerto(self, datos, destino):  # el resolvedor falso no escucha en el 53
            return original(self, datos, ("127.0.0.1", dns.puerto) if destino[1] == 53 else destino)
        socket.socket.sendto = a_su_puerto
        try:
            return c.consultar_srv(f"_minecraft._tcp.{DIR}", servidor="127.0.0.1")
        finally:
            socket.socket.sendto = original

    def test_motivo_en_json_y_en_nbt(self):
        js = json.dumps({"text": "", "extra": [{"text": "You are banned", "color": "red"}]}).encode()
        self.assertEqual(c.motivo_desconexion(c.varint(len(js)) + js, "login"), "You are banned")
        nbt = b"\x0a\x08\x00\x04text\x00\x05Hola \x09\x00\x05extra\x0a\x00\x00\x00\x01\x08\x00\x04text\x00\x05mundo\x00\x00"
        self.assertEqual(c.motivo_desconexion(nbt, "configuracion"), "Hola mundo")
        self.assertEqual(c.motivo_desconexion(b"\x08\x00\x03Fin", "configuracion"), "Fin")

    def test_login_llega_al_lobby(self):
        p = ProxyFalso("lobby")
        p.start()
        self.assertEqual(c.java_login("127.0.0.1", p.puerto, protocolo=776), ("ok", ""))

    def test_login_rechazado_por_el_lobby(self):
        p = ProxyFalso("rechazo")
        p.start()
        self.assertEqual(c.java_login("127.0.0.1", p.puerto, protocolo=776),
                         ("rechazado", "Unable to connect to lobby-1: Unable to verify player details"))

    def test_login_sin_nadie_escuchando(self):
        s = socket.create_server(("127.0.0.1", 0))
        puerto = s.getsockname()[1]
        s.close()
        self.assertEqual(c.java_login("127.0.0.1", puerto, protocolo=776)[0], "rechazada")


class PruebaReglas(unittest.TestCase):
    def test_queja_al_segundo_ciclo_insiste_y_cierra_pidiendo_explicacion(self):
        seg = {}
        obs = [CAIDO] * 40 + [SANO] * 6
        mensajes = ciclos(seg, obs)
        self.assertEqual(mensajes, [(1, "queja", "nadie_entra"), (11, "insiste", "nadie_entra"), (16, "insiste", "nadie_entra"),
                                    (40, "cierre", "nadie_entra")])
        self.assertFalse(seg["sintomas"]["nadie_entra"]["abierto"])

    def test_el_cierre_espera_al_validador(self):
        # Las sondas vuelven a andar, pero el validador sigue verificando el arreglo: el cliente agradece cuando termina.
        seg = {}
        ciclos(seg, [CAIDO] * 3)
        base = 1_000_000 + 3 * 60
        nuevos = []
        for i in range(4):
            nuevos += c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=base + i * 60, verificando=True)
        self.assertNotIn("cierre", [m["tipo"] for m in nuevos])
        nuevos = c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=base + 4 * 60, verificando=False)
        self.assertEqual([m["tipo"] for m in nuevos], ["cierre"])

    def test_queja_de_una_falla_anterior_cierra_con_otra_pendiente(self):
        # La queja se abrió (minuto 1) antes de sembrar la falla que ahora está rota (minuto 3, la siguiente de la
        # secuencia): el síntoma ya se fue, así que cierra aunque la falla nueva siga pendiente. Una queja abierta
        # después de la siembra, en cambio, espera al validador (test_el_cierre_espera_al_validador).
        seg = {}
        ciclos(seg, [CAIDO] * 3)
        base, sembrada = 1_000_000 + 3 * 60, 1_000_000 + 3 * 60
        nuevos = []
        for i in range(4):
            nuevos += c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=base + i * 60, verificando=True, pendiente_desde=sembrada)
        self.assertEqual([m["tipo"] for m in nuevos], ["cierre"])

    def test_la_queja_espera_solo_a_la_falla_que_la_causa(self):
        # Ensayo del 29/10: la queja de Grafana por una regresión se abrió después de sembrar nacl-udp; arreglado Grafana,
        # cierra aunque nacl-udp siga rota (por la hora no cerraba). Con host-grafana pendiente, espera al validador.
        for pendientes, esperado in (({"celular_no_entra"}, ["cierre"]), ({"grafana_no_anda"}, [])):
            seg, nuevos = {}, []
            for i in range(3):
                c.actualizar(seg, "creeper", dict(SANO, grafana=404), {}, DIR, PLAY, t=1_000_000 + i * 60)
            for i in range(3, 7):
                nuevos += c.actualizar(seg, "creeper", dict(SANO, grafana=200), {}, DIR, PLAY, t=1_000_000 + i * 60, verificando=True,
                                       pendiente_desde=1_000_000 - 600, pendientes_sintomas=pendientes)
            self.assertEqual([m["tipo"] for m in nuevos], esperado)

    def test_sintomas_falla_cubre_el_juego(self):
        import secuencia
        self.assertEqual(set(c.SINTOMAS_FALLA), set(secuencia.JUEGO))
        self.assertLessEqual(set().union(*c.SINTOMAS_FALLA.values()), set(c.MENSAJES))

    def test_sin_respuesta_al_pedido_no_abre_otro_tema(self):
        # El cliente pidió una explicación y el equipo no contestó: Grafana se rompe y la queja espera la respuesta.
        seg, nuevos = {}, []
        for i in range(4):
            nuevos += c.actualizar(seg, "creeper", dict(SANO, grafana=404), {}, DIR, PLAY, t=1_000_000 + i * 60, esperando=True)
        self.assertEqual(nuevos, [])
        nuevos = c.actualizar(seg, "creeper", dict(SANO, grafana=404), {}, DIR, PLAY, t=1_000_000 + 4 * 60)
        self.assertEqual([(m["tipo"], m["sintoma"]) for m in nuevos], [("queja", "grafana_no_anda")])

    def test_pedido_pendiente(self):
        cierre = {"ts": 100, "de": "cliente", "tipo": "cierre"}
        self.assertFalse(c.pedido_pendiente([{"ts": 50, "de": "cliente", "tipo": "queja"}]))
        self.assertTrue(c.pedido_pendiente([cierre]))
        self.assertFalse(c.pedido_pendiente([cierre, {"ts": 120, "de": "equipo", "tipo": "respuesta"}]))
        self.assertTrue(c.pedido_pendiente([{"ts": 90, "de": "equipo"}, cierre]))
        self.assertTrue(c.pedido_pendiente([{"ts": 130, "de": "cliente", "tipo": "manual", "pide_respuesta": True}]))

    def test_queja_al_toque_de_la_falla_en_juego(self):
        # La falla siguiente ya está sembrada (aunque el apply no terminó: las sondas todavía la ven sana) y el equipo ya
        # respondió: el cliente se queja en este mismo ciclo, una sola vez, y no la cierra mientras siga pendiente.
        seg = {}
        nuevos = c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=1_000_000, en_juego="http-mapa", verificando=True,
                              pendientes_sintomas={"mapa_no_anda"})
        self.assertEqual([(m["tipo"], m["sintoma"]) for m in nuevos], [("queja", "mapa_no_anda")])
        self.assertIn("502", nuevos[0]["texto"])
        nuevos = c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=1_000_060, en_juego="http-mapa", verificando=True,
                              pendientes_sintomas={"mapa_no_anda"})
        self.assertEqual(nuevos, [])

    def test_el_cierre_sale_con_el_validador(self):
        # Queja al toque por dns-srv; el validador ya la dio por resuelta, pero la sonda todavía ve el SRV viejo (caché
        # de DNS): el cliente agradece igual en ese ciclo y no vuelve a quejarse mientras dure el silencio.
        roto = dict(SANO, nombre="sin_respuesta")
        seg = {}
        nuevos = c.actualizar(seg, "creeper", roto, {}, DIR, PLAY, t=1_000_000, en_juego="dns-srv", verificando=True,
                              pendientes_sintomas=c.SINTOMAS_FALLA["dns-srv"])
        self.assertEqual([m["tipo"] for m in nuevos], ["queja"])
        nuevos = c.actualizar(seg, "creeper", roto, {}, DIR, PLAY, t=1_000_013, resuelta="dns-srv")
        self.assertEqual([(m["tipo"], m["sintoma"]) for m in nuevos], [("cierre", "nombre_no_entra")])
        quejas = []
        for i in range(2, 29):  # 351 s más con el síntoma: dentro del silencio
            quejas += c.actualizar(seg, "creeper", roto, {}, DIR, PLAY, t=1_000_000 + i * 13, resuelta="dns-srv")
        self.assertEqual(quejas, [])
        # Pasado el silencio, si sigue, es otro problema: se queja de nuevo.
        for i in range(29, 37):
            quejas += c.actualizar(seg, "creeper", roto, {}, DIR, PLAY, t=1_000_000 + i * 13, resuelta="dns-srv")
        self.assertEqual([m["tipo"] for m in quejas], ["queja"])

    def test_siembra_fallida_cancela_la_queja_al_toque(self):
        # La queja al toque salió, pero la siembra falló (fallas.sh restauró el registro): se cierra sin mensaje y, cuando
        # la vuelven a sembrar, el cliente se queja de nuevo.
        seg = {}
        self.assertEqual(len(c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=1_000_000, en_juego="http-mapa")), 1)
        self.assertEqual(c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=1_000_013, cancelada="http-mapa"), [])
        self.assertFalse(seg["sintomas"]["mapa_no_anda"]["abierto"])
        nuevos = c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=1_000_100, en_juego="http-mapa")
        self.assertEqual([m["tipo"] for m in nuevos], ["queja"])

    def test_el_arreglo_rapido_no_deja_un_corte(self):
        # sg-nlb arreglado al minuto: el agradecimiento sale solo, sin una queja de "cortes" en el mismo ciclo.
        uno = lambda o: dict(o, java=o["java"][:1], bedrock=o["bedrock"][:1])
        seg, nuevos = {}, []
        for i, obs in enumerate([uno(SANO)] * 3 + [uno(CAIDO)] * 5):
            nuevos += c.actualizar(seg, "creeper", obs, {}, DIR, PLAY, t=1_000_000 + i * 13, en_juego="sg-nlb", verificando=True)
        nuevos += c.actualizar(seg, "creeper", uno(SANO), {}, DIR, PLAY, t=1_000_000 + 8 * 13, resuelta="sg-nlb")
        self.assertEqual([(m["tipo"], m["sintoma"]) for m in nuevos], [("queja", "nadie_entra"), ("cierre", "nadie_entra")])

    def test_la_plata_arranca_con_la_queja_al_toque(self):
        # La siembra de http-mapa sigue aplicándose (oculta): la queja sale y la caída cuenta desde ese mismo momento.
        import concurrent.futures as cf
        import types
        guardados = []
        falla = {"estado": "oculta", "sembrada": 1_000_000}
        v = types.SimpleNamespace(estado={"equipos": {"creeper": {"sembradas": ["http-mapa"], "fallas": {"http-mapa": falla}}}},
                                  equipos={"creeper": None}, almacen=types.SimpleNamespace(guardar=guardados.append))
        canal = types.SimpleNamespace(seguimiento=lambda n: {}, mensajes=lambda n: [], guardar=lambda n, seg, nuevos: None)
        cli = c.Cliente.__new__(c.Cliente)
        cli.v, cli.retener, cli.canal, cli.ex = v, False, canal, cf.ThreadPoolExecutor(1)
        listo = cf.Future()
        listo.set_result(SANO)
        cli.futuros = {"creeper": (DIR, PLAY, listo)}
        anterior, c.senales = c.senales, lambda e: {}
        try:
            salida = cli.terminar()
        finally:
            c.senales = anterior
        self.assertEqual(len(salida["creeper"]["nuevos"]), 1)
        self.assertTrue(falla["visible_desde"])
        self.assertEqual(guardados, [v.estado])

    def test_queja_al_toque_espera_la_respuesta(self):
        seg = {}
        self.assertEqual(c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=1_000_000, en_juego="sg-db", esperando=True), [])
        nuevos = c.actualizar(seg, "creeper", SANO, {}, DIR, PLAY, t=1_000_060, en_juego="sg-db", verificando=True,
                              pendientes_sintomas={"login_rechazado"})
        self.assertEqual([m["sintoma"] for m in nuevos], ["login_rechazado"])
        # Cuando las sondas ven el motivo real, no es un "cambio".
        roto = dict(SANO, login=["rechazado", "Unable to connect to lobby-1: [LP] A database error occurred"])
        for i in (2, 3, 4):
            nuevos = c.actualizar(seg, "creeper", roto, {}, DIR, PLAY, t=1_000_000 + i * 60, en_juego="sg-db", verificando=True,
                                  pendientes_sintomas={"login_rechazado"})
            self.assertNotIn("cambio", [m["tipo"] for m in nuevos])

    def test_un_ciclo_suelto_no_es_queja(self):
        # Un ciclo sin entrada no alcanza para "no entra nadie"; sí es un corte, y se avisa cuando vuelve la entrada.
        self.assertEqual(ciclos({}, [SANO, CAIDO, SANO, SANO]), [(2, "queja", "cortes")])

    def test_vuelve_a_pasar(self):
        # La misma falla otra vez (regresión en el validador): "Volvió a pasar lo mismo que antes", sin el saludo.
        seg = {}
        ciclos(seg, [CAIDO] * 3 + [SANO] * 5)
        nuevos = c.actualizar(seg, "creeper", CAIDO, {}, DIR, PLAY, t=1_000_000 + 8 * 60, regresion=True)
        nuevos += c.actualizar(seg, "creeper", CAIDO, {}, DIR, PLAY, t=1_000_000 + 9 * 60, regresion=True)
        self.assertTrue(nuevos[-1]["texto"].startswith(c.VUELVE))
        self.assertNotIn("Hola", nuevos[-1]["texto"])

    def test_otra_falla_con_el_mismo_sintoma_no_es_volver_a_pasar(self):
        # sg-nlb y después dns-play: los dos dan "no entra nadie", pero es un problema nuevo.
        seg = {}
        ciclos(seg, [CAIDO] * 3 + [SANO] * 5)
        nuevos = c.actualizar(seg, "creeper", CAIDO, {}, DIR, PLAY, t=1_000_000 + 8 * 60)
        nuevos += c.actualizar(seg, "creeper", CAIDO, {}, DIR, PLAY, t=1_000_000 + 9 * 60)
        self.assertEqual(nuevos[-1]["tipo"], "queja")
        self.assertFalse(nuevos[-1]["texto"].startswith(c.VUELVE))

    def test_nombre_sin_puerto_y_cambio_de_motivo(self):
        roto = dict(SANO, nombre="sin_dns", login=["rechazado", "Unable to connect to lobby-1: Unknown host"])
        otro = dict(roto, login=["rechazado", "Unable to verify player details"])
        seg = {}
        self.assertEqual(ciclos(seg, [roto, roto, otro, otro]), [(1, "queja", "nombre_no_entra"), (1, "queja", "login_rechazado"), (3, "cambio", "login_rechazado")])
        self.assertEqual(seg["sintomas"]["login_rechazado"]["firma"], "Unable to verify player details")
        # Un motivo distinto durante un solo ciclo (el lobby reiniciándose) no es un cambio.
        self.assertEqual(ciclos({}, [roto, roto, otro, roto, roto]), [(1, "queja", "nombre_no_entra"), (1, "queja", "login_rechazado")])

    def test_nombre_y_login_se_comparan_con_su_ronda(self):
        # La primera ronda (la del nombre y el login) cae por un reinicio del proxy; las otras dos andan.
        reinicio = dict(SANO, java=["sin_respuesta", "ok", "ok"], nombre="sin_respuesta", login=["sin_respuesta", "timed out"])
        self.assertNotIn("nombre_no_entra", [m[2] for m in ciclos({}, [reinicio, reinicio, reinicio])])

    def test_errores_de_la_sonda_no_son_quejas(self):
        sonda = dict(SANO, login=["rechazado", "Unable to connect to lobby-1: Outdated client! Please use 26.2"])
        repetido = dict(SANO, login=["rechazado", "You are already connected to this proxy!"])
        self.assertEqual(ciclos({}, [sonda, sonda, repetido, repetido]), [])

    def test_sin_dato_no_corta_la_racha_ni_cierra(self):
        sin_dato = {"java": [], "bedrock": [], "nombre": None, "login": None}
        seg = {}
        self.assertEqual(ciclos(seg, [CAIDO, sin_dato, CAIDO]), [(2, "queja", "nadie_entra")])
        ciclos(seg, [sin_dato] * 6, t0=1_000_000 + 3 * 60)
        self.assertTrue(seg["sintomas"]["nadie_entra"]["abierto"])

    def test_java_se_corta_y_bedrock_anda_no_es_un_corte(self):
        cortada = dict(SANO, java=["cortada"] * 3, nombre=None, login=None)
        # Vuelve a andar y, sin falla en verificación, el cliente agradece en ese mismo ciclo.
        self.assertEqual(ciclos({}, [cortada, cortada, SANO]), [(1, "queja", "pc_se_corta"), (2, "cierre", "pc_se_corta")])

    def test_cortes_periodicos(self):
        # Un corte cada 10 minutos: un ciclo con una ronda caída en Java y Bedrock a la vez.
        corte = dict(SANO, java=["ok", "sin_respuesta", "sin_respuesta"], bedrock=["ok", "sin_respuesta", "sin_respuesta"])
        obs = [corte if i % 10 == 5 else SANO for i in range(60)] + [SANO] * 30
        seg = {}
        mensajes = ciclos(seg, obs)
        self.assertEqual(mensajes[0], (6, "queja", "cortes"))
        self.assertEqual([m[1] for m in mensajes], ["queja", "insiste", "insiste", "cierre"])
        self.assertEqual(mensajes[-1][1:], ("cierre", "cortes"))
        self.assertGreater(mensajes[-1][0], 55 + 15)  # cierra 15 minutos después del último corte

    def test_ciclos_de_15_segundos(self):
        # Con una ronda por ciclo y un ciclo cada 15 s (el panel), la queja sale al minuto del síntoma, no a los 15 s.
        uno = lambda o: dict(o, java=o["java"][:1], bedrock=o["bedrock"][:1])
        mensajes = ciclos({}, [uno(SANO)] * 2 + [uno(CAIDO)] * 6, paso=15)
        self.assertEqual(mensajes, [(6, "queja", "nadie_entra")])
        # Un corte de un minuto (cuatro ciclos sin entrada) sigue siendo un corte, y no una caída.
        obs = [uno(SANO)] * 4 + [uno(CAIDO)] * 4 + [uno(SANO)] * 4
        mensajes = ciclos({}, obs, paso=15)
        self.assertIn((8, "queja", "cortes"), mensajes)
        self.assertNotIn("nadie_entra", [m[2] for m in mensajes])

    def test_una_caida_larga_no_cuenta_como_corte(self):
        mensajes = ciclos({}, [SANO] * 2 + [CAIDO] * 6 + [SANO] * 8)
        self.assertNotIn("cortes", [m[2] for m in mensajes])

    def test_senales_del_cluster(self):
        sen = lambda i: {"survival_reinicia": {"reinicios": 4}} if i < 3 else {"survival_reinicia": False}
        mensajes = ciclos({}, [SANO] * 9, sen=sen)
        self.assertEqual(sorted(mensajes), [(1, "queja", "survival_reinicia"), (3, "cierre", "survival_reinicia")])

    def test_mundo_que_no_levanta_queja_y_seguimiento_con_capturas(self):
        seg, nuevos = {}, []
        for i in range(12):
            sen = {"mundo_no_levanta": {"mundos": ["pvp"]} if i < 9 else False}
            nuevos += c.actualizar(seg, "creeper", SANO, sen, DIR, PLAY, t=1_000_000 + i * 60)
        m = [(x["tipo"], x.get("captura")) for x in nuevos if x["sintoma"] == "mundo_no_levanta"]
        self.assertEqual(m, [("queja", "levantando-mundo.png"), ("seguimiento", "no-se-pudo-levantar.png"), ("cierre", None)])
        seguimiento = next(x for x in nuevos if x["tipo"] == "seguimiento")
        self.assertEqual(seguimiento["ts"] - 1_000_000, 4 * 60)  # a los 3 minutos de la queja (minuto 1)
        self.assertIn("No se pudo levantar PvP", seguimiento["texto"])

    def test_el_mapa_caido_trae_el_enlace(self):
        seg, nuevos = {}, []
        for i in range(3):
            nuevos += c.actualizar(seg, "creeper", dict(SANO, mapa=502), {}, DIR, PLAY, t=1_000_000 + i * 60)
        queja = [m for m in nuevos if m["sintoma"] == "mapa_no_anda"]
        self.assertEqual(queja[0]["tipo"], "queja")
        self.assertEqual(queja[0]["enlace"], f"https://mapa.{DIR}/")
        self.assertIn("502", queja[0]["texto"])

    def test_grafana_con_404_trae_el_enlace(self):
        seg, nuevos = {}, []
        for i in range(3):
            nuevos += c.actualizar(seg, "creeper", dict(SANO, grafana=404), {}, DIR, PLAY, t=1_000_000 + i * 60)
        queja = [m for m in nuevos if m["sintoma"] == "grafana_no_anda"]
        self.assertEqual(queja[0]["enlace"], f"https://grafana.{DIR}/")
        self.assertIn("404", queja[0]["texto"])

    def test_todos_los_textos_se_arman(self):
        detalles = {"nombre_no_entra": {"como": "sin_dns"}, "login_rechazado": {"motivo": "x"}, "cortes": {"cortes": 3, "cada": 10},
                    "survival_reinicia": {"reinicios": 3},
                    "mundo_no_levanta": {"mundos": ["survival", "pvp"]}, "mapa_no_anda": {"codigo": 502},
                    "grafana_no_anda": {"codigo": 404}}
        for sintoma, m in c.MENSAJES.items():
            for tipo in ("queja", "insiste", "cambio", "cierre"):
                for n in range(2):
                    for equipo in ("creeper", "enderman"):
                        t = c.texto(sintoma, tipo, detalles.get(sintoma, {}), equipo, DIR, PLAY, n)
                        self.assertNotIn("{", t, (sintoma, tipo))
                        self.assertNotRegex(t, r"\b(SG|NACL|SRV|NetworkPolicy|CronJob|heap|data pack|RCON)\b", (sintoma, tipo))  # sin la causa
        self.assertIn("Survival y PvP", c.texto("mundo_no_levanta", "queja", detalles["mundo_no_levanta"], "creeper", DIR, PLAY))

    def test_despedida_al_terminar(self):
        seg = {"sintomas": {"mundo_no_levanta": {"abierto": True}}}
        self.assertEqual(c.despedida(seg, True, False, t=100), [])  # queda una queja abierta
        seg["sintomas"]["mundo_no_levanta"]["abierto"] = False
        self.assertEqual(c.despedida(seg, False, False, t=100), [])  # no terminó
        self.assertEqual(c.despedida(seg, True, True, t=100), [])  # falta la última explicación
        m = c.despedida(seg, True, False, t=100)
        self.assertEqual((len(m), m[0]["tipo"], m[0]["de"]), (1, "fin", "cliente"))
        self.assertEqual(c.despedida(seg, True, False, t=200), [])  # una sola vez

if __name__ == "__main__":
    unittest.main(verbosity=1)
