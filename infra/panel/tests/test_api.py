"""Pruebas de lambda/api.py sin AWS: boto3 simulado (clientes en memoria). make probar las corre.

    python3 -I infra/panel/tests/test_api.py
"""
import hashlib
import hmac
import json
import os
import shutil
import sys
import tempfile
import time
import types
import unittest
from pathlib import Path

PANEL = Path(__file__).resolve().parent.parent
INFRA = PANEL.parent
CATALOGO = [{"id": "sg-nlb", "clave": "sg_nlb_origen", "valor": "192.0.2.10/32", "descripcion": "SG", "variantes": []},
            {"id": "http-mapa", "clave": "http_mapa_puerto", "valor": 8101, "descripcion": "Mapa", "variantes": ["8101", "8110"]}]
PROYECTO = "mcnet-fallas"
ID1 = f"{PROYECTO}:00000000-0000-0000-0000-000000000001"


class NoSuchKey(Exception):
    pass


class NoExiste(Exception):
    pass


class PedidoInvalido(Exception):
    pass


class ErrorCliente(Exception):
    def __init__(self, codigo):
        super().__init__(codigo)
        self.response = {"Error": {"Code": codigo}}


class Falso:
    """Un cliente de boto3: cada operación devuelve lo que diga la prueba y anota la llamada."""

    def __init__(self, respuestas):
        self.respuestas, self.llamadas = respuestas, []
        self.exceptions = types.SimpleNamespace(NoSuchKey=NoSuchKey, ResourceNotFoundException=NoExiste,
                                                InvalidRequestException=PedidoInvalido, ClientError=ErrorCliente)

    def __getattr__(self, operacion):
        def llamar(**params):
            self.llamadas.append((operacion, params))
            r = self.respuestas.get(operacion, {})
            return r(**params) if callable(r) else r
        return llamar

    def ops(self, operacion):
        return [p for op, p in self.llamadas if op == operacion]


class PruebaApi(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dir = tempfile.mkdtemp()
        shutil.copy(PANEL / "lambda" / "api.py", cls.dir)
        shutil.copy(INFRA / "validador" / "validador.py", cls.dir)
        shutil.copy(INFRA / "validador" / "cliente.py", cls.dir)
        shutil.copy(INFRA / "validador" / "secuencia.py", cls.dir)
        for f in ("mcping.py", "bedrockping.py"):
            shutil.copy(INFRA / "local" / "pruebas" / f, cls.dir)
        Path(cls.dir, "catalogo.json").write_text(json.dumps(CATALOGO))
        os.environ.update(TABLA_ESTADO="tabla", BUCKET_ESTADO="estado", PROYECTO_CODEBUILD=PROYECTO, DOMINIO="minecraft.ejemplo.com", ZONA_ID="Z1",
                          GRUPO_LOGS="/aws/codebuild/mcnet-fallas", PROGRAMA_VALIDADOR="mcnet-panel-validador",
                          CLAVE_CANAL="arn:aws:kms:sa-east-1:111111111111:key/canal")
        os.environ.pop("EQUIPOS", None)
        cls.clientes = {}
        sys.modules["boto3"] = types.SimpleNamespace(client=lambda servicio, region_name=None: cls.clientes[servicio])
        sys.path.insert(0, cls.dir)
        import api
        cls.api = api
        # Sin red: los pings y los pedidos HTTP del detalle, simulados.
        api.mcping.ping = lambda host, puerto, timeout=2: (12.0, {"version": {"name": "Velocity"}, "players": {"online": 1, "max": 100}})
        api.bedrockping.ping = cls.ping_bedrock
        api.http = lambda url, esperado=(200,): "HTTP 200"
        api.resolver = lambda nombre: "203.0.113.5"

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.dir)

    def setUp(self):
        self.api._clientes.clear()
        self.api._firmas.clear()
        self.lista = "creeper\nenderman\nzombie  # baja\n"
        estado = {"ultimo": 100, "equipos": {"creeper": {"fallas": {"http-mapa": {"estado": "resuelta", "resuelta_en": 90, "eventos": [[90, "resuelta"]]},
                                                               "sg-nlb": {"estado": "rota"}}},
                                            "enderman": {"fallas": {"http-mapa": {"estado": "atajo", "resuelta_en": 80, "eventos": [[80, "atajo"]]}}},
                                            "zombie": {"fallas": {"http-mapa": {"estado": "resuelta"}}}}}
        self.estado_validador = estado
        self.secuencia = None
        self.penalidades = None
        self.validador = None
        self.registro_creeper = {"sg_nlb_origen": "192.0.2.10/32"}
        self.canales = {"creeper": {"mensajes": [{"id": "1-a", "ts": 100, "de": "cliente", "tipo": "queja", "sintoma": "nadie_entra", "texto": "No entra nadie"},
                                              {"id": "2-b", "ts": 110, "de": "cliente", "tipo": "manual", "texto": "El minijuego no levanta", "enviado_por": "org@ejemplo.com"}],
                                 "seguimiento": {"ultimo": 120, "sintomas": {"nadie_entra": {"abierto": True, "desde": 100, "insistencias": 1},
                                                                             "cortes": {"abierto": False}}}}}
        self.clientes.update(
            dynamodb=Falso({"get_item": self.item, "batch_get_item": self.items, "update_item": self.agregar}),
            s3=Falso({"get_object": self.objeto, "put_object": self.guardar}),
            codebuild=Falso({"list_builds_for_project": {"ids": [ID1]},
                             "batch_get_builds": {"builds": [{"id": ID1, "buildStatus": "IN_PROGRESS", "startTime": "2026-10-16T12:00:00",
                                                               "environment": {"environmentVariables": [{"name": "EQUIPO", "value": "enderman"},
                                                                                                        {"name": "ACCION", "value": "desplegar"}]},
                                                               "logs": {"streamName": "s1"}}]},
                             "start_build": lambda **p: {"build": {"id": f"{PROYECTO}:nuevo-{p['environmentVariablesOverride'][1]['value']}"}}}),
            logs=Falso({"get_log_events": {"events": [{"message": "línea 1\n"}, {"message": "línea 2\n"}]}}),
            scheduler=Falso({"get_schedule": {"State": "DISABLED", "ScheduleExpression": "rate(1 minute)", "FlexibleTimeWindow": {"Mode": "OFF"},
                                              "Target": {"Arn": "arn:lambda", "RoleArn": "arn:rol"}, "Arn": "arn:schedule", "Name": "x"}}),
            eks=Falso({"describe_cluster": self.cluster}),
            secretsmanager=Falso({"get_secret_value": self.secreto}),
            kms=Falso({"generate_mac": lambda KeyId, Message, MacAlgorithm: {"Mac": hmac.new(b"k" * 32, Message, hashlib.sha256).digest()}}),
            elbv2=Falso({"describe_load_balancers": lambda Names: {"LoadBalancers": [{"DNSName": f"{Names[0]}.elb.ejemplo", "State": {"Code": "active"}}]}}),
            rds=Falso({"describe_db_instances": {"DBInstances": [{"Endpoint": {"Address": "db.ejemplo", "Port": 3306}, "DBInstanceStatus": "available"}]}}),
            elasticache=Falso({"describe_serverless_caches": {"ServerlessCaches": [{"Endpoint": {"Address": "valkey.ejemplo", "Port": 6379}, "Status": "available"}]}}),
            route53=Falso({"list_resource_record_sets": {"ResourceRecordSets": [
                {"Name": "play.creeper.minecraft.ejemplo.com.", "Type": "A", "AliasTarget": {"DNSName": "mc-creeper-juego.elb.ejemplo."}},
                {"Name": "_minecraft._tcp.creeper.minecraft.ejemplo.com.", "Type": "SRV", "ResourceRecords": [{"Value": "0 5 25565 play.creeper.minecraft.ejemplo.com"}]},
                {"Name": "play.enderman.minecraft.ejemplo.com.", "Type": "A", "AliasTarget": {"DNSName": "otro."}}], "IsTruncated": False}}),
        )

    def item(self, TableName, Key, **_):
        pk = Key["pk"]["S"]
        if pk == "estado":
            return {"Item": {"datos": {"S": json.dumps(self.estado_validador)}}}
        if pk == "secuencia":
            return {"Item": {"datos": {"S": json.dumps(self.secuencia)}}} if self.secuencia else {}
        if pk == "penalidades":
            return {"Item": {"datos": {"S": json.dumps(self.penalidades)}}} if self.penalidades else {}
        if pk == "validador":  # el aviso del validador: un dict, o una función que da el siguiente
            aviso = self.validador() if callable(self.validador) else self.validador
            return {"Item": {"datos": {"S": json.dumps(aviso)}}} if aviso else {}
        canal = self.canales.get(pk.split("#", 1)[1])
        if not canal:
            return {}
        return {"Item": {"pk": {"S": pk}, "mensajes": {"L": [{"S": json.dumps(m)} for m in canal["mensajes"]]},
                         "seguimiento": {"S": json.dumps(canal["seguimiento"])}}}

    def items(self, RequestItems):
        return {"Responses": {t: [self.item(t, k)["Item"] for k in v["Keys"] if self.item(t, k)] for t, v in RequestItems.items()}}

    def agregar(self, TableName, Key, UpdateExpression, ExpressionAttributeValues):
        if Key["pk"]["S"] == "secuencia":
            self.secuencia = json.loads(ExpressionAttributeValues[":d"]["S"])
            return {}
        if Key["pk"]["S"] == "penalidades":
            self.penalidades = json.loads(ExpressionAttributeValues[":d"]["S"])
            return {}
        canal = self.canales.setdefault(Key["pk"]["S"].split("#", 1)[1], {"mensajes": [], "seguimiento": {}})
        canal["mensajes"] += [json.loads(x["S"]) for x in ExpressionAttributeValues[":m"]["L"]]
        return {}

    def objeto(self, Bucket, Key):
        cuerpo = {"fallas/creeper.tfvars.json": json.dumps({"fallas": self.registro_creeper}) if self.registro_creeper else None,
                  "equipos.txt": self.lista}.get(Key)
        if cuerpo is None:
            raise NoSuchKey()
        return {"Body": types.SimpleNamespace(read=lambda: cuerpo.encode()), "ETag": '"etag-1"'}

    def guardar(self, Bucket, Key, Body, ContentType, **condicion):
        if condicion.get("IfMatch") not in (None, '"etag-1"'):
            raise ErrorCliente("PreconditionFailed")
        self.lista = Body.decode()
        return {}

    @staticmethod
    def cluster(name):
        if name == "mc-creeper":
            return {"cluster": {"status": "ACTIVE"}}
        raise NoExiste()

    @staticmethod
    def secreto(SecretId):
        if SecretId == "mcnet/creeper/consola":
            return {"SecretString": json.dumps({"usuario": "mc-creeper-equipo", "contrasena": "x" * 24, "consola": "https://consola"})}
        if SecretId == "mcnet/creeper/grafana":
            return {"SecretString": json.dumps({"usuario": "admin", "contrasena": "g" * 32, "url": "https://grafana.creeper.minecraft.ejemplo.com"})}
        raise NoExiste()

    @staticmethod
    def ping_bedrock(host, puerto, espera=2):
        if host.startswith("play."):
            raise TimeoutError("timed out")
        return 20.0, ["MCPE", "Red Minecraft", "800", "1.26.51", "0", "100"]

    def pedir(self, ruta, cuerpo=None, **extra):
        evento = {"routeKey": ruta, "body": json.dumps(cuerpo) if cuerpo is not None else None,
                  "requestContext": {"authorizer": {"jwt": {"claims": {"email": "org@ejemplo.com"}}}}, **extra}
        r = self.api.handler(evento, None)
        return r["statusCode"], json.loads(r["body"])

    def test_tablero_sin_nombres_de_fallas_ni_equipos_dados_de_baja(self):
        codigo, cuerpo = self.pedir("GET /api/tablero")
        self.assertEqual(codigo, 200)
        self.assertEqual([e["nombre"] for e in cuerpo["equipos"]], ["creeper", "enderman"])
        self.assertEqual(cuerpo["equipos"][0], {"nombre": "creeper", "logros": 1, "total": 2, "puntos": 100, "ultimo_logro": 90,
                                                "caido": False, "caida_s": 0, "penalidad_usd": 0})
        self.assertEqual(cuerpo["eventos"], [{"equipo": "creeper", "tipo": "resuelta", "ts": 90, "puntos": 100},
                                             {"equipo": "enderman", "tipo": "atajo", "ts": 80, "puntos": 50}])  # http-mapa vale 100: el atajo, la mitad
        self.assertNotIn("http-mapa", json.dumps(cuerpo))
        self.assertNotIn("zombie", json.dumps(cuerpo))  # dado de baja
        self.assertIsNone(cuerpo["inicio"])  # sin "Comenzar el juego", el reloj del panel de costo no corre
        self.secuencia = {"activa": True, "inicio": 1000.0}
        self.assertEqual(self.pedir("GET /api/tablero")[1]["inicio"], 1000.0)

    def test_caida_para_el_panel_de_costo(self):
        caida = self.api.validador.caida
        rota = {"estado": "rota", "visible_desde": 1000}
        resuelta = {"estado": "resuelta", "visible_desde": 1000, "eventos": [[1300, "resuelta"]]}
        verificando = {"estado": "verificando", "visible_desde": 1000, "verificando_desde": 1200}
        regresion = {"estado": "regresion", "visible_desde": 1000, "eventos": [[1300, "resuelta"], [1500, "regresion"]]}
        oculta = {"estado": "oculta"}
        self.assertEqual(caida({"fallas": {"a": rota}}, 1600), (True, 600))
        self.assertEqual(caida({"fallas": {"a": resuelta}}, 1600), (False, 300))  # se frena al darla por resuelta
        self.assertEqual(caida({"fallas": {"a": verificando}}, 1600), (True, 600))  # verificando: sigue sumando hasta resolverse
        self.assertEqual(caida({"fallas": {"a": regresion}}, 1600), (True, 300 + 100))
        self.assertEqual(caida({"fallas": {"a": oculta, "b": rota}}, 1600), (True, 600))  # la oculta todavía no llegó
        self.assertEqual(caida({"fallas": {}}, 1600), (False, 0))

    def test_tablero_muestra_equipos_sin_datos_del_validador(self):
        self.lista = "creeper\nenderman\nskeleton\n"
        cuerpo = self.pedir("GET /api/tablero")[1]
        self.assertEqual(sorted(e["nombre"] for e in cuerpo["equipos"]), ["creeper", "enderman", "skeleton"])
        self.assertEqual(cuerpo["problemas"], len(self.api.secuencia.JUEGO))  # la barra de vida, aunque no haya nada sembrado

    def test_estado_con_lista_clusteres_y_direcciones(self):
        codigo, cuerpo = self.pedir("GET /api/estado")
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["equipos"], ["creeper", "enderman"])
        self.assertEqual([(e["nombre"], e["posicion"], e["activo"], e["cluster"], e["en_curso"]) for e in cuerpo["lista"]],
                         [("creeper", 0, True, "ACTIVE", None), ("enderman", 1, True, None, "desplegar"), ("zombie", 2, False, None, None)])
        self.assertEqual(cuerpo["lista"][0]["direcciones"]["java"], "creeper.minecraft.ejemplo.com")
        self.assertEqual(cuerpo["registros"], {"creeper": {"sg_nlb_origen": "192.0.2.10/32"}, "enderman": {}})
        self.assertEqual(cuerpo["estado"]["equipos"]["creeper"]["fallas"]["http-mapa"]["puntos"], 100)

    def test_alta_al_final_y_reactivar_en_su_lugar(self):
        self.assertEqual(self.pedir("POST /api/equipos", {"nombre": "skeleton"}), (200, {"equipos": ["creeper", "enderman", "skeleton"], "reactivado": False}))
        self.assertEqual(self.lista, "creeper\nenderman\nzombie  # baja\nskeleton\n")
        self.assertEqual(self.pedir("POST /api/equipos", {"nombre": "zombie"})[1]["reactivado"], True)
        self.assertEqual(self.lista, "creeper\nenderman\nzombie\nskeleton\n")
        self.assertEqual(self.clientes["s3"].ops("put_object")[0]["IfMatch"], '"etag-1"')

    def test_alta_rechaza_nombres_y_repetidos(self):
        for nombre in ("Rojo", "a", "con espacio", "panel", "todos", 5, "x" * 30):
            self.assertEqual(self.pedir("POST /api/equipos", {"nombre": nombre})[0], 400, nombre)
        self.assertEqual(self.pedir("POST /api/equipos", {"nombre": "creeper"})[0], 409)
        self.assertEqual(self.clientes["s3"].ops("put_object"), [])

    def test_baja_solo_sin_cluster(self):
        self.assertEqual(self.pedir("POST /api/equipos", {"nombre": "creeper", "activo": False})[0], 409)  # tiene clúster
        self.assertEqual(self.pedir("POST /api/equipos", {"nombre": "enderman", "activo": False}), (200, {"equipos": ["creeper"], "reactivado": False}))
        self.assertEqual(self.lista, "creeper\nenderman  # baja\nzombie  # baja\n")
        self.assertEqual(self.pedir("POST /api/equipos", {"nombre": "otro", "activo": False})[0], 404)

    def test_credenciales(self):
        codigo, cuerpo = self.pedir("GET /api/equipos/{equipo}/credenciales", pathParameters={"equipo": "creeper"})
        self.assertEqual((codigo, cuerpo["usuario"], len(cuerpo["contrasena"])), (200, "mc-creeper-equipo", 24))
        self.assertEqual(self.pedir("GET /api/equipos/{equipo}/credenciales", pathParameters={"equipo": "enderman"})[0], 404)
        self.assertEqual(self.pedir("GET /api/equipos/{equipo}/credenciales", pathParameters={"equipo": "zombie"})[0], 404)

    def test_grafana(self):
        codigo, cuerpo = self.pedir("GET /api/equipos/{equipo}/grafana", pathParameters={"equipo": "creeper"})
        self.assertEqual((codigo, cuerpo["usuario"], len(cuerpo["contrasena"]), cuerpo["url"]), (200, "admin", 32, "https://grafana.creeper.minecraft.ejemplo.com"))
        self.assertEqual(self.pedir("GET /api/equipos/{equipo}/grafana", pathParameters={"equipo": "enderman"})[0], 404)

    def test_info_de_un_equipo_desplegado(self):
        codigo, c = self.pedir("GET /api/equipos/{equipo}/info", pathParameters={"equipo": "creeper"})
        self.assertEqual(codigo, 200)
        self.assertEqual(c["jugar"], {"java": "creeper.minecraft.ejemplo.com", "java_directo": "play.creeper.minecraft.ejemplo.com:25565",
                                      "bedrock": "play.creeper.minecraft.ejemplo.com (puerto 19132)", "nlb": "mc-creeper-juego.elb.ejemplo"})
        self.assertEqual((c["web"]["mapa"], c["web"]["grafana"]), ("https://mapa.creeper.minecraft.ejemplo.com", "https://grafana.creeper.minecraft.ejemplo.com"))
        self.assertTrue(c["web"]["plan"].startswith("kubectl"))  # sin registro plan.: por port-forward
        self.assertEqual([(r["nombre"], r["tipo"]) for r in c["dns"]],
                         [("play.creeper.minecraft.ejemplo.com", "A"), ("_minecraft._tcp.creeper.minecraft.ejemplo.com", "SRV")])
        self.assertEqual(c["servicios"]["mariadb"]["endpoint"], "db.ejemplo:3306")
        estado = {x["chequeo"]: x["ok"] for x in c["chequeos"]}
        self.assertEqual(estado["Java por el NLB"], True)
        self.assertEqual(estado["Bedrock por play.creeper.minecraft.ejemplo.com"], False)  # un chequeo que falla no corta los demás
        self.assertEqual(len(c["chequeos"]), 7)
        self.assertIn("--kubeconfig ~/.kube/mc-creeper", c["kubeconfig"])
        self.assertEqual(self.pedir("GET /api/equipos/{equipo}/info", pathParameters={"equipo": "enderman"})[0], 404)  # sin clúster

    def test_acciones_valida_el_pedido(self):
        for cuerpo in ({"accion": "borrar", "falla": "http-mapa", "equipos": ["creeper"]}, {"accion": "romper", "falla": "zz", "equipos": ["creeper"]},
                       {"accion": "romper", "falla": "http-mapa", "equipos": ["otro"]}, {"accion": "romper", "falla": "http-mapa", "equipos": ["zombie"]},
                       {"accion": "romper", "falla": "http-mapa", "equipos": ["creeper"], "valor": "a b;rm"},
                       {"accion": "reparar", "falla": "http-mapa", "equipos": ["creeper"], "valor": "x"}, {"accion": "romper", "falla": "todo", "equipos": ["creeper"]},
                       {"accion": "desplegar", "falla": "http-mapa", "equipos": ["creeper"]}):
            self.assertEqual(self.pedir("POST /api/acciones", cuerpo)[0], 400, cuerpo)
        self.assertEqual(self.clientes["codebuild"].ops("start_build"), [])

    def test_romper_un_trabajo_por_equipo_libre(self):
        codigo, cuerpo = self.pedir("POST /api/acciones", {"accion": "romper", "falla": "http-mapa", "equipos": ["todos"], "valor": "8110"})
        self.assertEqual(codigo, 200)
        self.assertEqual(cuerpo["resultado"], [{"equipo": "creeper", "iniciado": True, "trabajo": f"{PROYECTO}:nuevo-creeper"},
                                               {"equipo": "enderman", "iniciado": False, "motivo": "ya tiene un trabajo en curso"}])
        inicio = self.clientes["codebuild"].ops("start_build")
        self.assertEqual(len(inicio), 1)
        variables = {v["name"]: v["value"] for v in inicio[0]["environmentVariablesOverride"]}
        self.assertEqual(variables, {"ACCION": "romper", "EQUIPO": "creeper", "FALLA": "http-mapa", "VALOR": "8110", "SOLICITANTE": "org@ejemplo.com"})
        self.assertEqual(inicio[0]["timeoutInMinutesOverride"], 30)

    def test_acciones_de_equipo(self):
        for accion, minutos in (("desplegar", 60), ("verificar", 20), ("credenciales", 15), ("destruir", 60)):
            self.clientes["codebuild"].llamadas.clear()
            codigo, cuerpo = self.pedir("POST /api/acciones", {"accion": accion, "equipos": ["creeper"]})
            self.assertEqual((codigo, cuerpo["resultado"][0]["iniciado"]), (200, True), accion)
            p = self.clientes["codebuild"].ops("start_build")[0]
            self.assertEqual((p["timeoutInMinutesOverride"], {v["name"]: v["value"] for v in p["environmentVariablesOverride"]}["FALLA"]), (minutos, ""))

    def test_reparar_todo(self):
        codigo, cuerpo = self.pedir("POST /api/acciones", {"accion": "reparar", "falla": "todo", "equipos": ["creeper"]})
        self.assertEqual((codigo, cuerpo["resultado"][0]["iniciado"]), (200, True))

    def test_trabajo_con_registro(self):
        codigo, cuerpo = self.pedir("GET /api/trabajos/{id}", pathParameters={"id": ID1})
        self.assertEqual((codigo, cuerpo["registro"]), (200, ["línea 1", "línea 2"]))
        self.assertEqual(self.pedir("GET /api/trabajos/{id}", pathParameters={"id": "otro:../x"})[0], 400)

    def test_prender_validador_repite_la_programacion(self):
        codigo, cuerpo = self.pedir("POST /api/validador", {"activo": True})
        self.assertEqual((codigo, cuerpo), (200, {"activo": True}))
        params = self.clientes["scheduler"].ops("update_schedule")[-1]
        self.assertEqual((params["State"], params["ScheduleExpression"], params["Target"]["Arn"]), ("ENABLED", "rate(1 minute)", "arn:lambda"))
        self.assertNotIn("Arn", params)
        self.assertEqual(self.pedir("POST /api/validador", {"activo": "si"})[0], 400)

    def test_comenzar_el_juego_desde_cero(self):
        # Con puntos de los ensayos, no: la secuencia saltearía lo que figura resuelto.
        codigo, cuerpo = self.pedir("POST /api/secuencia", {"activa": True})
        self.assertEqual(codigo, 409)
        self.assertIn("reiniciar el estado", cuerpo["error"])
        # Con fallas del juego sembradas, tampoco: quedarían activas a la vez que la primera.
        self.estado_validador = {"equipos": {}}
        codigo, cuerpo = self.pedir("POST /api/secuencia", {"activa": True})
        self.assertEqual((codigo, cuerpo["error"]), (409, "Reparar antes las fallas sembradas: creeper: sg-nlb"))
        self.registro_creeper = None
        # Con un trabajo en curso (enderman despliega), tampoco: la primera falla chocaría con él.
        codigo, cuerpo = self.pedir("POST /api/secuencia", {"activa": True})
        self.assertEqual((codigo, cuerpo["error"]), (409, "Esperar a que terminen los trabajos en curso de enderman"))
        self.clientes["codebuild"].respuestas["batch_get_builds"]["builds"][0]["buildStatus"] = "SUCCEEDED"
        # Con el validador apagado pero terminando un ciclo, tampoco: podría escribir el estado viejo.
        self.validador = {"ciclo": time.time() - 5}
        codigo, cuerpo = self.pedir("POST /api/secuencia", {"activa": True})
        self.assertEqual(codigo, 409)
        self.assertIn("esperar", cuerpo["error"])
        self.validador = {"ciclo": time.time() - 20, "detenido": time.time() - 10}
        self.validador = None
        codigo, cuerpo = self.pedir("POST /api/secuencia", {"activa": True})
        self.assertEqual((codigo, cuerpo["activa"], cuerpo["quien"]), (200, True, "org@ejemplo.com"))
        self.assertEqual(self.clientes["scheduler"].ops("update_schedule")[-1]["State"], "ENABLED")
        sec = self.pedir("GET /api/estado")[1]["secuencia"]
        self.assertTrue(sec["activa"])
        # Cada equipo con su orden sorteado y guardado; el primero en juego es el primero de su orden.
        self.assertEqual(set(self.secuencia["ordenes"]), {"creeper", "enderman"})  # zombie está dado de baja
        self.assertNotIn("ordenes", sec)
        for n in ("creeper", "enderman"):
            self.assertEqual(sec["equipos"][n]["orden"], self.secuencia["ordenes"][n])
            self.assertEqual(sec["equipos"][n]["actual"], sec["equipos"][n]["orden"][0])
        self.assertNotEqual(sec["equipos"]["creeper"]["actual"], sec["equipos"]["enderman"]["actual"])
        self.assertNotIn("zombie", sec["equipos"])
        # Detener conserva la hora de inicio y los órdenes.
        inicio, ordenes = self.secuencia["inicio"], self.secuencia["ordenes"]
        self.assertEqual(self.pedir("POST /api/secuencia", {"activa": False})[1]["inicio"], inicio)
        self.assertEqual(self.secuencia["ordenes"], ordenes)
        # Detenida: el reloj del panel de costo se frena en esa hora.
        detenida = self.secuencia["detenida"]
        self.assertIsNotNone(detenida)
        self.assertEqual(self.pedir("GET /api/tablero")[1]["detenida"], detenida)
        # Volver a comenzar reanuda: sin los controles de arranque (el validador ya tiene fallas del juego) y con lo mismo.
        self.estado_validador = {"equipos": {"creeper": {"fallas": {"sg-nlb": {"estado": "resuelta"}}}}}
        codigo, cuerpo = self.pedir("POST /api/secuencia", {"activa": True})
        self.assertEqual((codigo, cuerpo["activa"], cuerpo["inicio"]), (200, True, inicio))
        self.assertEqual(self.secuencia["ordenes"], ordenes)
        self.assertIsNone(self.secuencia["detenida"])
        self.assertFalse(self.pedir("GET /api/estado")[1]["secuencia"]["equipos"]["creeper"]["trabada"])

    def test_penalidad_suma_y_descuenta_50(self):
        self.assertEqual(self.pedir("POST /api/equipos/{equipo}/penalidad", {}, pathParameters={"equipo": "creeper"})[1]["penalidad_usd"], 50)
        self.assertEqual(self.pedir("POST /api/equipos/{equipo}/penalidad", {}, pathParameters={"equipo": "creeper"})[1]["penalidad_usd"], 100)
        self.assertEqual(self.pedir("POST /api/equipos/{equipo}/penalidad", {"quitar": True}, pathParameters={"equipo": "creeper"})[1]["penalidad_usd"], 50)
        tablero = self.pedir("GET /api/tablero")[1]
        self.assertEqual({e["nombre"]: e["penalidad_usd"] for e in tablero["equipos"]}, {"creeper": 50, "enderman": 0})
        self.assertEqual(self.pedir("POST /api/equipos/{equipo}/penalidad", {}, pathParameters={"equipo": "zombie"})[0], 404)  # de baja

    def test_reiniciar_todo(self):
        # Validador prendido y en un ciclo: lo apaga, espera a que avise que se detuvo y recién ahí borra.
        self.clientes["scheduler"].respuestas["get_schedule"] = dict(self.clientes["scheduler"].respuestas["get_schedule"], State="ENABLED")
        avisos = iter([{"ciclo": time.time() - 3}, {"ciclo": time.time() - 3}, {"detenido": time.time()}])
        self.validador = lambda: next(avisos, {"detenido": time.time()})
        esperas = []
        anterior, self.api.time.sleep = self.api.time.sleep, esperas.append
        try:
            codigo, cuerpo = self.pedir("POST /api/estado/reiniciar")
        finally:
            self.api.time.sleep = anterior
        self.assertEqual(codigo, 200)
        self.assertEqual(self.clientes["scheduler"].ops("update_schedule")[-1]["State"], "DISABLED")
        self.assertEqual((len(esperas), cuerpo["esperar_s"]), (2, 0))
        self.validador = None
        # Repara todo solo donde hay clúster (creeper) y no hay un trabajo en curso; zombie está dado de baja.
        self.assertEqual((cuerpo["reparando"], cuerpo["ocupados"]), (["creeper"], []))
        env = {v["name"]: v["value"] for v in self.clientes["codebuild"].ops("start_build")[0]["environmentVariablesOverride"]}
        self.assertEqual((env["ACCION"], env["EQUIPO"], env["FALLA"]), ("reparar", "creeper", "todo"))
        # El segundo pedido (pasado el ciclo) solo borra.
        self.clientes["scheduler"].respuestas["get_schedule"] = dict(self.clientes["scheduler"].respuestas["get_schedule"], State="DISABLED")
        codigo, cuerpo = self.pedir("POST /api/estado/reiniciar", {"reparar": False})
        self.assertEqual((codigo, cuerpo["reparando"], cuerpo["esperar_s"]), (200, [], 0))
        self.assertEqual(len(self.clientes["codebuild"].ops("start_build")), 1)

    def firma(self, equipo):
        return self.pedir("GET /api/equipos/{equipo}/canal", pathParameters={"equipo": equipo})[1]["firma"]

    def test_canal_de_la_organizacion(self):
        codigo, c = self.pedir("GET /api/equipos/{equipo}/canal", pathParameters={"equipo": "creeper"})
        self.assertEqual(codigo, 200)
        self.assertEqual([a["sintoma"] for a in c["abiertos"]], ["nadie_entra"])
        self.assertEqual(c["abiertos"][0]["titulo"], "No entra nadie (Java ni Bedrock)")
        self.assertEqual(c["mensajes"][1]["enviado_por"], "org@ejemplo.com")
        self.assertIn("mundo", c["manuales"])
        self.assertNotEqual(c["firma"], self.firma("enderman"))  # una firma por equipo
        self.assertEqual(self.pedir("GET /api/equipos/{equipo}/canal", pathParameters={"equipo": "zombie"})[0], 404)  # dado de baja

    def test_la_organizacion_escribe_como_el_cliente(self):
        codigo, c = self.pedir("POST /api/equipos/{equipo}/canal", {"texto": "  ¿Novedades?  "}, pathParameters={"equipo": "enderman"})
        self.assertEqual((codigo, c["mensaje"]["de"], c["mensaje"]["tipo"], c["mensaje"]["texto"]), (200, "cliente", "manual", "¿Novedades?"))
        self.assertEqual(self.canales["enderman"]["mensajes"][0]["enviado_por"], "org@ejemplo.com")
        self.assertEqual(self.pedir("POST /api/equipos/{equipo}/canal", {"texto": "   "}, pathParameters={"equipo": "enderman"})[0], 400)

    def test_canal_del_equipo_pide_su_firma(self):
        ruta = "GET /api/canal/{equipo}"
        sin = self.pedir(ruta, pathParameters={"equipo": "creeper"}, headers={})
        otra = self.pedir(ruta, pathParameters={"equipo": "creeper"}, headers={"authorization": f"Equipo {self.firma('enderman')}"})
        self.assertEqual((sin[0], otra[0]), (403, 403))
        codigo, c = self.pedir(ruta, pathParameters={"equipo": "creeper"}, headers={"authorization": f"Equipo {self.firma('creeper')}"})
        self.assertEqual(codigo, 200)
        self.assertEqual(c["mensajes"][1], {"id": "2-b", "ts": 110, "de": "cliente", "texto": "El minijuego no levanta"})  # sin quién ni síntoma
        self.assertNotIn("nadie_entra", json.dumps(c))

    def test_el_equipo_responde(self):
        cab = {"authorization": f"Equipo {self.firma('creeper')}"}
        self.canales["creeper"]["mensajes"].append({"id": "3-c", "ts": int(time.time()), "de": "cliente", "tipo": "cierre", "sintoma": "nadie_entra", "texto": "¿Qué pasó?"})
        codigo, c = self.pedir("POST /api/canal/{equipo}", {"texto": "Era el SG del NLB.\nYa está.", "autor": "Ana\x07"}, pathParameters={"equipo": "creeper"}, headers=cab)
        self.assertEqual((codigo, c["mensaje"]["de"], c["mensaje"]["autor"], c["mensaje"]["texto"]), (200, "equipo", "Ana", "Era el SG del NLB.\nYa está."))
        self.assertEqual(self.canales["creeper"]["mensajes"][-1]["tipo"], "respuesta")
        # Ya respondió, pero el pedido es reciente: puede completar lo que mandó.
        self.assertEqual(self.pedir("POST /api/canal/{equipo}", {"texto": "x" * 3000}, pathParameters={"equipo": "creeper"}, headers=cab)[1]["mensaje"]["texto"], "x" * 2000)
        self.assertEqual(self.pedir("POST /api/canal/{equipo}", {"texto": 5}, pathParameters={"equipo": "creeper"}, headers=cab)[0], 400)

    def test_sin_pedido_del_cliente_no_se_responde(self):
        cab = {"authorization": f"Equipo {self.firma('creeper')}"}
        # creeper tiene una queja y un mensaje de la organización sin marcar: ninguno pide explicación.
        self.assertFalse(self.pedir("GET /api/canal/{equipo}", pathParameters={"equipo": "creeper"}, headers=cab)[1]["puede_responder"])
        self.assertEqual(self.pedir("POST /api/canal/{equipo}", {"texto": "¿Qué servidor?"}, pathParameters={"equipo": "creeper"}, headers=cab)[0], 409)
        # Un pedido viejo ya respondido tampoco: pasó la ventana para completar.
        self.canales["creeper"]["mensajes"] += [{"id": "3-c", "ts": 200, "de": "cliente", "tipo": "cierre", "texto": "¿Qué pasó?"},
                                             {"id": "4-d", "ts": 210, "de": "equipo", "tipo": "respuesta", "texto": "Era el SG."}]
        self.assertEqual(self.pedir("POST /api/canal/{equipo}", {"texto": "Algo más"}, pathParameters={"equipo": "creeper"}, headers=cab)[0], 409)

    def test_la_queja_siguiente_cierra_la_ventana_para_completar(self):
        pedido = [{"ts": 100, "de": "cliente", "tipo": "cierre"}, {"ts": 110, "de": "equipo", "tipo": "respuesta"}]
        self.assertTrue(self.api.puede_responder(pedido, t=200))  # ya respondió: puede completar
        # Llega la queja del problema siguiente (con la secuencia, apenas responden): no se escribe hasta el próximo pedido.
        self.assertFalse(self.api.puede_responder(pedido + [{"ts": 120, "de": "cliente", "tipo": "queja"}], t=200))
        self.assertTrue(self.api.puede_responder(pedido + [{"ts": 120, "de": "cliente", "tipo": "queja"},
                                                           {"ts": 150, "de": "cliente", "tipo": "cierre"}], t=200))

    def test_la_organizacion_pide_explicacion(self):
        codigo, c = self.pedir("POST /api/equipos/{equipo}/canal", {"texto": "¿Nos mandan un resumen?", "pide_respuesta": True}, pathParameters={"equipo": "enderman"})
        self.assertEqual((codigo, c["mensaje"]["pide_respuesta"]), (200, True))
        cab = {"authorization": f"Equipo {self.firma('enderman')}"}
        self.assertTrue(self.pedir("GET /api/canal/{equipo}", pathParameters={"equipo": "enderman"}, headers=cab)[1]["puede_responder"])
        self.assertEqual(self.pedir("POST /api/canal/{equipo}", {"texto": "Fue el SG."}, pathParameters={"equipo": "enderman"}, headers=cab)[0], 200)
        # Sin la marca (o con otro valor) no habilita nada.
        self.assertNotIn("pide_respuesta", self.pedir("POST /api/equipos/{equipo}/canal", {"texto": "B3", "pide_respuesta": "si"}, pathParameters={"equipo": "enderman"})[1]["mensaje"])

    def test_estado_resume_los_canales(self):
        canales = self.pedir("GET /api/estado")[1]["canales"]
        self.assertEqual(canales["creeper"], {"abiertos": ["No entra nadie (Java ni Bedrock)"], "del_cliente": 2, "del_equipo": 0,
                                           "ultimo_cliente": 110, "ultima_respuesta": None, "pedido_pendiente": False})
        self.assertEqual(canales["enderman"]["del_cliente"], 0)

    def test_reiniciar_borra_los_canales(self):
        self.pedir("POST /api/estado/reiniciar")
        borrados = [p["Key"]["pk"]["S"] for p in self.clientes["dynamodb"].ops("delete_item")]
        self.assertEqual(borrados, ["estado", "secuencia", "penalidades", "cliente#creeper", "cliente#enderman", "cliente#zombie"])

    def test_ruta_desconocida(self):
        self.assertEqual(self.pedir("DELETE /api/todo")[0], 404)


if __name__ == "__main__":
    unittest.main(verbosity=1)
