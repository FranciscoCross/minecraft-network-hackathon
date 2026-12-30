"""Pruebas de los estados de una falla en el validador (validador/validador.py) y de la secuencia del juego
(validador/secuencia.py), sin AWS ni clúster. make probar las corre.

    python3 -I infra/validador/tests/test_validador.py
"""
import random
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import secuencia as s  # noqa: E402
import validador as v  # noqa: E402


def validador(fallas):
    val = v.Validador.__new__(v.Validador)
    val.estado = {"equipos": {"creeper": {"fallas": fallas}}}
    val.en_espera = {}
    return val


def pasos(val, falla, resultados, t0=1_000_000):
    d = val.estado["equipos"]["creeper"]["fallas"][falla]
    for i, r in enumerate(resultados):
        with mock.patch.object(v, "ahora", return_value=t0 + i * 60):
            val.transicion("creeper", falla, d, r)
    return d


class Transiciones(unittest.TestCase):
    def test_sana_antes_del_apply_no_es_un_arreglo(self):
        # fallas.sh registra la falla y el apply tarda: los primeros ciclos la ven sana.
        val = validador({"host-grafana": {"estado": "oculta"}})
        d = pasos(val, "host-grafana", ["sana"] * 4)
        self.assertEqual(d["estado"], "oculta")
        self.assertNotIn("visible_desde", d)  # el panel de costo no lo cuenta caído mientras se aplica
        self.assertEqual(v.caida(val.estado["equipos"]["creeper"]), (False, 0))
        self.assertEqual(pasos(val, "host-grafana", ["rota"])["estado"], "rota")

    def test_arreglo_despues_de_verla_rota(self):
        val = validador({"host-grafana": {"estado": "oculta"}})
        d = pasos(val, "host-grafana", ["rota"] + ["sana"] * 3)
        self.assertEqual(d["estado"], "resuelta")

    def test_la_caida_cuenta_desde_que_contestan(self):
        # Rota mientras el equipo no contestó el pedido anterior: la queja está retenida y la caída no corre.
        val = validador({"host-grafana": {"estado": "oculta"}})
        val.en_espera["creeper"] = True
        d = pasos(val, "host-grafana", ["rota"] * 3)
        self.assertEqual(d["estado"], "rota")
        self.assertNotIn("visible_desde", d)
        val.en_espera["creeper"] = False
        d = pasos(val, "host-grafana", ["rota"], t0=2_000_000)
        self.assertEqual(d["visible_desde"], 2_000_000)

    def test_oculta_detras_de_otra_y_arreglada_igual_cuenta(self):
        # sg-db sigue oculta mientras dns-play esté rota; si la arreglan antes, el arreglo vale (y cuenta en el primer
        # chequeo sano: VERIFICACION_S en 0).
        val = validador({"dns-play": {"estado": "rota", "vista_rota": True}, "sg-db": {"estado": "oculta"}})
        d = pasos(val, "sg-db", ["rota", "sana"])
        self.assertEqual(d["estado"], "resuelta")

    def test_un_atajo_se_tiene_que_mantener(self):
        # Abrir el SG a todo para probar y corregirlo enseguida: no queda como atajo.
        val = validador({"sg-db": {"estado": "rota", "vista_rota": True, "visible_desde": 1}})
        d = pasos(val, "sg-db", ["atajo", "sana"])
        self.assertEqual(d["estado"], "resuelta")
        val = validador({"sg-db": {"estado": "rota", "vista_rota": True, "visible_desde": 1}})
        d = pasos(val, "sg-db", ["atajo", "atajo"])  # un minuto después, sigue: atajo
        self.assertEqual(d["estado"], "atajo")

    def test_arreglada_antes_de_la_queja_no_cuenta_hasta_la_queja(self):
        # El equipo arregló la falla nueva mientras escribía la explicación anterior (queja retenida): sin visible_desde
        # no se resuelve; con la queja (que lo pone), sí.
        val = validador({"sg-db": {"estado": "rota", "vista_rota": True}})
        d = pasos(val, "sg-db", ["sana"])
        self.assertEqual(d["estado"], "rota")
        d["visible_desde"] = 1_000_050
        d = pasos(val, "sg-db", ["sana"], t0=1_000_060)
        self.assertEqual(d["estado"], "resuelta")

    def test_con_verificacion_el_arreglo_se_tiene_que_mantener(self):
        val = validador({"sg-db": {"estado": "rota", "vista_rota": True, "visible_desde": 1}})
        anterior, v.VERIFICACION_S = v.VERIFICACION_S, 120
        try:
            d = pasos(val, "sg-db", ["sana"])
            self.assertEqual(d["estado"], "verificando")
        finally:
            v.VERIFICACION_S = anterior


class Chequeos(unittest.TestCase):
    def test_srv_con_el_puerto_bien_y_otro_destino_sigue_roto(self):
        # Ensayo del 30/10/2026: el equipo dejó el puerto en 25565 pero apuntó el SRV a creeper.<dominio> (sin registro
        # A). Por la dirección habitual no entraba nadie y el validador lo daba por resuelto.
        def equipo(valor):
            e = mock.MagicMock()
            e.nombre = "creeper"
            e.nlb.return_value = {"DNSName": "mc-creeper-juego-abc.elb.sa-east-1.amazonaws.com"}
            e.api.return_value = {"ResourceRecordSets": [{"Name": "_minecraft._tcp.creeper.ejemplo.com.", "Type": "SRV",
                                                          "ResourceRecords": [{"Value": valor}]}]}
            return e
        with mock.patch.dict(v.os.environ, {"ZONA_ID": "Z1", "DOMINIO": "ejemplo.com"}):
            self.assertEqual(v.chequeo_dns_srv(equipo("0 5 25565 play.creeper.ejemplo.com"), {})[0], "sana")
            self.assertEqual(v.chequeo_dns_srv(equipo("0 5 25565 play.creeper.ejemplo.com."), {})[0], "sana")
            self.assertEqual(v.chequeo_dns_srv(equipo("0 5 25565 mc-creeper-juego-abc.elb.sa-east-1.amazonaws.com"), {})[0], "sana")
            self.assertEqual(v.chequeo_dns_srv(equipo("0 5 25565 creeper.ejemplo.com"), {}),
                             ("rota", "SRV en 25565 hacia creeper.ejemplo.com"))
            self.assertEqual(v.chequeo_dns_srv(equipo("0 5 25566 play.creeper.ejemplo.com"), {})[0], "rota")


class Secuencia(unittest.TestCase):
    def test_un_orden_por_equipo(self):
        ordenes = [s.orden(i) for i in range(5)]
        self.assertEqual(len({o[0] for o in ordenes}), 5)  # cada equipo arranca con otra
        for o in ordenes:
            self.assertEqual(sorted(o), sorted(s.JUEGO))
        self.assertEqual(sorted(s.JUEGO), sorted(v.CATALOGO))  # el juego son todas las fallas del catálogo

    def test_sorteo_distinto_en_cada_paso(self):
        equipos = ["creeper", "enderman", "zombie", "skeleton", "wither"]
        for semilla in range(20):
            ordenes = s.sortear(equipos, random.Random(semilla))
            for paso in range(len(s.JUEGO)):
                self.assertEqual(len({ordenes[n][paso] for n in equipos}), len(equipos))
            for o in ordenes.values():
                self.assertEqual(sorted(o), sorted(s.JUEGO))
            # Ningún equipo recibe lo mismo que otro con 1 a 3 pasos de atraso (con una rotación sola, pasaba siempre).
            for a in equipos:
                for b in equipos:
                    for d in (1, 2, 3):
                        pasos = range(len(s.JUEGO) - d)
                        self.assertFalse(a != b and all(ordenes[a][k + d] == ordenes[b][k] for k in pasos), (semilla, a, b, d))
        sec = {"ordenes": {"creeper": ordenes["creeper"]}}
        self.assertEqual(s.orden_de(sec, "creeper", 3), ordenes["creeper"])
        self.assertEqual(s.orden_de(sec, "nuevo", 3), s.orden(3))  # se agregó después de comenzar

    def test_siembra_la_que_sigue_cuando_la_anterior_se_resolvio(self):
        o = s.orden(0)
        self.assertEqual(s.decidir(o, {}, set(), False, 0), ("sembrar", o[0]))
        fallas = {o[0]: {"estado": "rota", "vista_rota": True}}
        self.assertEqual(s.decidir(o, fallas, {o[0]}, False, 0), ("esperar", o[0]))
        fallas[o[0]]["estado"] = "verificando"
        self.assertEqual(s.decidir(o, fallas, {o[0]}, False, 0), ("esperar", o[0]))
        fallas[o[0]]["estado"] = "atajo"
        self.assertEqual(s.decidir(o, fallas, {o[0]}, False, 0), ("sembrar", o[1]))
        self.assertEqual(s.decidir(o, fallas, {o[0]}, True, 0), ("esperar", o[1]))  # trabajo en curso

    def test_reparada_por_la_organizacion_no_se_vuelve_a_sembrar(self):
        o = s.orden(0)
        fallas = {o[0]: {"estado": "verificando", "vista_rota": True}}
        self.assertEqual(s.decidir(o, fallas, set(), False, 0), ("esperar", o[0]))

    def test_un_trabajo_fallido_se_reintenta_y_despues_se_traba(self):
        o = s.orden(0)
        fallas = {o[0]: {"estado": "oculta"}}  # el registro se escribió y el apply falló: fallas.sh lo restauró
        self.assertEqual(s.decidir(o, fallas, set(), False, 1), ("sembrar", o[0]))
        self.assertEqual(s.decidir(o, fallas, set(), False, s.INTENTOS), ("trabada", o[0]))

    def test_trabajo_cortado_por_tiempo_y_registro_leido_antes(self):
        o = s.orden(0)
        fallas = {o[0]: {"estado": "oculta"}}
        # Cortado por tiempo: fallas.sh no restauró el registro, así que figura sembrada sin haberse aplicado.
        self.assertEqual(s.decidir(o, fallas, {o[0]}, False, 1, "TIMED_OUT"), ("sembrar", o[0]))
        # Terminó bien, pero el registro se leyó antes de que el trabajo lo escribiera: no se siembra dos veces.
        self.assertEqual(s.decidir(o, fallas, set(), False, 0, "SUCCEEDED"), ("esperar", o[0]))

    def test_terminado(self):
        o = s.orden(0)
        self.assertEqual(s.decidir(o, {f: {"estado": "resuelta"} for f in o}, set(), False, 0), ("terminado", None))
        self.assertEqual(s.progreso(o, {o[0]: {"estado": "resuelta"}}), (1, 8, o[1]))

    def test_avanzar_lanza_el_trabajo_y_quita_las_resueltas(self):
        o = s.orden(0)
        val = validador({o[0]: {"estado": "resuelta", "vista_rota": True}})
        val.equipos = {"creeper": None}
        val.estado["equipos"]["creeper"]["sembradas"] = [o[0]]
        cb = mock.MagicMock()
        cb.list_builds_for_project.return_value = {"ids": []}
        with mock.patch.object(s, "leer", return_value={"activa": True, "inicio": 0}), \
                mock.patch.dict(sys.modules, boto3=mock.MagicMock(client=lambda servicio: cb)):
            self.assertEqual(s.avanzar(val, {"creeper": 0}, "tabla", "mcnet-fallas"), {"creeper": f"sembrar {o[1]}"})
        env = {e["name"]: e["value"] for e in cb.start_build.call_args.kwargs["environmentVariablesOverride"]}
        self.assertEqual((env["ACCION"], env["FALLA"], env["QUITAR"], env["SOLICITANTE"]), ("romper", o[1], o[0], "secuencia"))

    def test_la_siguiente_espera_a_que_cierre_la_queja_de_la_anterior(self):
        o = s.orden(0)
        fallas = {o[0]: {"estado": "resuelta", "vista_rota": True}}
        self.assertEqual(s.decidir(o, fallas, {o[0]}, False, 0, queja_abierta=True), ("esperar", o[1]))
        val = validador({o[0]: {"estado": "resuelta", "vista_rota": True, "resuelta_en": 1_000_000}})
        val.equipos = {"creeper": None}
        val.estado["equipos"]["creeper"]["sembradas"] = [o[0]]
        cb = mock.MagicMock()
        cb.list_builds_for_project.return_value = {"ids": []}
        with mock.patch.object(s, "leer", return_value={"activa": True, "inicio": 0}), \
                mock.patch.dict(sys.modules, boto3=mock.MagicMock(client=lambda servicio: cb)):
            # ruta-nat: el pod del mundo sigue en backoff unos minutos después de volver la ruta.
            abiertos = {"creeper": ["mundo_no_levanta"]}
            self.assertEqual(s.avanzar(val, {"creeper": 0}, "tabla", "p", abiertos, t=1_000_240), {"creeper": f"esperar {o[1]}"})
            cb.start_build.assert_not_called()
            self.assertEqual(s.avanzar(val, {"creeper": 0}, "tabla", "p", {"creeper": []}, t=1_000_300), {"creeper": f"sembrar {o[1]}"})
            # Una queja que no cierra no traba el juego: pasado QUEJA_MAX, se siembra igual.
            t = 1_000_000 + s.QUEJA_MAX * 60
            self.assertEqual(s.avanzar(val, {"creeper": 0}, "tabla", "p", abiertos, t=t), {"creeper": f"sembrar {o[1]}"})

    def test_arranca_para_todos_cuando_la_primera_falla_de_cada_uno_esta_aplicada(self):
        sec = {"activa": True, "preparando": True, "comenzada": 0, "ordenes": {"creeper": ["sg-nlb"], "enderman": ["dns-play"]}}
        val = validador({"sg-nlb": {"estado": "rota", "vista_rota": True}})
        val.estado["equipos"]["enderman"] = {"fallas": {"dns-play": {"estado": "oculta"}}}
        val.equipos = {"creeper": None, "enderman": None}
        pos = {"creeper": 0, "enderman": 1}
        self.assertFalse(s.listos(sec, val, pos))  # la de enderman todavía se está aplicando
        val.estado["equipos"]["enderman"]["fallas"]["dns-play"].update(estado="rota", vista_rota=True)
        self.assertTrue(s.listos(sec, val, pos))
        dynamo = mock.MagicMock()
        with mock.patch.dict(sys.modules, boto3=mock.MagicMock(client=lambda servicio: dynamo)):
            s.arrancar(sec, val, pos, "tabla", t=5000)
        self.assertEqual((sec["preparando"], sec["inicio"]), (False, 5000))
        # La caída de los dos arranca en el mismo momento.
        self.assertEqual(val.estado["equipos"]["creeper"]["fallas"]["sg-nlb"]["visible_desde"], 5000)
        self.assertEqual(val.estado["equipos"]["enderman"]["fallas"]["dns-play"]["visible_desde"], 5000)
        dynamo.update_item.assert_called_once()

    def test_detenida_no_hace_nada(self):
        with mock.patch.object(s, "leer", return_value={"activa": False}):
            self.assertEqual(s.avanzar(validador({}), {}, "tabla", "p"), {})


if __name__ == "__main__":
    unittest.main()
