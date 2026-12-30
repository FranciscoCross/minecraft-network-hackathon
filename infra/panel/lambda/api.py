"""API del panel de la hackatón (API Gateway HTTP, payload 2.0). Públicos: GET /api/tablero y el canal de cada equipo
(con su enlace firmado); el resto pide el token de Cognito.

    GET  /api/tablero                        puntos y logros por equipo activo, sin decir cuáles (proyector)
    GET  /api/estado                         equipos (lista, clúster, direcciones), catálogo, fallas sembradas, validador y trabajos
    POST /api/equipos                        {"nombre": "<equipo>"}: alta al final de la lista, o reactiva uno dado de baja;
                                             {"nombre", "activo": false}: baja de uno sin desplegar (si no, destruir)
    GET  /api/equipos/{equipo}/credenciales  usuario y contraseña de consola del equipo (Secrets Manager)
    GET  /api/equipos/{equipo}/grafana       usuario y contraseña del admin de Grafana del equipo (Secrets Manager)
    GET  /api/equipos/{equipo}/info          direcciones (DNS, balanceadores), endpoints, kubeconfig y chequeos en vivo:
                                             Java y Bedrock por el nombre y por el NLB, mapa, Grafana y DNS
    POST /api/acciones                       {"accion", "equipos": [...]|["todos"], "falla"?, "valor"?}:
                                               romper | reparar (con falla; "todo" para reparar), o
                                               desplegar | verificar | credenciales | destruir
    GET  /api/trabajos/{id}                  estado y registro de un trabajo de CodeBuild
    POST /api/validador                      {"activo": true|false}: prende o apaga el validador (EventBridge Scheduler)
    POST /api/estado/reiniciar               {"reparar"?: false}: deja todo listo para comenzar: apaga el validador, repara
                                             todo (apply completo) en los equipos activos con clúster y borra el estado del
                                             validador, la secuencia, las penalizaciones y los canales del cliente
    POST /api/equipos/{equipo}/penalidad     {"quitar"?: true}: suma (o descuenta) US$ 50 a la pérdida del equipo en el
                                             panel de costo (por ejemplo, si se lo encuentra usando IA)
    POST /api/secuencia                      {"activa": true|false}: comienza el juego (prende el validador; la falla que
                                             sigue de cada equipo la siembra el validador: secuencia.py) o lo detiene
    GET  /api/equipos/{equipo}/canal         canal del cliente del equipo (mensajes, síntomas abiertos) y su enlace
    POST /api/equipos/{equipo}/canal         {"texto"}: la organización escribe como el cliente

Canal del cliente (validador/cliente.py), público con el enlace del equipo (cliente.html#<equipo>.<firma>; la firma va en
Authorization: "Equipo <firma>"):

    GET  /api/canal/{equipo}                 los mensajes del cliente y del equipo
    POST /api/canal/{equipo}                 {"texto", "autor"?}: el equipo responde (es el mensaje al cliente que lee el jurado)

Cada acción es un trabajo de CodeBuild con infra/panel/tarea.sh (romper y reparar: fallas.sh; el resto: make), uno por
equipo a la vez: la API no larga otro sobre un equipo que ya tiene uno en curso (Terraform toma el candado del estado).
La lista de equipos está en S3 (s3://<bucket del estado>/equipos.txt, la misma que lee la terminal: comun.sh).
"""
import base64
import hmac
import json
import os
import re
import socket
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import boto3

import bedrockping  # infra/local/pruebas: los mismos pings que verificar.sh
import cliente as simulado  # el cliente simulado: títulos de los síntomas y mensajes para escribir como el cliente
import mcping
import secuencia
import validador

TABLA = os.environ["TABLA_ESTADO"]
BUCKET = os.environ["BUCKET_ESTADO"]
PROYECTO = os.environ["PROYECTO_CODEBUILD"]
GRUPO_LOGS = os.environ["GRUPO_LOGS"]
PROGRAMA = os.environ["PROGRAMA_VALIDADOR"]
DOMINIO = os.environ.get("DOMINIO") or None
ZONA_ID = os.environ.get("ZONA_ID") or None
REGION = os.environ.get("AWS_REGION", "sa-east-1")
CATALOGO = json.loads((Path(__file__).parent / "catalogo.json").read_text())
FALLAS = {f["id"]: f for f in CATALOGO}
# Minutos máximos de cada trabajo: desplegar tarda ~25 y destruir ~15 (ver docs/03 y el ensayo del 15/10/2026).
MINUTOS = {"romper": 30, "reparar": 30, "desplegar": 60, "verificar": 20, "credenciales": 15, "destruir": 60}
VALOR_VALIDO = re.compile(r"^[A-Za-z0-9._/:-]{1,40}$")
NOMBRE_VALIDO = re.compile(r"^[a-z][a-z0-9-]{1,20}$")
ID_TRABAJO = re.compile(rf"^{re.escape(PROYECTO)}:[0-9a-f-]{{36}}$")
CLAVE_CANAL = os.environ.get("CLAVE_CANAL")
TEXTO_MAX, AUTOR_MAX = 2000, 40

_clientes = {}


def cliente(servicio, region=None):
    clave = (servicio, region)
    if clave not in _clientes:
        _clientes[clave] = boto3.client(servicio, region_name=region) if region else boto3.client(servicio)
    return _clientes[clave]


def respuesta(codigo, cuerpo):
    return {"statusCode": codigo, "headers": {"Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store"},
            "body": json.dumps(cuerpo, ensure_ascii=False, default=str)}


def quien(evento):
    claims = evento.get("requestContext", {}).get("authorizer", {}).get("jwt", {}).get("claims", {})
    return claims.get("email") or claims.get("cognito:username") or "?"


def leer_lista():
    """(texto, etag) de la lista de equipos en S3; ("", None) si todavía no existe."""
    s3 = cliente("s3", "us-east-1")
    try:
        obj = s3.get_object(Bucket=BUCKET, Key="equipos.txt")
        return obj["Body"].read().decode(), obj["ETag"]
    except s3.exceptions.NoSuchKey:
        return "", None


def lista():
    return validador.parsear_equipos(leer_lista()[0])


def activos():
    return [n for n, activo in lista() if activo]


def estado_validador():
    item = cliente("dynamodb").get_item(TableName=TABLA, Key={"pk": {"S": "estado"}}).get("Item")
    return json.loads(item["datos"]["S"]) if item else {"equipos": {}}


def registro(equipo):
    """Fallas sembradas según el registro de S3 (lo que escribió fallas.sh), con sus valores."""
    s3 = cliente("s3", "us-east-1")
    try:
        return json.loads(s3.get_object(Bucket=BUCKET, Key=f"fallas/{equipo}.tfvars.json")["Body"].read()).get("fallas", {})
    except s3.exceptions.NoSuchKey:
        return {}


def cluster(equipo):
    eks = cliente("eks")
    try:
        return eks.describe_cluster(name=f"mc-{equipo}")["cluster"]["status"]
    except eks.exceptions.ResourceNotFoundException:
        return None


def trabajos(cantidad=40):
    cb = cliente("codebuild")
    ids = cb.list_builds_for_project(projectName=PROYECTO, sortOrder="DESCENDING").get("ids", [])[:cantidad]
    if not ids:
        return []
    salida = []
    for b in cb.batch_get_builds(ids=ids)["builds"]:
        env = {v["name"]: v["value"] for v in b.get("environment", {}).get("environmentVariables", [])}
        salida.append({"id": b["id"], "estado": b["buildStatus"], "fase": b.get("currentPhase"),
                       "inicio": b.get("startTime"), "fin": b.get("endTime"),
                       "accion": env.get("ACCION"), "equipo": env.get("EQUIPO"), "falla": env.get("FALLA") or None,
                       "valor": env.get("VALOR") or None, "solicitante": env.get("SOLICITANTE")})
    return sorted(salida, key=lambda t: str(t["inicio"]), reverse=True)


def info_equipos(lst, trab):
    salida = []
    for pos, (nombre, activo) in enumerate(lst):
        ultimo = next((t for t in trab if t["equipo"] == nombre and t["accion"] in ("desplegar", "destruir")), None)
        salida.append({
            "nombre": nombre, "posicion": pos, "activo": activo, "cluster": cluster(nombre) if activo else None,
            "en_curso": next((t["accion"] for t in trab if t["equipo"] == nombre and t["estado"] == "IN_PROGRESS"), None),
            "ultimo": {"accion": ultimo["accion"], "estado": ultimo["estado"], "fin": ultimo["fin"]} if ultimo else None,
            "direcciones": {"java": f"{nombre}.{DOMINIO}", "bedrock": f"play.{nombre}.{DOMINIO} (19132)",
                            "mapa": f"https://mapa.{nombre}.{DOMINIO}", "grafana": f"https://grafana.{nombre}.{DOMINIO}"} if DOMINIO else None,
        })
    return salida


def tablero(_evento):
    """Lo público: puntos, logros y los últimos logros por equipo, sin decir qué fallas hay ni cuál resolvió cada uno."""
    estado = estado_validador()
    vigentes = activos()
    # Todos los equipos activos desde el arranque, aunque el validador todavía no los haya mirado (0 puntos).
    estado["equipos"] = {n: estado.get("equipos", {}).get(n, {"fallas": {}}) for n in vigentes}
    filas = validador.resumen(estado)
    eventos = []
    for n, datos in estado["equipos"].items():
        for f, d in datos.get("fallas", {}).items():
            for t, tipo in d.get("eventos", []):
                if tipo in ("resuelta", "atajo"):  # las regresiones no se anuncian
                    eventos.append({"equipo": n, "tipo": tipo, "ts": t, "puntos": validador.puntos(d, f) if d["estado"] == tipo else 0})
    eventos.sort(key=lambda e: e["ts"], reverse=True)
    # Para el panel de costo: si cada equipo está caído y cuánto lleva acumulado, sin decir qué falla.
    caidas = {n: validador.caida(d) for n, d in estado["equipos"].items()}
    penal = leer_penalidades()
    sec = leer_secuencia()
    # problemas: cuántas fallas tiene el evento (solo el número), para la barra de vida del panel de costo: las de la
    # secuencia. El total de cada equipo, en cambio, cuenta las que ya le sembraron.
    return respuesta(200, {"actualizado": estado.get("ultimo"), "verificacion_minutos": validador.VERIFICACION_S // 60,
                           "problemas": len(secuencia.JUEGO),
                           "inicio": sec.get("inicio"),  # "Comenzar el juego": el reloj del panel de costo
                           "detenida": sec.get("detenida"),  # "Detener el juego": el reloj se frena
                           "equipos_orden": vigentes,
                           "equipos": [{"nombre": n, "logros": l, "total": t, "puntos": p, "ultimo_logro": u or None,
                                        "caido": caidas[n][0], "caida_s": caidas[n][1], "penalidad_usd": penal.get(n, 0)}
                                       for n, l, t, p, u in filas],
                           "eventos": eventos[:12]})


def estado(_evento):
    est = estado_validador()
    for datos in est.get("equipos", {}).values():
        for f, d in datos.get("fallas", {}).items():
            d["puntos"] = validador.puntos(d, f)
    programa = cliente("scheduler").get_schedule(Name=PROGRAMA)
    lst, trab = lista(), trabajos()
    act = [n for n, a in lst if a]
    return respuesta(200, {
        "equipos": act,
        "lista": info_equipos(lst, trab),
        "catalogo": CATALOGO,
        "validador_catalogo": {k: {"nombre": v[0], "cadena": v[1], "puntos": v[2], "clave": v[4]} for k, v in validador.CATALOGO.items()},
        "registros": {eq: registro(eq) for eq in act},
        "estado": est,
        "validador": {"activo": programa["State"] == "ENABLED", "ultimo": est.get("ultimo"), "verificacion_minutos": validador.VERIFICACION_S // 60},
        "secuencia": info_secuencia(lst, est, trab),
        "trabajos": trab,
        "dominio": DOMINIO,
        "canales": resumen_canales(act),
        "tablero_penalidades": leer_penalidades(),
    })


def alta(evento):
    try:
        pedido = json.loads(evento.get("body") or "{}")
    except json.JSONDecodeError:
        pedido = {}
    nombre, activar = pedido.get("nombre"), pedido.get("activo", True)
    if not isinstance(nombre, str) or not NOMBRE_VALIDO.match(nombre) or nombre in ("panel", "todos"):
        return respuesta(400, {"error": "nombre: de 2 a 21 minúsculas, números o guiones, empezando por letra (no panel ni todos)"})
    if not isinstance(activar, bool):
        return respuesta(400, {"error": "activo: true o false"})
    texto, etag = leer_lista()
    lst = validador.parsear_equipos(texto)
    nombres = [n for n, _ in lst]
    if activar and nombre in nombres and dict(lst)[nombre]:
        return respuesta(409, {"error": f"{nombre} ya está en la lista"})
    if not activar:
        if not dict(lst).get(nombre):
            return respuesta(404, {"error": f"{nombre} no está activo en la lista"})
        if cluster(nombre) is not None:
            return respuesta(409, {"error": f"{nombre} tiene clúster: usar Destruir (lo borra y lo da de baja)"})
    # Mismo formato que comun.sh (cambiar_equipo): una baja conserva su lugar y se reactiva ahí.
    nueva = [(n, activar if n == nombre else a) for n, a in lst] if nombre in nombres else lst + [(nombre, True)]
    cuerpo = "".join(f"{n}\n" if a else f"{n}  # baja\n" for n, a in nueva)
    condicion = {"IfMatch": etag} if etag else {"IfNoneMatch": "*"}  # si otro la cambió en el medio, falla
    try:
        cliente("s3", "us-east-1").put_object(Bucket=BUCKET, Key="equipos.txt", Body=cuerpo.encode(), ContentType="text/plain", **condicion)
    except cliente("s3", "us-east-1").exceptions.ClientError as err:
        if err.response.get("Error", {}).get("Code") in ("PreconditionFailed", "ConditionalRequestConflict"):
            return respuesta(409, {"error": "La lista cambió mientras tanto: volver a intentar"})
        raise
    print({"alta" if activar else "baja": nombre, "quien": quien(evento)})
    return respuesta(200, {"equipos": [n for n, a in nueva if a], "reactivado": activar and nombre in nombres})


def credenciales(evento):
    r = secreto_equipo(evento, "consola", "contraseña de consola")
    if r["statusCode"] == 200:  # la interfaz espera "consola"
        cuerpo = json.loads(r["body"])
        cuerpo["consola"] = cuerpo.pop("url")
        r["body"] = json.dumps(cuerpo, ensure_ascii=False)
    return r


def secreto_equipo(evento, nombre_secreto, que):
    equipo = evento.get("pathParameters", {}).get("equipo", "")
    if equipo not in activos():
        return respuesta(404, {"error": "No existe ese equipo activo"})
    sm = cliente("secretsmanager")
    try:
        datos = json.loads(sm.get_secret_value(SecretId=f"mcnet/{equipo}/{nombre_secreto}")["SecretString"])
    except (sm.exceptions.ResourceNotFoundException, sm.exceptions.InvalidRequestException, KeyError, json.JSONDecodeError):
        return respuesta(404, {"error": f"Todavía no hay {que}: desplegar el equipo" + (" o usar Contraseña nueva" if nombre_secreto == "consola" else "")})
    print({nombre_secreto: equipo, "quien": quien(evento)})  # quién la miró, sin la contraseña
    return respuesta(200, {"usuario": datos.get("usuario"), "contrasena": datos.get("contrasena"),
                           "url": datos.get("consola") or datos.get("url")})


def grafana(evento):
    return secreto_equipo(evento, "grafana", "admin de Grafana")


def chequear(nombre, funcion):
    """(nombre, ok, detalle) de un chequeo en vivo, sin que un error corte el resto."""
    try:
        return {"chequeo": nombre, "ok": True, "detalle": funcion()}
    except Exception as err:
        return {"chequeo": nombre, "ok": False, "detalle": str(err)[:160] or type(err).__name__}


def java(host):
    ms, info = mcping.ping(host, 25565, timeout=3)
    jug = info.get("players", {})
    return f"{info.get('version', {}).get('name', '?')}, {jug.get('online', 0)}/{jug.get('max', 0)} jugadores, {ms:.0f} ms"


def bedrock(host):
    ms, campos = bedrockping.ping(host, 19132, espera=3)
    return f"{campos[3] if len(campos) > 3 else '?'}, {campos[4] if len(campos) > 4 else '?'}/{campos[5] if len(campos) > 5 else '?'} jugadores, {ms:.0f} ms"


def http(url, esperado=(200,)):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, method="GET"), timeout=5) as r:
            codigo = r.status
    except urllib.error.HTTPError as err:
        codigo = err.code
    if codigo not in esperado:
        raise RuntimeError(f"HTTP {codigo}")
    return f"HTTP {codigo}"


def resolver(nombre):
    return ", ".join(sorted({a[4][0] for a in socket.getaddrinfo(nombre, None, socket.AF_INET)}))


def balanceador(nombre):
    elb = cliente("elbv2")
    try:
        lb = elb.describe_load_balancers(Names=[nombre])["LoadBalancers"][0]
        return {"dns": lb["DNSName"], "estado": lb["State"]["Code"]}
    except elb.exceptions.LoadBalancerNotFoundException:
        return None


def registros_dns(equipo):
    """Registros de Route 53 bajo <equipo>.<dominio> (los crea equipo/dns.tf): nombre, tipo y valor."""
    if not (ZONA_ID and DOMINIO):
        return []
    sufijo = f"{equipo}.{DOMINIO}."
    salida, pag = [], {"HostedZoneId": ZONA_ID}
    while True:
        r = cliente("route53").list_resource_record_sets(**pag)
        for rr in r["ResourceRecordSets"]:
            if rr["Name"] == sufijo or rr["Name"].endswith("." + sufijo):
                valor = rr.get("AliasTarget", {}).get("DNSName") or ", ".join(x["Value"] for x in rr.get("ResourceRecords", []))
                salida.append({"nombre": rr["Name"].rstrip("."), "tipo": rr["Type"], "valor": valor.rstrip(".")})
        if not r.get("IsTruncated"):
            return salida
        pag = {"HostedZoneId": ZONA_ID, "StartRecordName": r["NextRecordName"], "StartRecordType": r["NextRecordType"]}


def info(evento):
    equipo = evento.get("pathParameters", {}).get("equipo", "")
    if equipo not in activos():
        return respuesta(404, {"error": "No existe ese equipo activo"})
    nombre = f"mc-{equipo}"
    estado_cluster = cluster(equipo)
    if estado_cluster is None:
        return respuesta(404, {"error": f"{equipo} no está desplegado"})
    nlb, alb = balanceador(f"{nombre}-juego"), balanceador(f"{nombre}-web")
    rds, cache = cliente("rds"), cliente("elasticache")
    try:
        db = rds.describe_db_instances(DBInstanceIdentifier=nombre)["DBInstances"][0]
        base = {"endpoint": f"{db['Endpoint']['Address']}:{db['Endpoint']['Port']}", "estado": db["DBInstanceStatus"]}
    except (rds.exceptions.DBInstanceNotFoundFault, KeyError):
        base = None
    try:
        c = cache.describe_serverless_caches(ServerlessCacheName=nombre)["ServerlessCaches"][0]
        valkey = {"endpoint": f"{c['Endpoint']['Address']}:{c['Endpoint']['Port']}", "estado": c["Status"]}
    except (cache.exceptions.ServerlessCacheNotFoundFault, KeyError, IndexError):
        valkey = None
    dns = registros_dns(equipo)
    play = f"play.{equipo}.{DOMINIO}" if DOMINIO else None
    mapa = f"https://mapa.{equipo}.{DOMINIO}" if DOMINIO else (f"http://{alb['dns']}" if alb else None)
    graf = f"https://grafana.{equipo}.{DOMINIO}" if DOMINIO else None
    plan = f"https://plan.{equipo}.{DOMINIO}" if any(r["nombre"] == f"plan.{equipo}.{DOMINIO}" for r in dns) else None

    pruebas = []
    if nlb:
        pruebas += [("Java por el NLB", lambda: java(nlb["dns"])), ("Bedrock por el NLB", lambda: bedrock(nlb["dns"]))]
    if play:
        pruebas += [(f"Java por {play}", lambda: java(play)), (f"Bedrock por {play}", lambda: bedrock(play)),
                    (f"DNS de {play}", lambda: resolver(play))]
    if mapa:
        # 502/503: el survival duerme (el despertador lo levanta cuando alguien entra) y el ALB no tiene destinos.
        pruebas.append(("Mapa web", lambda: http(mapa + "/", (200, 502, 503))))
    if graf:
        pruebas.append(("Grafana", lambda: http(graf + "/api/health")))
    with ThreadPoolExecutor(max_workers=8) as ex:
        chequeos = list(ex.map(lambda p: chequear(*p), pruebas))

    return respuesta(200, {
        "equipo": equipo,
        "cluster": {"nombre": nombre, "estado": estado_cluster, "region": REGION},
        "jugar": {
            "java": f"{equipo}.{DOMINIO}" if DOMINIO else (f"{nlb['dns']}:25565" if nlb else None),
            "java_directo": f"{play}:25565" if play else None,
            "bedrock": f"{play} (puerto 19132)" if play else (f"{nlb['dns']} (puerto 19132)" if nlb else None),
            "nlb": nlb["dns"] if nlb else None,
        },
        "web": {"mapa": mapa, "grafana": graf, "plan": plan or "kubectl -n juego port-forward svc/lobby-plan 8804 (http://localhost:8804)",
                "alb": alb["dns"] if alb else None},
        "dns": dns,
        "servicios": {"mariadb": base, "valkey": valkey},
        "kubeconfig": f"aws eks update-kubeconfig --name {nombre} --alias {nombre} --region {REGION} --profile default --kubeconfig ~/.kube/{nombre}",
        "chequeos": chequeos,
    })


def lanzar(accion, equipo, falla, valor, solicitante):
    variables = {"ACCION": accion, "EQUIPO": equipo, "FALLA": falla or "", "VALOR": valor or "", "SOLICITANTE": solicitante}
    return cliente("codebuild").start_build(projectName=PROYECTO, timeoutInMinutesOverride=MINUTOS[accion], environmentVariablesOverride=[
        {"name": k, "value": v, "type": "PLAINTEXT"} for k, v in variables.items()])["build"]["id"]


def acciones(evento):
    try:
        pedido = json.loads(evento.get("body") or "{}")
    except json.JSONDecodeError:
        return respuesta(400, {"error": "El cuerpo no es JSON"})
    accion, falla, valor = pedido.get("accion"), pedido.get("falla"), pedido.get("valor")
    equipos = pedido.get("equipos") or []
    if accion not in MINUTOS:
        return respuesta(400, {"error": f"accion: una de {', '.join(MINUTOS)}"})
    if accion in ("romper", "reparar"):
        if falla not in FALLAS and not (accion == "reparar" and falla == "todo"):
            return respuesta(400, {"error": f"No existe la falla {falla}"})
    elif falla is not None:
        return respuesta(400, {"error": f"{accion} no lleva falla"})
    if valor is not None and (accion != "romper" or not isinstance(valor, str) or not VALOR_VALIDO.match(valor)):
        return respuesta(400, {"error": "valor: solo al romper, hasta 40 letras, números o . _ / : -"})
    vigentes = activos()
    if equipos == ["todos"]:
        equipos = vigentes
    if not equipos or any(e not in vigentes for e in equipos):
        return respuesta(400, {"error": f"equipos: algunos de {vigentes} o [\"todos\"]"})
    solicitante = quien(evento)
    ocupados = {t["equipo"] for t in trabajos() if t["estado"] == "IN_PROGRESS"}
    resultado = []
    for eq in equipos:
        if eq in ocupados:
            resultado.append({"equipo": eq, "iniciado": False, "motivo": "ya tiene un trabajo en curso"})
            continue
        resultado.append({"equipo": eq, "iniciado": True, "trabajo": lanzar(accion, eq, falla, valor, solicitante)})
    print({"accion": accion, "falla": falla, "valor": valor, "quien": solicitante, "resultado": resultado})
    return respuesta(200, {"resultado": resultado})


def trabajo(evento):
    id_ = evento.get("pathParameters", {}).get("id", "")
    if not ID_TRABAJO.match(id_):
        return respuesta(400, {"error": "id de trabajo inválido"})
    builds = cliente("codebuild").batch_get_builds(ids=[id_])["builds"]
    if not builds:
        return respuesta(404, {"error": "No existe ese trabajo"})
    b = builds[0]
    lineas = []
    flujo = b.get("logs", {}).get("streamName")
    if flujo:
        eventos = cliente("logs").get_log_events(logGroupName=GRUPO_LOGS, logStreamName=flujo, limit=500, startFromHead=False)["events"]
        lineas = [e["message"].rstrip("\n") for e in eventos]
    env = {v["name"]: v["value"] for v in b.get("environment", {}).get("environmentVariables", [])}
    return respuesta(200, {"id": b["id"], "estado": b["buildStatus"], "fase": b.get("currentPhase"), "inicio": b.get("startTime"),
                           "fin": b.get("endTime"), "accion": env.get("ACCION"), "equipo": env.get("EQUIPO"),
                           "falla": env.get("FALLA") or None, "registro": lineas})


def programar(activo):
    sch = cliente("scheduler")
    actual = sch.get_schedule(Name=PROGRAMA)
    # UpdateSchedule reemplaza todo: se repite lo que hay y se cambia solo el estado.
    campos = {k: actual[k] for k in ("ScheduleExpression", "FlexibleTimeWindow", "Target", "Description", "ScheduleExpressionTimezone",
                                     "GroupName", "ActionAfterCompletion") if k in actual}
    sch.update_schedule(Name=PROGRAMA, State="ENABLED" if activo else "DISABLED", **campos)


def prender_validador(evento):
    try:
        activo = json.loads(evento.get("body") or "{}").get("activo")
    except json.JSONDecodeError:
        activo = None
    if not isinstance(activo, bool):
        return respuesta(400, {"error": "activo: true o false"})
    programar(activo)
    print({"validador": activo, "quien": quien(evento)})
    return respuesta(200, {"activo": activo})


# ---- Secuencia del juego (validador/secuencia.py): una falla por vez por equipo, en su propio orden. La API la prende y
# la apaga; la siembra el validador en cada ciclo.

def leer_secuencia():
    item = cliente("dynamodb").get_item(TableName=TABLA, Key={"pk": {"S": secuencia.CLAVE}}).get("Item")
    return json.loads(item["datos"]["S"]) if item else {"activa": False}


def desde(trabajo):
    """Inicio de un trabajo de CodeBuild en segundos (boto3 lo da como datetime)."""
    i = trabajo.get("inicio")
    return i.timestamp() if hasattr(i, "timestamp") else 0


def info_secuencia(lst, est, trab):
    """Si está activa y, por equipo, su orden, cuántas resolvió, cuál está en juego y si quedó trabada (los trabajos de
    la secuencia para esa falla fallaron INTENTOS veces: hay que sembrarla a mano). El lugar cuenta las bajas."""
    sec, equipos = leer_secuencia(), {}
    for pos, (n, activo) in enumerate(lst):
        if activo:
            orden = secuencia.orden_de(sec, n, pos)
            resueltas, total, actual = secuencia.progreso(orden, est.get("equipos", {}).get(n, {}).get("fallas", {}))
            fallidos = sum(1 for t in trab if t["equipo"] == n and t["falla"] == actual and t["solicitante"] == secuencia.SOLICITANTE
                           and t["estado"] in secuencia.FALLIDOS and desde(t) >= (sec.get("comenzada") or sec.get("inicio") or 0))
            equipos[n] = {"orden": orden, "resueltas": resueltas, "total": total, "actual": actual,
                          "trabada": bool(sec.get("comenzada") or sec.get("inicio")) and fallidos >= secuencia.INTENTOS}
    return {**{k: v for k, v in sec.items() if k != "ordenes"}, "equipos": equipos}


def cambiar_secuencia(evento):
    try:
        activa = json.loads(evento.get("body") or "{}").get("activa")
    except json.JSONDecodeError:
        activa = None
    if not isinstance(activa, bool):
        return respuesta(400, {"error": "activa: true o false"})
    previa = leer_secuencia()
    # Nueva solo la primera vez: después de "Detener", "Comenzar" reanuda con la misma hora de inicio y los mismos órdenes.
    nueva = activa and not previa.get("comenzada") and not previa.get("inicio")
    if nueva:
        # Se arranca de cero: sin puntos de los ensayos (la secuencia saltearía lo que figure resuelto) y sin fallas
        # del juego sembradas (quedarían activas a la vez que la primera).
        # Un ciclo del validador que arrancó antes de apagarlo (Reiniciar todo) puede volver a escribir el estado viejo.
        if cliente("scheduler").get_schedule(Name=PROGRAMA)["State"] == "DISABLED" and validador_corriendo()[0]:
            return respuesta(409, {"error": "El validador está terminando un ciclo: esperar unos segundos y volver a comenzar"})
        vigentes, est = activos(), estado_validador()
        con_estado = [n for n in vigentes if set(est.get("equipos", {}).get(n, {}).get("fallas", {})) & set(secuencia.JUEGO)]
        if con_estado:
            return respuesta(409, {"error": f"El validador tiene fallas de antes en {', '.join(con_estado)}: apagarlo y reiniciar el estado antes de comenzar"})
        claves = {FALLAS[f]["clave"]: f for f in secuencia.JUEGO if f in FALLAS}
        sembradas = {n: sorted(claves[k] for k in registro(n) if k in claves) for n in vigentes}
        sembradas = {n: f for n, f in sembradas.items() if f}
        if sembradas:
            return respuesta(409, {"error": "Reparar antes las fallas sembradas: " + "; ".join(f"{n}: {', '.join(f)}" for n, f in sembradas.items())})
        # Ni con trabajos en curso (por ejemplo, la reparación de Reiniciar todo): la primera falla chocaría con ellos.
        ocupados = sorted({t["equipo"] for t in trabajos() if t["estado"] == "IN_PROGRESS"} & set(vigentes))
        if ocupados:
            return respuesta(409, {"error": f"Esperar a que terminen los trabajos en curso de {', '.join(ocupados)}"})
    # comenzada: cuándo se tocó "Comenzar" (los trabajos de la secuencia cuentan desde ahí). inicio: cuándo arrancó el
    # juego para todos, lo pone el validador cuando la primera falla de cada equipo ya está aplicada (preparando hasta
    # entonces: sin quejas ni caída). El reloj del panel de costo cuenta desde inicio.
    datos = {"activa": activa, "quien": quien(evento),
             "comenzada": time.time() if nueva else previa.get("comenzada") or previa.get("inicio"),
             "inicio": None if nueva else previa.get("inicio"),
             "preparando": True if nueva else bool(previa.get("preparando")),
             # Cuándo se detuvo: el reloj del panel de costo se frena ahí (y sigue al reanudar, contando la pausa).
             "detenida": None if activa else previa.get("detenida") or time.time(),
             # El orden de cada equipo se sortea al comenzar y queda fijo (detener y volver a prender lo conserva).
             "ordenes": secuencia.sortear(activos()) if nueva else previa.get("ordenes", {})}
    cliente("dynamodb").update_item(TableName=TABLA, Key={"pk": {"S": secuencia.CLAVE}}, UpdateExpression="SET datos = :d",
                                    ExpressionAttributeValues={":d": {"S": json.dumps(datos)}})
    if activa:
        programar(True)  # la primera falla de cada equipo sale en el próximo ciclo
    print({"secuencia": datos})
    return respuesta(200, {k: v for k, v in datos.items() if k != "ordenes"})


# ---- Penalizaciones: US$ 50 más de pérdida en el panel de costo (por ejemplo, un equipo usando IA). Un ítem aparte de
# la tabla (pk "penalidades"), que el validador no pisa: {equipo: dólares}.
PENALIDAD_USD = 50


def leer_penalidades():
    item = cliente("dynamodb").get_item(TableName=TABLA, Key={"pk": {"S": "penalidades"}}).get("Item")
    return json.loads(item["datos"]["S"]) if item else {}


def penalidad(evento):
    equipo = evento.get("pathParameters", {}).get("equipo", "")
    if equipo not in activos():
        return respuesta(404, {"error": "No existe ese equipo activo"})
    try:
        quitar = json.loads(evento.get("body") or "{}").get("quitar") is True
    except json.JSONDecodeError:
        quitar = False
    penal = leer_penalidades()
    penal[equipo] = max(0, penal.get(equipo, 0) + (-PENALIDAD_USD if quitar else PENALIDAD_USD))
    cliente("dynamodb").update_item(TableName=TABLA, Key={"pk": {"S": "penalidades"}}, UpdateExpression="SET datos = :d",
                                    ExpressionAttributeValues={":d": {"S": json.dumps(penal)}})
    print({"penalidad": equipo, "usd": penal[equipo], "quien": quien(evento)})
    return respuesta(200, {"equipo": equipo, "penalidad_usd": penal[equipo]})


# Lo que puede durar un ciclo del validador (el timeout de su Lambda, validador.tf): uno que arrancó antes de apagarlo
# puede volver a escribir el estado viejo hasta entonces.
CICLO_MAX_S = 150
# Cuánto espera Reiniciar todo a que el validador avise que se detuvo (la API corta a los 25 s: api.tf).
ESPERA_VALIDADOR_S = 16


def validador_corriendo():
    """(corriendo, desde): el validador avisa en la tabla (pk "validador") cuándo empieza cada ciclo y cuándo se detiene
    la invocación (validador_lambda.py). Un aviso de ciclo más viejo que CICLO_MAX_S es una invocación que se cortó."""
    item = cliente("dynamodb").get_item(TableName=TABLA, Key={"pk": {"S": "validador"}}, ConsistentRead=True).get("Item")
    datos = json.loads(item["datos"]["S"]) if item else {}
    desde = datos.get("ciclo")
    return bool(desde) and time.time() - desde < CICLO_MAX_S, desde


def reiniciar(evento):
    """Deja todo listo para comenzar el juego: apaga el validador, repara todo (apply completo: deshace también lo que
    tocaron los equipos) en los equipos activos con clúster y borra el estado del validador, la secuencia, las
    penalizaciones y los canales. esperar_s: lo que falta para que termine un ciclo que arrancó antes de apagar el
    validador; pasado ese tiempo, el panel vuelve a pedir el borrado con {"reparar": false}."""
    try:
        reparar = json.loads(evento.get("body") or "{}").get("reparar") is not False
    except json.JSONDecodeError:
        reparar = True
    if cliente("scheduler").get_schedule(Name=PROGRAMA)["State"] == "ENABLED":
        programar(False)
    reparando, ocupados = [], []
    if reparar:
        en_curso = {t["equipo"] for t in trabajos() if t["estado"] == "IN_PROGRESS"}
        solicitante = quien(evento)
        for eq in activos():
            if cluster(eq) != "ACTIVE":  # sin clúster no hay nada que reparar (y el apply lo crearía)
                continue
            if eq in en_curso:
                ocupados.append(eq)
                continue
            lanzar("reparar", eq, "todo", None, solicitante)
            reparando.append(eq)
    # Antes de borrar, que termine el ciclo en curso: si no, escribe el estado viejo después del borrado.
    limite = time.time() + ESPERA_VALIDADOR_S
    corriendo, desde = validador_corriendo()
    while corriendo and time.time() < limite:
        time.sleep(1)
        corriendo, desde = validador_corriendo()
    esperar = round(CICLO_MAX_S - (time.time() - desde)) if corriendo else 0
    cliente("dynamodb").delete_item(TableName=TABLA, Key={"pk": {"S": "estado"}})
    cliente("dynamodb").delete_item(TableName=TABLA, Key={"pk": {"S": secuencia.CLAVE}})
    cliente("dynamodb").delete_item(TableName=TABLA, Key={"pk": {"S": "penalidades"}})
    for nombre, _ in lista():  # también los dados de baja: un equipo reactivado empieza sin mensajes viejos
        cliente("dynamodb").delete_item(TableName=TABLA, Key={"pk": {"S": f"cliente#{nombre}"}})
    print({"estado": "reiniciado", "reparando": reparando, "ocupados": ocupados, "quien": quien(evento)})
    return respuesta(200, {"reiniciado": True, "reparando": reparando, "ocupados": ocupados, "esperar_s": esperar})


# ---- Canal del cliente: los mensajes del cliente simulado (validador/cliente.py) y las respuestas del equipo. Un ítem
# por equipo en la tabla (pk "cliente#<equipo>"): mensajes es una lista de JSON que solo crece (list_append).

_firmas = {}


def firma(equipo):
    """La firma del enlace del canal de un equipo: HMAC del nombre con la clave de KMS del panel (canal.tf), que no sale
    de KMS. No se guarda nada por equipo; se recuerda mientras dure la Lambda (el canal se consulta cada 10 s)."""
    if equipo not in _firmas:
        mac = cliente("kms").generate_mac(KeyId=CLAVE_CANAL, Message=f"canal:{equipo}".encode(), MacAlgorithm="HMAC_SHA_256")["Mac"]
        _firmas[equipo] = base64.urlsafe_b64encode(mac[:18]).decode()
    return _firmas[equipo]


def leer_canal(equipo):
    item = cliente("dynamodb").get_item(TableName=TABLA, Key={"pk": {"S": f"cliente#{equipo}"}}).get("Item", {})
    mensajes = [json.loads(x["S"]) for x in item.get("mensajes", {}).get("L", [])]
    return mensajes, json.loads(item["seguimiento"]["S"]) if "seguimiento" in item else {}


def agregar_mensaje(equipo, mensaje):
    cliente("dynamodb").update_item(
        TableName=TABLA, Key={"pk": {"S": f"cliente#{equipo}"}},
        UpdateExpression="SET mensajes = list_append(if_not_exists(mensajes, :v), :m)",
        ExpressionAttributeValues={":v": {"L": []}, ":m": {"L": [{"S": json.dumps(mensaje, ensure_ascii=False)}]}})


def texto_limpio(valor, maximo):
    if not isinstance(valor, str):
        return None
    valor = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", "", valor).strip()
    return valor[:maximo] if valor else None


def mensaje_nuevo(de, tipo, texto, **extra):
    t = int(time.time())
    return {"id": f"{t}-{os.urandom(2).hex()}", "ts": t, "de": de, "tipo": tipo, "texto": texto, **extra}


def abiertos(seg):
    """Síntomas con una queja abierta: [{sintoma, titulo, desde, insistencias}]."""
    return [{"sintoma": k, "titulo": simulado.MENSAJES.get(k, {}).get("titulo", k), "desde": st.get("desde"), "insistencias": st.get("insistencias", 0)}
            for k, st in seg.get("sintomas", {}).items() if st.get("abierto")]


def para_el_equipo(m):
    # Lo que escribió la organización como el cliente se ve igual que el resto: sin quién lo mandó ni el síntoma.
    return {k: m[k] for k in ("id", "ts", "de", "texto", "autor", "captura", "enlace") if k in m}


# El equipo responde cuando el cliente se lo pide: el cierre automático ("volvió a funcionar, ¿qué pasó?") o un mensaje
# de la organización marcado. Así no escriben preguntas que nadie contesta. Después de un pedido tienen un rato para
# completar o corregir lo que mandaron, hasta que el cliente escribe otra cosa (la queja del problema siguiente, que
# con la secuencia llega apenas responden).
VENTANA_RESPUESTA_S = 600


def pide_respuesta(m):
    return m.get("de") == "cliente" and (m.get("tipo") == "cierre" or m.get("pide_respuesta") is True)


def pedido_pendiente(mensajes):
    """Hay un pedido del cliente posterior a la última respuesta del equipo."""
    ultimo_pedido = max((m["ts"] for m in mensajes if pide_respuesta(m)), default=None)
    ultima = max((m["ts"] for m in mensajes if m.get("de") == "equipo"), default=None)
    return ultimo_pedido is not None and (ultima is None or ultima < ultimo_pedido)


def puede_responder(mensajes, t=None):
    if pedido_pendiente(mensajes):
        return True
    ultimo_pedido = max((m["ts"] for m in mensajes if pide_respuesta(m)), default=None)
    if ultimo_pedido is None or (t or time.time()) - ultimo_pedido >= VENTANA_RESPUESTA_S:
        return False
    return not any(m.get("de") == "cliente" and m["ts"] > ultimo_pedido for m in mensajes)


def autorizado(evento, equipo):
    encabezado = (evento.get("headers") or {}).get("authorization", "")
    dada = encabezado[len("Equipo "):] if encabezado.startswith("Equipo ") else ""
    return bool(dada) and equipo in activos() and hmac.compare_digest(dada, firma(equipo))


def canal_equipo(evento):
    equipo = evento.get("pathParameters", {}).get("equipo", "")
    if not autorizado(evento, equipo):
        return respuesta(403, {"error": "Este enlace no es válido. Pidan a la organización el enlace correcto."})
    mensajes, _ = leer_canal(equipo)
    if evento.get("routeKey", "").startswith("POST "):
        if not puede_responder(mensajes):
            return respuesta(409, {"error": "Podrán responder cuando el cliente les pida una explicación."})
        try:
            pedido = json.loads(evento.get("body") or "{}")
        except json.JSONDecodeError:
            pedido = {}
        txt = texto_limpio(pedido.get("texto"), TEXTO_MAX)
        if not txt:
            return respuesta(400, {"error": f"El mensaje debe tener entre 1 y {TEXTO_MAX} caracteres."})
        m = mensaje_nuevo("equipo", "respuesta", txt, **({"autor": a} if (a := texto_limpio(pedido.get("autor"), AUTOR_MAX)) else {}))
        agregar_mensaje(equipo, m)
        print({"canal": equipo, "respuesta": m["id"]})
        return respuesta(200, {"mensaje": para_el_equipo(m)})
    return respuesta(200, {"equipo": equipo, "mensajes": [para_el_equipo(m) for m in mensajes], "puede_responder": puede_responder(mensajes)})


def canal_organizacion(evento):
    equipo = evento.get("pathParameters", {}).get("equipo", "")
    if equipo not in activos():
        return respuesta(404, {"error": "No existe ese equipo activo"})
    if evento.get("routeKey", "").startswith("POST "):
        try:
            pedido = json.loads(evento.get("body") or "{}")
        except json.JSONDecodeError:
            pedido = {}
        txt = texto_limpio(pedido.get("texto"), TEXTO_MAX)
        if not txt:
            return respuesta(400, {"error": f"texto: de 1 a {TEXTO_MAX} caracteres"})
        m = mensaje_nuevo("cliente", "manual", txt, enviado_por=quien(evento), **({"pide_respuesta": True} if pedido.get("pide_respuesta") is True else {}))
        agregar_mensaje(equipo, m)
        print({"canal": equipo, "manual": m["id"], "quien": quien(evento)})
        return respuesta(200, {"mensaje": m})
    mensajes, seg = leer_canal(equipo)
    return respuesta(200, {"equipo": equipo, "firma": firma(equipo), "mensajes": mensajes, "abiertos": abiertos(seg),
                           "ultimo_ciclo": seg.get("ultimo"), "en_vivo": seg.get("ultimas"), "manuales": simulado.MANUALES,
                           "pedido_pendiente": pedido_pendiente(mensajes)})


def resumen_canales(equipos):
    """Por equipo: síntomas abiertos, cantidad de mensajes del cliente y respuestas del equipo, y si el cliente pidió una
    explicación que el equipo todavía no dio (para la grilla)."""
    if not equipos:
        return {}
    r = cliente("dynamodb").batch_get_item(RequestItems={TABLA: {"Keys": [{"pk": {"S": f"cliente#{e}"}} for e in equipos]}})
    salida = {e: {"abiertos": [], "del_cliente": 0, "del_equipo": 0, "ultimo_cliente": None, "ultima_respuesta": None,
                  "pedido_pendiente": False} for e in equipos}
    for item in r.get("Responses", {}).get(TABLA, []):
        e = item["pk"]["S"].split("#", 1)[1]
        mensajes = [json.loads(x["S"]) for x in item.get("mensajes", {}).get("L", [])]
        seg = json.loads(item["seguimiento"]["S"]) if "seguimiento" in item else {}
        cli = [m["ts"] for m in mensajes if m["de"] == "cliente"]
        eq = [m["ts"] for m in mensajes if m["de"] == "equipo"]
        salida[e] = {"abiertos": [a["titulo"] for a in abiertos(seg)], "del_cliente": len(cli), "del_equipo": len(eq),
                     "ultimo_cliente": max(cli, default=None), "ultima_respuesta": max(eq, default=None),
                     "pedido_pendiente": pedido_pendiente(mensajes)}
    return salida


RUTAS = {
    "GET /api/tablero": tablero,
    "GET /api/estado": estado,
    "POST /api/equipos": alta,
    "GET /api/equipos/{equipo}/credenciales": credenciales,
    "GET /api/equipos/{equipo}/grafana": grafana,
    "GET /api/equipos/{equipo}/info": info,
    "POST /api/acciones": acciones,
    "GET /api/trabajos/{id}": trabajo,
    "POST /api/validador": prender_validador,
    "POST /api/estado/reiniciar": reiniciar,
    "POST /api/secuencia": cambiar_secuencia,
    "POST /api/equipos/{equipo}/penalidad": penalidad,
    "GET /api/equipos/{equipo}/canal": canal_organizacion,
    "POST /api/equipos/{equipo}/canal": canal_organizacion,
    "GET /api/canal/{equipo}": canal_equipo,
    "POST /api/canal/{equipo}": canal_equipo,
}


def handler(evento, contexto):
    funcion = RUTAS.get(evento.get("routeKey"))
    if not funcion:
        return respuesta(404, {"error": "No existe esa ruta"})
    try:
        return funcion(evento)
    except Exception as err:  # el detalle va al registro de la Lambda, no a la respuesta
        print({"error": repr(err), "ruta": evento.get("routeKey")})
        return respuesta(500, {"error": "Error interno: ver el registro de mcnet-panel-api"})
