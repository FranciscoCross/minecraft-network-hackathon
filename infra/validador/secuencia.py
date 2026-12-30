"""Secuencia del juego: cada equipo recibe una falla por vez, en su propio orden.

El panel la prende ("Comenzar") y la apaga ("Detener"). El validador, al final de cada ciclo (validador_lambda.py),
siembra la falla que sigue para cada equipo apenas la anterior queda resuelta (o con atajo): el trabajo de CodeBuild
corre mientras el equipo le escribe la explicación al cliente, y la queja de la falla nueva queda retenida hasta que la
manden (cliente.py: esperando). Mientras siga abierta una queja de la anterior (el arreglo ya está, pero el síntoma
tarda en irse: en ruta-nat, el pod del mundo sale del backoff unos 4 minutos después), la siguiente espera: si no, su
queja llegaba antes que el cierre de la anterior y antes de que el equipo pudiera explicarla (ensayo del 29/10/2026).
Con una sola falla activa por vez, la cadena del catálogo no aplica: cada falla se ve
sola.

El orden se sortea por equipo al comenzar y queda guardado con la secuencia: en cada paso, cada equipo tiene una falla
distinta, y ningún equipo sigue a otro (no hay uno que reciba siempre lo que otro resolvió un paso antes).
"""
import random
import time

JUEGO = ["sg-nlb", "dns-play", "http-mapa", "dns-srv", "host-grafana", "nacl-udp", "sg-db", "ruta-nat"]
INTENTOS = 3  # trabajos de romper fallidos para la misma falla antes de dejarla para la organización
TERMINADAS = ("resuelta", "atajo")
FALLIDOS = ("FAILED", "FAULT", "TIMED_OUT", "STOPPED")
QUEJA_MAX = 10  # minutos desde la última resuelta que la siguiente espera a que cierre la queja de la anterior
SOLICITANTE = "secuencia"
CLAVE = "secuencia"  # pk del ítem en la tabla del estado: {"activa", "inicio", "quien", "ordenes": {equipo: [...]}}


def orden(posicion, base=JUEGO):
    n = posicion % len(base)
    return base[n:] + base[:n]


def sortear(equipos, rng=random):
    """{equipo: orden}. El paso j del equipo i es base[(giro_i + salto_j) % n], con base, giros y saltos al azar: con
    giros distintos, en cada paso los equipos tienen fallas distintas (hasta len(JUEGO) equipos; más, se repiten), y los
    saltos desordenados evitan que un equipo reciba lo mismo que otro con un paso de atraso."""
    n = len(JUEGO)
    base, giros, saltos = rng.sample(JUEGO, n), rng.sample(range(n), n), rng.sample(range(n), n)
    return {e: [base[(giros[i % n] + saltos[j]) % n] for j in range(n)] for i, e in enumerate(equipos)}


def orden_de(sec, nombre, posicion):
    """El orden sorteado del equipo o, si se agregó después de comenzar, la rotación según su lugar en la lista."""
    return (sec.get("ordenes") or {}).get(nombre) or orden(posicion)


def siguiente(orden_eq, fallas):
    """La primera falla del orden que el equipo todavía no resolvió; None si terminó."""
    return next((f for f in orden_eq if fallas.get(f, {}).get("estado") not in TERMINADAS), None)


def decidir(orden_eq, fallas, sembradas, en_curso, fallidos, ultimo=None, queja_abierta=False):
    """(acción, falla) para un equipo: sembrar, esperar, trabada (la organización tiene que sembrarla a mano) o terminado.

    fallas: estado del validador; sembradas: las del registro de fallas.sh; en_curso: un trabajo de CodeBuild del equipo
    sin terminar; fallidos: trabajos de la secuencia fallidos para esa falla; ultimo: estado del último de esos trabajos;
    queja_abierta: el cliente todavía no cerró la queja de la anterior (avanzar)."""
    f = siguiente(orden_eq, fallas)
    if f is None:
        return "terminado", None
    # Ya vista rota: está en juego (si la organización la repara a mano, se verifica y cuenta como resuelta).
    if fallas.get(f, {}).get("vista_rota") or en_curso:
        return "esperar", f
    # Registrada y el trabajo no falló: se está aplicando o ya se aplicó. Un trabajo cortado por tiempo no restaura el
    # registro (fallas.sh no llega a hacerlo): registrada con el último trabajo fallido, se vuelve a sembrar.
    if f in sembradas and ultimo not in FALLIDOS:
        return "esperar", f
    # El trabajo terminó bien y el registro todavía no la muestra (se leyó antes): el ciclo siguiente la ve.
    if ultimo == "SUCCEEDED" and f not in sembradas:
        return "esperar", f
    if queja_abierta:
        return "esperar", f
    if fallidos >= INTENTOS:
        return "trabada", f
    return "sembrar", f


def progreso(orden_eq, fallas):
    """(resueltas, total, la que está en juego) para el panel."""
    return sum(1 for f in orden_eq if fallas.get(f, {}).get("estado") in TERMINADAS), len(orden_eq), siguiente(orden_eq, fallas)


# ---------------------------------------------------------------------------------------------------------------
# En la Lambda del validador

def leer(tabla):
    import json
    import boto3
    item = boto3.client("dynamodb").get_item(TableName=tabla, Key={"pk": {"S": CLAVE}}).get("Item")
    return json.loads(item["datos"]["S"]) if item else {"activa": False}


def trabajos(cb, proyecto, cantidad=60):
    ids = cb.list_builds_for_project(projectName=proyecto, sortOrder="DESCENDING").get("ids", [])[:cantidad]
    salida = []
    for b in cb.batch_get_builds(ids=ids)["builds"] if ids else []:
        env = {v["name"]: v["value"] for v in b.get("environment", {}).get("environmentVariables", [])}
        salida.append({"estado": b["buildStatus"], "inicio": b["startTime"].timestamp(), "equipo": env.get("EQUIPO"),
                       "accion": env.get("ACCION"), "falla": env.get("FALLA"), "solicitante": env.get("SOLICITANTE")})
    return salida


def listos(sec, v, posiciones):
    """Preparando: True cuando la primera falla de cada equipo ya se ve rota (aplicada). Un equipo sin datos no frena."""
    equipos = [n for n in v.equipos if n in posiciones and not v.estado["equipos"].get(n, {}).get("error")]
    return bool(equipos) and all(
        v.estado["equipos"].get(n, {}).get("fallas", {}).get(orden_de(sec, n, posiciones[n])[0], {}).get("vista_rota")
        for n in equipos)


def arrancar(sec, v, posiciones, tabla, t=None):
    """Fin de la preparación: el juego empieza para todos a la vez. El reloj (inicio) y la caída de la primera falla de
    cada equipo (visible_desde) arrancan ahora. La Lambda lo llama antes del cliente, para que las quejas retenidas hasta
    acá salgan en el mismo ciclo; si no, lo hace avanzar y salen en el ciclo siguiente. Escribe sobre la secuencia
    releída (si la detuvieron durante el ciclo, no arranca: False)."""
    import json
    import boto3
    t = t or time.time()
    try:
        fresca = leer(tabla)
    except Exception:
        fresca = dict(sec)
    if not fresca.get("activa"):
        return False
    for n in v.equipos:
        if n in posiciones:
            d = v.estado["equipos"].get(n, {}).get("fallas", {}).get(orden_de(sec, n, posiciones[n])[0])
            if d and d.get("vista_rota"):
                d["visible_desde"] = t
    if hasattr(v, "almacen"):
        v.almacen.guardar(v.estado)
    sec.update(preparando=False, inicio=t)
    fresca.update(preparando=False, inicio=t)
    boto3.client("dynamodb").update_item(TableName=tabla, Key={"pk": {"S": CLAVE}}, UpdateExpression="SET datos = :d",
                                         ExpressionAttributeValues={":d": {"S": json.dumps(fresca)}})
    return True


def avanzar(v, posiciones, tabla, proyecto, abiertos=None, t=None, sec=None, recien=()):
    """Un paso de la secuencia para cada equipo del validador v (después de su ciclo). abiertos: {equipo: síntomas con
    queja abierta}, del ciclo del cliente. recien: equipos a los que ya se les sembró en esta invocación de la Lambda
    (con ciclos de ~15 s, el trabajo puede no figurar todavía en CodeBuild ni en el registro). Devuelve lo que hizo por
    equipo."""
    if sec is None:
        sec = leer(tabla)
    elif sec.get("activa"):
        try:  # Detener mientras corría el ciclo: la secuencia leída al principio quedó vieja
            sec = dict(sec, activa=leer(tabla).get("activa"))
        except Exception:
            pass
    if not sec.get("activa"):
        return {}
    import boto3
    cb = boto3.client("codebuild")
    trab = trabajos(cb, proyecto)
    salida = {}
    for n in v.equipos:
        datos = v.estado["equipos"].get(n, {})
        if datos.get("error") or n not in posiciones:
            salida[n] = "sin datos"
            continue
        if n in recien:
            salida[n] = "esperar (recién sembrada)"
            continue
        fallas = datos.get("fallas", {})
        resuelta_en = max((d.get("resuelta_en") or 0 for d in fallas.values()), default=0)
        queja_abierta = bool((abiertos or {}).get(n)) and (t or time.time()) - resuelta_en < QUEJA_MAX * 60
        orden_eq = orden_de(sec, n, posiciones[n])
        en_curso = any(t["equipo"] == n and t["estado"] == "IN_PROGRESS" for t in trab)
        f = siguiente(orden_eq, fallas)
        # Los trabajos de la secuencia para esa falla, del más nuevo al más viejo (CodeBuild los lista así).
        suyos = [t["estado"] for t in trab if t["equipo"] == n and t["falla"] == f and t["solicitante"] == SOLICITANTE
                 and t["inicio"] >= (sec.get("comenzada") or sec.get("inicio") or 0)]
        fallidos = sum(1 for e in suyos if e in FALLIDOS)
        accion, f = decidir(orden_eq, fallas, set(datos.get("sembradas", [])), en_curso, fallidos, suyos[0] if suyos else None,
                                queja_abierta)
        if accion == "sembrar":
            # Las ya resueltas salen del registro (también una sembrada a mano desde el panel): el -target de
            # fallas.sh incluye las dependencias del recurso y, con la falla todavía registrada, podría volver a romper
            # lo que el equipo arregló.
            quitar = " ".join(x for x in datos.get("sembradas", []) if fallas.get(x, {}).get("estado") in TERMINADAS)
            variables = {"ACCION": "romper", "EQUIPO": n, "FALLA": f, "VALOR": "", "SOLICITANTE": SOLICITANTE, "QUITAR": quitar}
            try:  # un trabajo que no se pudo lanzar (límite de CodeBuild) no corta a los demás equipos
                cb.start_build(projectName=proyecto, timeoutInMinutesOverride=30, environmentVariablesOverride=[
                    {"name": k, "value": x, "type": "PLAINTEXT"} for k, x in variables.items()])
            except Exception as err:
                salida[n] = f"no se pudo sembrar {f}: {repr(err)[:120]}"
                continue
        salida[n] = f"{accion} {f}" if f else accion
    if sec.get("preparando") and listos(sec, v, posiciones) and arrancar(sec, v, posiciones, tabla, t):
        salida["juego"] = "arranca para todos"
    return salida
