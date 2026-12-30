#!/usr/bin/env python3
"""Validador y tablero de la hackatón (solo organizadores; ver README.md y docs/03-fallas-hackaton.md).

En cada ciclo (en el panel, cada ~15 s; desde la terminal, cada minuto) revisa, por equipo, la causa de cada falla
sembrada (no solo el síntoma), lleva su estado y sirve dos
páginas: el tablero para el proyector (logros por equipo, sin decir cuáles) y el detalle para quienes organizan.

    python3 validador.py                  los equipos activos de la lista (S3, o infra/equipos.txt; o EQUIPOS="a b")
    python3 validador.py --local          el clúster local (k3d), sin chequeos de AWS

Usa los CLI de aws y kubectl con las credenciales de quien lo corre (las de organizador). Solo lee: no cambia nada.
El estado queda en estado.json (al lado): si se reinicia, sigue desde ahí. En el panel (infra/panel) corre en una
Lambda (modo "lambda": boto3, kubectl con un token de EKS y el estado en DynamoDB); los chequeos son los mismos.
"""
import argparse
import base64
import hashlib
import html
import json
import os
import re
import socket
import subprocess
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

AQUI = Path(__file__).resolve().parent
INFRA = AQUI.parent

# Catálogo: id, nombre (para organizadores), cadena, puntos, de qué falla depende para verse y clave en fallas.tfvars.
# Puntos de docs/03: 100 fácil, 200 media, 300 difícil. Un atajo vale la mitad.
# El orden de "depende" es el real: con sg-nlb no entra nadie, así que tapa a la dirección sin puerto (dns-srv) y a
# todo lo que pasa después de entrar.
CATALOGO = {
    "sg-nlb": ("SG del NLB con una sola IP", "A", 100, None, "sg_nlb_origen"),
    # dns-play manda play. al ALB de la web: sin él no se llega al NLB, ni por play. ni por el SRV (que apunta a play.).
    "dns-play": ("play. apunta al ALB de la web", "A", 200, "sg-nlb", "dns_play_web"),
    "dns-srv": ("SRV con otro puerto", "A", 100, "dns-play", "dns_srv_puerto"),
    # nacl-udp corta solo Bedrock: se ve desde el principio, aunque Java no entre.
    "nacl-udp": ("NACL con DENY de UDP 19132", "A", 200, None, "nacl_udp_bloqueado"),
    "http-mapa": ("Service del mapa a otro puerto", "B", 100, None, "http_mapa_puerto"),
    # ruta-nat no impide entrar: se ve en el lobby, cuando un mundo dormido no puede despertar (el nodo nuevo no baja
    # la imagen de ECR). Por eso va después de dns-play.
    "ruta-nat": ("Subred privada sin ruta al NAT", "A", 300, "dns-play", "a5_sin_ruta_nat"),
    # sg-db: los servidores no llegan a MariaDB y LuckPerms rechaza a quien entra. Se ve al entrar (después de dns-play).
    "sg-db": ("SG de MariaDB con otro puerto", "A", 200, "dns-play", "sg_db_puerto"),
    # host-grafana: el ALB separa los sitios por nombre (capa 7); con el host mal escrito, grafana. no tiene regla.
    "host-grafana": ("Ingress de Grafana con el host mal escrito", "B", 200, None, "grafana_host"),
}
FALLAS_AWS = {"sg-nlb", "dns-play", "dns-srv", "nacl-udp", "ruta-nat", "sg-db"}  # se miran con la API de AWS: en local (k3d) no existen
CLAVE_A_FALLA = {v[4]: k for k, v in CATALOGO.items() if v[4]}
VERIFICACION_S = int(os.environ.get("VERIFICACION_S", 0))  # cuánto se tiene que mantener un arreglo; con 0, cuenta en el primer chequeo que lo ve sano
# Un atajo se tiene que mantener: muchas veces es una prueba (abrir el SG a todo para ver si era eso) que el equipo
# corrige enseguida, y un atajo no se puede mejorar después.
ATAJO_S = int(os.environ.get("ATAJO_S", 60))


def ahora():
    return time.time()


def hora(ts):
    return datetime.fromtimestamp(ts).strftime("%H:%M") if ts else ""


class Equipo:
    """Acceso de solo lectura a un equipo: kubectl con su kubeconfig y la API de AWS con el perfil de la organización.

    modo: "local" (k3d), "eks" (desde la laptop: CLI de aws y kubeconfig de infra/equipo/.kube) o "lambda" (panel:
    boto3 y un kubeconfig con token de EKS en /tmp, que dura 15 minutos y se renueva en cada ciclo).
    """

    def __init__(self, nombre, modo, perfil, region):
        self.nombre, self.modo, self.perfil, self.region = nombre, modo, perfil, region
        self.local = modo == "local"
        if modo == "local":
            self.kubectl = ["kubectl", "--context", "k3d-mcnet"]
        elif modo == "lambda":
            kc = Path("/tmp") / f"kubeconfig-{nombre}"
            self.kubectl = [os.environ.get("KUBECTL", "kubectl"), "--kubeconfig", str(kc), "--context", f"mc-{nombre}"]
            try:
                kc.write_text(json.dumps(kubeconfig_lambda(f"mc-{nombre}", region)))
            except Exception as err:  # el clúster no existe (todavía): los chequeos de este equipo quedan sin dato
                self.error = f"sin acceso al clúster mc-{nombre}: {str(err)[:120]}"
        else:
            kc = INFRA / "equipo" / ".kube" / nombre
            if not kc.exists():
                self.correr(["aws", "--profile", perfil, "--region", region, "eks", "update-kubeconfig", "--name", f"mc-{nombre}",
                             "--alias", f"mc-{nombre}", "--kubeconfig", str(kc)])
            self.kubectl = ["kubectl", "--kubeconfig", str(kc), "--context", f"mc-{nombre}"]
        self.cache = {}
        self.error = getattr(self, "error", None)

    def correr(self, args, timeout=40):
        r = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        if r.returncode != 0:
            raise RuntimeError(f"{' '.join(args[:4])}: {r.stderr.strip()[:200]}")
        return r.stdout

    def k(self, *args, timeout=40):
        return self.correr(self.kubectl + ["-n", "juego"] + list(args), timeout)

    def kj(self, *args):
        return json.loads(self.k(*args, "-o", "json"))

    def api(self, servicio, operacion, **params):
        """Una llamada a la API de AWS (operacion en snake_case, parámetros como en boto3): boto3 en la Lambda, el CLI
        con --cli-input-json (mismos nombres) desde la laptop."""
        return api_aws(self.modo, self.perfil, self.region, servicio, operacion, **params)

    def rcon(self, pod, comando):
        servidor = re.sub(r"-\d+$", "", pod)
        return re.sub(r"§.", "", self.k("exec", pod, "-c", servidor, "--", "rcon-cli", comando, timeout=20))

    def secreto(self, nombre, clave):
        datos = self.kj("get", "secret", nombre)["data"]
        return base64.b64decode(datos[clave]) if clave in datos else None

    # Datos de AWS que no cambian durante el evento (por nombre, como verificar.sh).
    def aws_fijo(self, clave, funcion):
        if clave not in self.cache:
            self.cache[clave] = funcion()
        return self.cache[clave]

    def vpc(self):
        return self.aws_fijo("vpc", lambda: self.api("ec2", "describe_vpcs", Filters=[{"Name": "tag:Name", "Values": [f"mc-{self.nombre}"]}])["Vpcs"][0]["VpcId"])

    def nlb(self):
        return self.aws_fijo("nlb", lambda: self.api("elbv2", "describe_load_balancers", Names=[f"mc-{self.nombre}-juego"])["LoadBalancers"][0])


def api_aws(modo, perfil, region, servicio, operacion, **params):
    if modo == "lambda":
        import boto3
        return getattr(boto3.client(servicio, region_name=region), operacion)(**params)
    comando = ["aws", "--profile", perfil, "--region", region, "--output", "json", servicio, operacion.replace("_", "-")]
    r = subprocess.run(comando + (["--cli-input-json", json.dumps(params)] if params else []), capture_output=True, text=True, timeout=40)
    if r.returncode != 0:
        raise RuntimeError(f"aws {servicio} {operacion}: {r.stderr.strip()[:200]}")
    return json.loads(r.stdout) if r.stdout.strip() else {}


def kubeconfig_lambda(cluster, region):
    """Kubeconfig con un token de EKS (el mismo que arma aws eks get-token: una URL firmada de sts:GetCallerIdentity),
    sin el CLI de aws. https://docs.aws.amazon.com/eks/latest/userguide/cluster-auth.html"""
    import boto3
    from botocore.signers import RequestSigner
    sesion = boto3.session.Session()
    datos = sesion.client("eks", region_name=region).describe_cluster(name=cluster)["cluster"]
    sts = sesion.client("sts", region_name=region)
    firmante = RequestSigner(sts.meta.service_model.service_id, region, "sts", "v4", sesion.get_credentials(), sesion.events)
    url = firmante.generate_presigned_url({
        "method": "GET", "url": f"https://sts.{region}.amazonaws.com/?Action=GetCallerIdentity&Version=2011-06-15",
        "body": {}, "headers": {"x-k8s-aws-id": cluster}, "context": {}}, region_name=region, expires_in=60, operation_name="")
    token = "k8s-aws-v1." + base64.urlsafe_b64encode(url.encode()).decode().rstrip("=")
    return {"apiVersion": "v1", "kind": "Config", "current-context": cluster,
            "clusters": [{"name": cluster, "cluster": {"server": datos["endpoint"], "certificate-authority-data": datos["certificateAuthority"]["data"]}}],
            "users": [{"name": cluster, "user": {"token": token}}],
            "contexts": [{"name": cluster, "context": {"cluster": cluster, "user": cluster}}]}


# ---------------------------------------------------------------------------------------------------------------
# Chequeos: cada uno devuelve (resultado, detalle). resultado: "sana", "rota", "atajo" o "sin_dato" (no se pudo mirar:
# no cambia el estado). Miran la causa; el detalle es para la página de organizadores.

def chequeo_dns_play(e, f):
    zona = compartido("zona_id")
    dominio = compartido("dominio")
    if not zona:
        return "sin_dato", "sin zona DNS (compartido)"
    nombre = f"play.{e.nombre}.{dominio}."
    regs = [r for r in e.api("route53", "list_resource_record_sets", HostedZoneId=zona, StartRecordName=nombre,
                             StartRecordType="A", MaxItems="1")["ResourceRecordSets"]
            if r["Name"] == nombre and r["Type"] == "A"]
    if not regs:
        return "rota", "no hay registro A de play."
    nlb = e.nlb()["DNSName"].lower()
    alias = (regs[0].get("AliasTarget") or {}).get("DNSName", "").lower().rstrip(".")
    if alias:
        # Route 53 guarda el alias a un balanceador con el prefijo dualstack.
        return ("sana", "play. es alias del NLB") if alias.removeprefix("dualstack.") == nlb else ("rota", f"play. apunta a {alias}")
    # Un A común con las IPs del NLB también lleva al juego.
    ips = {r["Value"] for r in regs[0].get("ResourceRecords", [])}
    try:
        del_nlb = {a[4][0] for a in socket.getaddrinfo(nlb, None, socket.AF_INET)}
    except OSError:
        return "sin_dato", f"no se pudo resolver {nlb}"
    return ("sana", "play. con las IPs del NLB") if ips and ips == del_nlb else ("rota", f"play. a {', '.join(sorted(ips))}")


def chequeo_dns_srv(e, f):
    zona = compartido("zona_id")
    dominio = compartido("dominio")
    if not zona:
        return "sin_dato", "sin zona DNS (compartido)"
    nombre = f"_minecraft._tcp.{e.nombre}.{dominio}."
    regs = [r for r in e.api("route53", "list_resource_record_sets", HostedZoneId=zona, StartRecordName=nombre,
                             StartRecordType="SRV", MaxItems="1")["ResourceRecordSets"]
            if r["Name"] == nombre and r["Type"] == "SRV"]
    if not regs:
        return "atajo", "borraron el SRV (se entra solo por play.)"
    valores = [r["Value"].split() for r in regs[0]["ResourceRecords"]]
    puertos = {v[2] for v in valores}
    if puertos != {"25565"}:
        return "rota", f"SRV en {','.join(sorted(puertos))}"
    # El destino también: con el puerto bien y otro nombre (uno sin registro A, como el del equipo sin play.), por la
    # dirección habitual sigue sin entrar nadie (ensayo del 30/10/2026: el cliente seguía quejándose y la secuencia
    # quedaba frenada). Vale play.<equipo> o el NLB del juego.
    validos = {f"play.{e.nombre}.{dominio}"}
    try:
        validos.add(e.nlb()["DNSName"].lower())
    except Exception:
        pass
    destinos = {v[3].rstrip(".").lower() for v in valores}
    return ("sana", "SRV en 25565") if destinos <= validos else ("rota", f"SRV en 25565 hacia {','.join(sorted(destinos))}")


def chequeo_sg_nlb(e, f):
    sgs = e.nlb()["SecurityGroups"]
    reglas = e.api("ec2", "describe_security_group_rules", Filters=[{"Name": "group-id", "Values": sgs}])["SecurityGroupRules"]
    entrada = [r for r in reglas if not r["IsEgress"]]
    abierto = lambda r: r.get("CidrIpv4") == "0.0.0.0/0"
    todo = any(abierto(r) and r["IpProtocol"] == "-1" for r in entrada)
    tcp = any(r["IpProtocol"] == "tcp" and r["FromPort"] <= 25565 <= r["ToPort"] and abierto(r) for r in entrada)
    udp = any(r["IpProtocol"] == "udp" and r["FromPort"] <= 19132 <= r["ToPort"] and abierto(r) for r in entrada)
    if todo:
        return "atajo", "todos los puertos y protocolos abiertos"
    return ("sana", "TCP 25565 y UDP 19132 abiertos") if tcp and udp else ("rota", f"tcp={tcp} udp={udp}")


def chequeo_ruta_nat(e, f):
    vpc = e.vpc()
    tablas = e.api("ec2", "describe_route_tables", Filters=[{"Name": "vpc-id", "Values": [vpc]}])["RouteTables"]
    privadas_rt = [t for t in tablas if any("private" in x["Value"] for x in t.get("Tags", []) if x["Key"] == "Name")]
    ruta_ok = all(any(r.get("DestinationCidrBlock") == "0.0.0.0/0" and r.get("NatGatewayId") for r in t["Routes"]) for t in privadas_rt)
    return ("sana", "ruta 0.0.0.0/0 al NAT en las tablas privadas") if ruta_ok else ("rota", "alguna tabla privada sin ruta al NAT")


def chequeo_nacl_udp(e, f):
    """Una NACL evalúa las reglas de entrada en orden de número y decide la primera que coincide: se busca cuál decide
    para UDP 19132 desde internet (las reglas para un origen acotado no deciden por todo internet)."""
    acls = e.api("ec2", "describe_network_acls", Filters=[{"Name": "vpc-id", "Values": [e.vpc()]}, {"Name": "default", "Values": ["false"]}])["NetworkAcls"]
    privadas = [a for a in acls if any("private" in t["Value"] for t in a.get("Tags", []) if t["Key"] == "Name")]
    def decide(acl):
        for en in sorted((x for x in acl["Entries"] if not x["Egress"]), key=lambda x: x["RuleNumber"]):
            if en.get("CidrBlock") != "0.0.0.0/0":
                continue
            if en["Protocol"] == "-1" or (en["Protocol"] == "17" and en["PortRange"]["From"] <= 19132 <= en["PortRange"]["To"]):
                return en["RuleAction"], en["RuleNumber"]
        return "deny", "*"
    bloquean = [f"regla {n}" for accion, n in map(decide, privadas) if accion != "allow"]
    if not privadas:
        return "sin_dato", "no se encontró la NACL privada"
    return ("rota", "UDP 19132 lo decide un DENY: " + ", ".join(bloquean)) if bloquean else ("sana", "UDP 19132 permitido desde internet")


def chequeo_sg_db(e, f):
    sgs = e.api("ec2", "describe_security_groups", Filters=[{"Name": "group-name", "Values": [f"mc-{e.nombre}-mariadb"]}])["SecurityGroups"]
    if not sgs:
        return "sin_dato", "no está el SG de MariaDB"
    nodos = e.api("eks", "describe_cluster", name=f"mc-{e.nombre}")["cluster"]["resourcesVpcConfig"]["clusterSecurityGroupId"]
    reglas = [r for r in e.api("ec2", "describe_security_group_rules", Filters=[{"Name": "group-id", "Values": [sgs[0]["GroupId"]]}])["SecurityGroupRules"]
              if not r["IsEgress"]]
    cubre = lambda r: r["IpProtocol"] == "-1" or (r["IpProtocol"] == "tcp" and r["FromPort"] <= 3306 <= r["ToPort"])
    if any(cubre(r) and (r.get("CidrIpv4") == "0.0.0.0/0" or r["IpProtocol"] == "-1") for r in reglas):
        return "atajo", "la base quedó abierta a todo (0.0.0.0/0 o todos los puertos)"
    # Desde el SG de los nodos (el arreglo) o desde un rango de la VPC: las dos dejan entrar a los pods.
    if any(cubre(r) and ((r.get("ReferencedGroupInfo") or {}).get("GroupId") == nodos or r.get("CidrIpv4")) for r in reglas):
        return "sana", "TCP 3306 desde los nodos"
    puertos = sorted({f"{r['FromPort']}-{r['ToPort']}" if r["FromPort"] != r["ToPort"] else str(r["FromPort"]) for r in reglas})
    return "rota", f"el SG de MariaDB abre {', '.join(puertos) or 'nada'}"


def chequeo_host_grafana(e, f):
    dominio = compartido("dominio")
    if not dominio:
        return "sin_dato", "sin dominio: Grafana no se publica"
    esperado = f"grafana.{e.nombre}.{dominio}"
    reglas = e.kj("get", "ingress", "grafana", "-n", "monitoreo")["spec"].get("rules") or []
    hosts = [r.get("host") for r in reglas]
    if not hosts or None in hosts:
        return "atajo", "una regla sin host: el ALB manda a Grafana cualquier nombre"
    return ("sana", f"el Ingress pide {esperado}") if hosts == [esperado] else ("rota", f"el Ingress pide {', '.join(hosts)}")


def chequeo_http_mapa(e, f):
    puerto = e.kj("get", "service", "survival-mapa")["spec"]["ports"][0].get("targetPort")
    return ("sana", "el Service del mapa manda al 8100") if puerto in (8100, "mapa") else ("rota", f"el Service del mapa manda al {puerto}")


CHEQUEOS = {k: globals()[f"chequeo_{k.replace('-', '_')}"] for k in CATALOGO}

# ---------------------------------------------------------------------------------------------------------------
_compartido = {}


def compartido(clave):
    # En la Lambda no hay Terraform: el panel pasa la zona y el dominio por variables de entorno.
    if os.environ.get("ZONA_ID") is not None or os.environ.get("DOMINIO") is not None:
        return {"zona_id": os.environ.get("ZONA_ID") or None, "dominio": os.environ.get("DOMINIO") or None}.get(clave)
    if not _compartido:
        try:
            out = subprocess.run(["terraform", f"-chdir={INFRA / 'compartido'}", "output", "-json"], capture_output=True, text=True, timeout=60)
            _compartido.update({k: v["value"] for k, v in json.loads(out.stdout or "{}").items()})
        except Exception:
            _compartido["_error"] = True
    return _compartido.get(clave)


def bucket_estado():
    return os.environ.get("BUCKET_ESTADO") or f"craftech-hackaton-tfstate-{(INFRA / 'cuenta-aws').read_text().strip()}"


def registro_fallas(equipo, modo, perfil):
    """Fallas sembradas de un equipo tal como las escribe fallas.sh: en k3d, el archivo de infra/local; en EKS, el
    registro de S3 (comun.sh: bajar_fallas), en us-east-1 con el estado. Sin registro: {}."""
    if modo == "local":
        archivo = INFRA / "local/fallas.auto.tfvars.json"
        return json.loads(archivo.read_text()).get("fallas", {}) if archivo.exists() else {}
    clave = f"fallas/{equipo}.tfvars.json"
    if modo == "lambda":
        import boto3
        s3 = boto3.client("s3", region_name="us-east-1")
        try:
            return json.loads(s3.get_object(Bucket=bucket_estado(), Key=clave)["Body"].read()).get("fallas", {})
        except s3.exceptions.NoSuchKey:
            return {}
    r = subprocess.run(["aws", "--profile", perfil, "--region", "us-east-1", "s3", "cp", f"s3://{bucket_estado()}/{clave}", "-"],
                       capture_output=True, text=True, timeout=40)
    if r.returncode != 0:
        if "Not Found" in r.stderr or "NoSuchKey" in r.stderr or "does not exist" in r.stderr:
            return {}
        raise RuntimeError(f"registro de fallas de {equipo}: {r.stderr.strip()[:200]}")
    return json.loads(r.stdout).get("fallas", {})


def fallas_sembradas(equipo, modo, perfil=None):
    fallas = registro_fallas(equipo, modo, perfil)
    return {CLAVE_A_FALLA[k]: v for k, v in fallas.items() if k in CLAVE_A_FALLA and v not in (False, None)}


class Almacen:
    """Dónde queda el estado del validador: un archivo al lado del script o, en la Lambda, un ítem de DynamoDB
    (tabla TABLA_ESTADO, clave pk="estado"). Una sola Lambda a la vez escribe (concurrencia reservada 1)."""

    def __init__(self, modo):
        self.tabla = os.environ.get("TABLA_ESTADO") if modo == "lambda" else None
        self.archivo = AQUI / ("estado-local.json" if modo == "local" else "estado.json")

    def cargar(self):
        if self.tabla:
            import boto3
            item = boto3.resource("dynamodb").Table(self.tabla).get_item(Key={"pk": "estado"}).get("Item")
            return json.loads(item["datos"]) if item else None
        return json.loads(self.archivo.read_text()) if self.archivo.exists() else None

    def guardar(self, estado):
        if self.tabla:
            import boto3
            boto3.resource("dynamodb").Table(self.tabla).put_item(Item={"pk": "estado", "datos": json.dumps(estado)})
            return
        tmp = self.archivo.with_suffix(".tmp")
        tmp.write_text(json.dumps(estado, indent=1))
        tmp.replace(self.archivo)


def puntos(d, falla):
    base = CATALOGO[falla][2]
    if d["estado"] == "resuelta":
        return base
    if d["estado"] == "atajo":
        return base // 2
    return 0


def resumen(estado):
    """Tablero: (equipo, logros, fallas, puntos, hora del último logro), del primero al último. Sin nombres de fallas."""
    filas = []
    for n, datos in estado.get("equipos", {}).items():
        fallas = datos["fallas"]
        logros = sum(1 for d in fallas.values() if d["estado"] in ("resuelta", "atajo"))
        pts = sum(puntos(d, f) for f, d in fallas.items())
        ultimo = max((d.get("resuelta_en") or 0 for d in fallas.values()), default=0)
        filas.append((n, logros, len(fallas), pts, ultimo))
    return sorted(filas, key=lambda x: (-x[3], x[4] or 1e12))


def caida(datos, t=None):
    """Panel de costo: (caído ahora, segundos de caída acumulados) de un equipo, sin decir qué falla. Cada falla suma
    desde que es visible hasta que el validador la da por resuelta (o atajo): la plata se frena en el mismo ciclo en que
    el cliente agradece y pide la explicación. Una regresión vuelve a sumar."""
    t = t or ahora()
    caido, total = False, 0.0
    for d in datos.get("fallas", {}).values():
        desde = d.get("visible_desde")
        if not desde:
            continue
        for te, tipo in sorted(d.get("eventos", [])):
            if tipo in ("resuelta", "atajo") and desde is not None:
                total += max(0, te - desde)
                desde = None
            elif tipo == "regresion" and desde is None:
                desde = te
        if desde is None:
            continue
        total += max(0, t - desde)
        caido = True
    return caido, int(total)


class Validador:
    def __init__(self, equipos, modo, perfil, region):
        self.modo, self.perfil = modo, perfil
        self.local = modo == "local"
        self.almacen = Almacen(modo)
        self.estado = self.almacen.cargar() or {"equipos": {}, "inicio": ahora()}
        self.equipos = {n: Equipo(n, modo, perfil, region) for n in equipos}
        self.lock = threading.Lock()
        # Equipos con un pedido de explicación del cliente sin contestar (lo pone cliente.py antes del ciclo): la falla
        # nueva no cuenta como visible hasta que contestan, porque su queja está retenida.
        self.en_espera = {}

    def actualizar_equipo(self, nombre):
        e = self.equipos[nombre]
        datos = self.estado["equipos"].setdefault(nombre, {"fallas": {}})
        if e.error:
            datos["error"] = e.error
            return
        try:
            sembradas = fallas_sembradas(nombre, self.modo, self.perfil)
        except Exception as err:  # sin registro no se sabe qué mirar: este ciclo no cambia nada del equipo
            datos["error"] = str(err)[:160]
            return
        datos.pop("error", None)
        datos["sembradas"] = sorted(sembradas)  # las del registro ahora (la secuencia: secuencia.py)
        for falla, valor in sembradas.items():
            datos["fallas"].setdefault(falla, {"estado": "oculta", "valor": valor, "sembrada": ahora()})
            datos["fallas"][falla]["valor"] = valor
        for falla, d in sorted(datos["fallas"].items()):
            if self.local and falla in FALLAS_AWS:
                continue
            try:
                resultado, detalle = CHEQUEOS[falla](e, d)
            except Exception as err:
                resultado, detalle = "sin_dato", str(err)[:160]
            d["detalle"], d["chequeo"] = detalle, ahora()
            self.transicion(nombre, falla, d, resultado)

    def visible(self, nombre, falla):
        previa = CATALOGO[falla][3]
        fallas = self.estado["equipos"][nombre]["fallas"]
        while previa and previa not in fallas:  # la anterior de la cadena puede no estar sembrada
            previa = CATALOGO[previa][3]
        return previa is None or fallas[previa]["estado"] in ("resuelta", "atajo")

    def transicion(self, nombre, falla, d, resultado):
        t, previo = ahora(), d["estado"]
        if resultado == "sin_dato":
            return
        # Visible desde que se la ve rota: mientras el apply de fallas.sh corre, el chequeo la ve sana y el servicio anda.
        # Y desde que el equipo contesta el pedido de explicación anterior: hasta ahí, la queja está retenida.
        # Solo mientras está rota: arreglada antes de verse, la caída y el cierre esperan a la queja (cliente.py).
        if self.visible(nombre, falla) and not d.get("visible_desde") and resultado == "rota" and not self.en_espera.get(nombre):
            d["visible_desde"] = t
        if resultado in ("sana", "atajo"):
            if previo in ("resuelta", "atajo"):
                return
            # fallas.sh registra la falla antes del apply: sana sin haberse visto rota es que todavía no se aplicó.
            if previo == "oculta" and not d.get("vista_rota"):
                return
            # Arreglada antes de que el equipo la viera (su queja está retenida hasta que contesten la explicación
            # anterior): no cuenta hasta la queja, que pone visible_desde. Así hay pedido de explicación para el jurado.
            if self.visible(nombre, falla) and not d.get("visible_desde"):
                return
            if previo != "verificando" or d.get("tipo_arreglo") != resultado:
                d.update(estado="verificando", verificando_desde=t, tipo_arreglo=resultado)
            if t - d["verificando_desde"] >= (VERIFICACION_S if resultado == "sana" else max(VERIFICACION_S, ATAJO_S)):
                d.update(estado="resuelta" if resultado == "sana" else "atajo", resuelta_en=d.get("resuelta_en") or t)
                d.setdefault("eventos", []).append([t, d["estado"]])
        else:  # rota
            d["vista_rota"] = True
            if previo in ("resuelta", "atajo"):
                d["estado"] = "regresion"
                d.setdefault("eventos", []).append([t, "regresion"])
            elif previo != "regresion":
                d["estado"] = "rota" if self.visible(nombre, falla) else "oculta"

    def puntos(self, d, falla):
        return puntos(d, falla)

    def ciclo(self):
        with ThreadPoolExecutor(max_workers=max(1, len(self.equipos))) as ex:
            list(ex.map(self.actualizar_equipo, self.equipos))
        with self.lock:
            self.estado["ultimo"] = ahora()
            self.almacen.guardar(self.estado)

    def resumen(self):
        return resumen(self.estado)


ESTILO = """
:root{--fondo:#0f1720;--tarjeta:#17222e;--texto:#e8eef4;--suave:#8fa3b5;--acento:#3fb950;--alerta:#f0883e;--error:#f85149}
body{margin:0;background:var(--fondo);color:var(--texto);font:16px/1.4 system-ui,sans-serif;padding:24px}
h1{font-size:2.2rem;margin:0 0 4px}.sub{color:var(--suave);margin-bottom:24px}
.equipo{background:var(--tarjeta);border-radius:12px;padding:18px 22px;margin-bottom:14px;display:grid;
grid-template-columns:1fr auto;gap:8px;align-items:center}.nombre{font-size:1.6rem;font-weight:700}
.pts{font-size:2rem;font-weight:800;color:var(--acento)}.barra{grid-column:1/3;height:14px;background:#0b1118;border-radius:7px;overflow:hidden}
.barra div{height:100%;background:var(--acento)}.logros{color:var(--suave)}
table{border-collapse:collapse;width:100%;font-size:14px}td,th{padding:6px 8px;border-bottom:1px solid #26333f;text-align:left}
.rota,.regresion{color:var(--error)}.verificando{color:var(--alerta)}.resuelta{color:var(--acento)}.atajo{color:#d2a8ff}.oculta{color:var(--suave)}
"""


def pagina(titulo, cuerpo, refresco=15):
    return (f"<!doctype html><html lang='es'><meta charset='utf-8'><meta http-equiv='refresh' content='{refresco}'>"
            f"<meta name='viewport' content='width=device-width,initial-scale=1'><title>{titulo}</title><style>{ESTILO}</style>"
            f"<body>{cuerpo}</body></html>")


def tablero(v):
    filas = v.resumen()
    cuerpo = "<h1>Hackatón: cada error es un logro</h1>"
    cuerpo += f"<div class='sub'>Actualizado {hora(v.estado.get('ultimo'))}. Un arreglo cuenta en el primer chequeo que lo ve sano.</div>"
    for n, logros, total, pts, _ in filas:
        pct = 100 * logros / total if total else 0
        cuerpo += (f"<div class='equipo'><div><div class='nombre'>{html.escape(n)}</div><div class='logros'>{logros} de {total} logros</div></div>"
                   f"<div class='pts'>{pts}</div><div class='barra'><div style='width:{pct:.0f}%'></div></div></div>")
    return pagina("Tablero", cuerpo)


def organizacion(v):
    cuerpo = f"<h1>Detalle (solo organizadores)</h1><div class='sub'>Último chequeo {hora(v.estado.get('ultimo'))}</div>"
    for n, datos in v.estado["equipos"].items():
        cuerpo += f"<h2>{html.escape(n)}</h2><table><tr><th>Falla</th><th>Valor</th><th>Estado</th><th>Visible</th><th>Resuelta</th><th>Min.</th><th>Puntos</th><th>Detalle</th></tr>"
        for f, d in sorted(datos["fallas"].items()):
            minutos = max(0, round((d["resuelta_en"] - d["visible_desde"]) / 60)) if d.get("resuelta_en") and d.get("visible_desde") else ""
            cuerpo += (f"<tr><td>{f.upper()} {html.escape(CATALOGO[f][0])}</td><td>{html.escape(str(d.get('valor')))}</td>"
                       f"<td class='{d['estado']}'>{d['estado']}</td><td>{hora(d.get('visible_desde'))}</td><td>{hora(d.get('resuelta_en'))}</td>"
                       f"<td>{minutos}</td><td>{v.puntos(d, f)}</td><td>{html.escape(d.get('detalle', ''))}</td></tr>")
        cuerpo += "</table>"
    return pagina("Detalle", cuerpo, 30)


def servir(v, puerto):
    class Manejador(BaseHTTPRequestHandler):
        def do_GET(self):
            rutas = {"/": lambda: tablero(v), "/organizacion": lambda: organizacion(v),
                     "/estado.json": lambda: json.dumps(v.estado, indent=1)}
            if self.path not in rutas:
                self.send_error(404)
                return
            with v.lock:
                cuerpo = rutas[self.path]().encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json" if self.path.endswith(".json") else "text/html; charset=utf-8")
            self.end_headers()
            self.wfile.write(cuerpo)

        def log_message(self, *a):
            pass

    # Solo en esta máquina: /organizacion tiene las respuestas.
    ThreadingHTTPServer(("127.0.0.1", puerto), Manejador).serve_forever()


def parsear_equipos(texto):
    """Lista de equipos (formato de equipos.txt; "<equipo>  # baja" conserva su lugar): [(nombre, activo), ...]."""
    salida = []
    for linea in texto.splitlines():
        nombre = linea.split("#")[0].strip()
        if nombre:
            salida.append((nombre, not re.search(r"#\s*baja", linea)))
    return salida


def texto_equipos(modo, perfil):
    """La lista de S3 (comun.sh: registro_equipos), o infra/equipos.txt si S3 no tiene. None si no hay ninguna."""
    if modo == "lambda":
        import boto3
        s3 = boto3.client("s3", region_name="us-east-1")
        try:
            return s3.get_object(Bucket=bucket_estado(), Key="equipos.txt")["Body"].read().decode()
        except s3.exceptions.NoSuchKey:
            return None
    r = subprocess.run(["aws", "--profile", perfil, "--region", "us-east-1", "s3", "cp", f"s3://{bucket_estado()}/equipos.txt", "-"],
                       capture_output=True, text=True, timeout=40)
    if r.returncode == 0:
        return r.stdout
    archivo = INFRA / "equipos.txt"
    return archivo.read_text() if archivo.exists() else None


def equipos_activos(modo, perfil=None):
    if os.environ.get("EQUIPOS"):
        return os.environ["EQUIPOS"].split()
    texto = texto_equipos(modo, perfil)
    if texto is None:
        raise SystemExit("Sin lista de equipos: agregarlos desde el panel o con make equipo-alta (o EQUIPOS=\"a b\")")
    return [n for n, activo in parsear_equipos(texto) if activo]


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--local", action="store_true", help="clúster local (k3d), sin chequeos de AWS")
    p.add_argument("--puerto", type=int, default=8090)
    p.add_argument("--intervalo", type=int, default=60, help="segundos entre chequeos")
    p.add_argument("--una-vez", action="store_true", help="un chequeo y salir (para probar)")
    p.add_argument("--cliente", action="store_true", help="también el cliente simulado (cliente.py): sondas y mensajes en canal.json")
    a = p.parse_args()
    perfil = os.environ.get("AWS_PROFILE", "default")
    region = os.environ.get("AWS_REGION", "sa-east-1")
    v = Validador(["local"] if a.local else equipos_activos("eks", perfil), "local" if a.local else "eks", perfil, region)
    if a.cliente and a.local:
        raise SystemExit("--cliente necesita EKS: sondea los balanceadores de cada equipo")

    def ciclo():
        c = None
        if a.cliente:
            import cliente
            c = cliente.Cliente(v)
            c.empezar()  # las sondas corren mientras el validador chequea
        v.ciclo()
        return c.terminar() if c else None
    if a.una_vez:
        canal = ciclo()
        print(json.dumps({n: {f: [d["estado"], d.get("detalle")] for f, d in x["fallas"].items()} for n, x in v.estado["equipos"].items()}, indent=1, ensure_ascii=False))
        if canal is not None:
            print(json.dumps(canal, indent=1, ensure_ascii=False))
        return
    threading.Thread(target=servir, args=(v, a.puerto), daemon=True).start()
    print(f"Tablero: http://localhost:{a.puerto}/   Detalle: http://localhost:{a.puerto}/organizacion")
    while True:
        inicio = ahora()
        canal = ciclo()
        for n, x in (canal or {}).items():
            for m in x.get("nuevos", []):
                print(f"[{hora(ahora())}] cliente de {n}: {m}")
        time.sleep(max(1, a.intervalo - (ahora() - inicio)))


if __name__ == "__main__":
    main()
