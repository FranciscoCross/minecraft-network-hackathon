"""Lambda del validador del panel: ciclos de infra/validador/validador.py, del cliente simulado (cliente.py) y de la
secuencia del juego (secuencia.py). EventBridge Scheduler la llama cada minuto mientras el panel la tenga prendida (no
baja de un minuto) y cada invocación encadena ciclos cada PERIODO_S hasta PRESUPUESTO_S, para que un arreglo cuente
en segundos y no en minutos. Equipos: la lista de S3; tabla del estado, zona DNS, proyecto de CodeBuild y protocolo
de Java: variables de entorno."""
import json
import os
import time

import boto3

import cliente
import secuencia
import validador

PERIODO_S = float(os.environ.get("PERIODO_S", 15))
# Cuándo deja de empezar ciclos: el último tiene que terminar antes de la invocación siguiente (concurrencia 1).
PRESUPUESTO_S = float(os.environ.get("PRESUPUESTO_S", 52))


def prendido():
    """El programador sigue prendido. Apagado (el panel: Apagar, Reiniciar todo), la invocación no empieza otro ciclo:
    uno que escriba después del borrado de Reiniciar volvería a dejar el estado viejo."""
    try:
        return boto3.client("scheduler").get_schedule(Name=os.environ["PROGRAMA_VALIDADOR"])["State"] == "ENABLED"
    except Exception as err:  # sin dato, sigue: el presupuesto la corta igual
        print({"programador": repr(err)[:160]})
        return True


def avisar(**datos):
    """Para la API (Reiniciar todo): cuándo empezó el último ciclo y cuándo se detuvo la invocación."""
    try:
        boto3.client("dynamodb").put_item(TableName=os.environ["TABLA_ESTADO"],
                                          Item={"pk": {"S": "validador"}, "datos": {"S": json.dumps(datos)}})
    except Exception as err:
        print({"aviso": repr(err)[:160]})


def ciclo(recien):
    """Un ciclo, con todo leído de nuevo (la lista, el estado, la secuencia y el canal): toma lo que cambió el panel
    entre ciclos (Detener, Reiniciar todo). recien: equipos sembrados en esta invocación, que se van sumando."""
    inicio = time.time()
    texto = validador.texto_equipos("lambda", None)  # la lista de S3, en cada ciclo: el panel agrega equipos
    lista = validador.parsear_equipos(texto or "")
    equipos = [n for n, activo in lista if activo]
    v = validador.Validador(equipos, "lambda", None, os.environ.get("AWS_REGION", "sa-east-1"))
    # Preparando (Comenzar, hasta que la primera falla de todos está aplicada): el cliente retiene quejas y caída.
    try:
        sec = secuencia.leer(os.environ["TABLA_ESTADO"])
    except Exception:
        sec = None
    c = cliente.Cliente(v, retener=bool(sec and sec.get("activa") and sec.get("preparando")))
    c.empezar()  # las sondas corren mientras el validador chequea
    v.ciclo()
    t_validador = time.time() - inicio
    # El lugar en la lista cuenta las bajas, como la variante de fallas.sh.
    posiciones = {n: i for i, (n, _) in enumerate(lista)}
    # Arranque: si en este ciclo quedó aplicada la primera falla de todos, el juego arranca antes del cliente, para que
    # las quejas salgan en este mismo ciclo y no uno después de que empezó a correr el reloj del panel de costo.
    try:
        if c.retener and secuencia.listos(sec, v, posiciones) and secuencia.arrancar(sec, v, posiciones, os.environ["TABLA_ESTADO"]):
            c.retener = False
    except Exception as err:  # si falla, arranca en avanzar (con las quejas en el ciclo siguiente)
        print({"arranque": repr(err)[:200]})
    canal = c.terminar()
    # Después del cliente: la falla que sigue sale cuando la anterior quedó resuelta y el cliente cerró su queja.
    try:
        pasos = secuencia.avanzar(v, posiciones, os.environ["TABLA_ESTADO"], os.environ["PROYECTO_CODEBUILD"],
                                  {n: x.get("abiertos") for n, x in canal.items()}, sec=sec, recien=recien)
        recien.update(n for n, p in pasos.items() if str(p).startswith("sembrar "))
    except Exception as err:  # la secuencia no corta el ciclo: el próximo lo vuelve a intentar
        pasos = {"error": repr(err)[:200]}
    resumen = {n: {f: d["estado"] for f, d in x["fallas"].items()} for n, x in v.estado["equipos"].items()}
    print({"segundos": round(time.time() - inicio, 1), "validador_s": round(t_validador, 1), "estado": resumen, "secuencia": pasos,
           "cliente": {n: {"abiertos": x.get("abiertos"), "nuevos": len(x.get("nuevos", [])), "error": x.get("error")} for n, x in canal.items()}})
    return resumen


def handler(event, context):
    inicio, recien, resumen = time.time(), set(), None
    while True:
        if not prendido():
            avisar(detenido=time.time())
            return resumen
        t0 = time.time()
        avisar(ciclo=t0)
        resumen = ciclo(recien)
        duracion = time.time() - t0
        proximo = max(t0 + PERIODO_S, time.time())
        # Otro ciclo solo si, durando como este, termina dentro del presupuesto.
        if proximo + duracion - inicio > PRESUPUESTO_S:
            avisar(detenido=time.time())
            return resumen
        time.sleep(max(0, proximo - time.time()))  # un ciclo más largo que PERIODO_S deja proximo ya vencido
