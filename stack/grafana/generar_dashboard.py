#!/usr/bin/env python3
"""Genera el dashboard "Red Minecraft". Editar acá y volver a correr:

    python3 generar_dashboard.py            # Docker Compose -> dashboards/red-minecraft.json
    python3 generar_dashboard.py k8s DEST   # Kubernetes (EKS o k3d) -> DEST

Las consultas del juego son iguales en los dos: en Kubernetes, el PodMonitor y el ServiceMonitor
dejan las mismas etiquetas (job="paper", servidor, server_host). Cambian las de cAdvisor y los nodos.
"""
import json
import sys
from pathlib import Path

PERFIL = sys.argv[1] if len(sys.argv) > 1 else "compose"
K8S = PERFIL == "k8s"

DS = {"type": "prometheus", "uid": "prometheus"}
if K8S:
    SVC = "container"
    PROY = 'namespace="juego",container!="",container!="POD"'
    JUEGO = f'{PROY},container!~".*mc-backup|mc-monitor|artefactos"'
    RED = 'namespace="juego",pod!=""'
    RED_POR = "pod"
else:
    SVC = "container_label_com_docker_compose_service"
    PROY = 'container_label_com_docker_compose_project="mcnet"'
    JUEGO = f'{PROY},{SVC}=~"proxy|lobby|minijuego|survival|skyblock"'
    RED = JUEGO
    RED_POR = SVC
NUCLEOS = 'count(node_cpu_seconds_total{mode="idle"})'
# Disco raíz. En k3d los nodos son contenedores sin "/" propio: /etc/hostname es el disco de la máquina.
RAIZ = 'mountpoint=~"/|/etc/hostname"' if K8S else 'mountpoint="/"'


def mem_sobre_limite(sel):
    """Memoria usada sobre el límite del contenedor (en Kubernetes, el límite sale de kube-state-metrics:
    kube-prometheus-stack descarta las métricas container_spec_* de cAdvisor)."""
    if K8S:
        return (f"100 * sum by (container) (container_memory_working_set_bytes{{{sel}}})"
                ' / sum by (container) (kube_pod_container_resource_limits{namespace="juego",resource="memory"})')
    return f"100 * container_memory_working_set_bytes{{{sel}}} / (container_spec_memory_limit_bytes{{{sel}}} > 0)"
CPU_LIMITE = (f"100 * sum by ({SVC}) (rate(container_cpu_usage_seconds_total{{{JUEGO}}}[1m]))"
              + (' / sum by (container) (kube_pod_container_resource_limits{namespace="juego",resource="cpu"})' if K8S else
                 f" / sum by ({SVC}) (container_spec_cpu_quota{{{JUEGO}}} / container_spec_cpu_period{{{JUEGO}}})"))
FRENADO = (f"100 * sum by ({SVC}) (rate(container_cpu_cfs_throttled_periods_total{{{JUEGO}}}[1m]))"
           f" / sum by ({SVC}) (rate(container_cpu_cfs_periods_total{{{JUEGO}}}[1m]))")

paneles = []
y = 0
_id = 0


def nuevo_id():
    global _id
    _id += 1
    return _id


def fila(titulo):
    global y
    paneles.append({"id": nuevo_id(), "type": "row", "title": titulo, "collapsed": False,
                    "gridPos": {"x": 0, "y": y, "w": 24, "h": 1}, "panels": []})
    y += 1


def umbrales(*pasos):
    """pasos: (color, valor) con el primero en None."""
    return {"mode": "absolute", "steps": [{"color": c, "value": v} for c, v in pasos]}


def panel(tipo, titulo, consultas, x, w, h, unidad="short", umbral=None, extra=None,
          opciones=None, descripcion=None, linea_umbral=False, minimo=None, maximo=None, decimales=None):
    defaults = {"unit": unidad}
    if umbral:
        defaults["thresholds"] = umbral
        defaults["color"] = {"mode": "thresholds"} if tipo in ("stat", "gauge", "bargauge") else {"mode": "palette-classic"}
    if minimo is not None:
        defaults["min"] = minimo
    if maximo is not None:
        defaults["max"] = maximo
    if decimales is not None:
        defaults["decimals"] = decimales
    if tipo == "timeseries":
        defaults["custom"] = {"lineWidth": 2, "fillOpacity": 12, "gradientMode": "opacity", "showPoints": "never",
                              "thresholdsStyle": {"mode": "line+area" if linea_umbral else "off"}}
    if extra:
        defaults.update(extra)
    p = {
        "id": nuevo_id(), "type": tipo, "title": titulo, "datasource": DS,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "fieldConfig": {"defaults": defaults, "overrides": []},
        "targets": [{"refId": chr(65 + i), "datasource": DS, "expr": e, "legendFormat": l}
                    for i, (e, l) in enumerate(consultas)],
        "options": opciones or {},
    }
    if descripcion:
        p["description"] = descripcion
    paneles.append(p)


def stat(titulo, expr, x, unidad="short", umbral=None, decimales=None, descripcion=None):
    panel("stat", titulo, [(expr, "")], x, 4, 4, unidad, umbral, decimales=decimales, descripcion=descripcion,
          opciones={"colorMode": "background", "graphMode": "area", "textMode": "value",
                    "reduceOptions": {"calcs": ["lastNotNull"]}})


def serie(titulo, consultas, x, w, unidad="short", umbral=None, linea_umbral=False, h=8, **kw):
    panel("timeseries", titulo, consultas, x, w, h, unidad, umbral, linea_umbral=linea_umbral,
          opciones={"legend": {"displayMode": "list", "placement": "bottom"},
                    "tooltip": {"mode": "multi", "sort": "desc"}}, **kw)


def barras(titulo, expr, leyenda, x, w, h, unidad="percent", umbral=None, maximo=None, decimales=0, descripcion=None):
    panel("bargauge", titulo, [(expr, leyenda)], x, w, h, unidad,
          umbral or umbrales(("green", None), ("orange", 60), ("red", 90)), minimo=0, maximo=maximo,
          decimales=decimales, descripcion=descripcion,
          opciones={"orientation": "horizontal", "displayMode": "gradient", "showUnfilled": True,
                    "valueMode": "color", "namePlacement": "left",
                    "reduceOptions": {"calcs": ["lastNotNull"]}})


def estados(titulo, consultas, x, w, h, ok="Responde", mal="No responde"):
    panel("state-timeline", titulo, consultas, x, w, h,
          extra={"mappings": [{"type": "value", "options": {
              "1": {"text": ok, "color": "green", "index": 0},
              "0": {"text": mal, "color": "red", "index": 1}}}],
              "color": {"mode": "thresholds"},
              "thresholds": umbrales(("red", None), ("green", 1))},
          opciones={"showValue": "never", "mergeValues": True, "rowHeight": 0.8,
                    "legend": {"showLegend": False}})


# ---------------------------------------------------------------- Resumen
fila("Resumen")
stat("Jugadores en la red", 'sum(minecraft_status_players_online_count{server_host="proxy"})', 0,
     umbral=umbrales(("blue", None)), descripcion="Conectados al proxy Velocity")
stat("Servidores que responden (de 5)", "sum(minecraft_status_healthy)", 4,
     umbral=umbrales(("red", None), ("orange", 4), ("green", 5)))
stat("TPS más bajo", "min(mc_tps)", 8, umbral=umbrales(("red", None), ("orange", 18), ("green", 19.5)), decimales=1,
     descripcion="20 es lo normal; por debajo de 18 el juego se nota lento")
stat("Peor tick (ms)", "max(mc_tick_duration_max) / 1e6", 12, "ms",
     umbrales(("green", None), ("orange", 40), ("red", 50)), decimales=1,
     descripcion="Un tick que tarda más de 50 ms baja el TPS")
stat("Reinicios de contenedores (15 min)",
     f"sum(changes(container_start_time_seconds{{{PROY}}}[15m])) or vector(0)", 16,
     umbral=umbrales(("green", None), ("red", 1)))
stat("Disco usado (peor nodo)" if K8S else "Disco usado",
     f'max(100 - 100 * node_filesystem_avail_bytes{{{RAIZ}}} / node_filesystem_size_bytes{{{RAIZ}}})', 20,
     "percent", umbrales(("green", None), ("orange", 80), ("red", 95)), decimales=0)
y += 4

# ---------------------------------------------------------------- Saturación
fila("Saturación por servidor")
barras("Presupuesto del tick usado", "100 * mc_tick_duration_average / 5e7", "{{servidor}}", 0, 8, 7, maximo=100,
       descripcion="Cada tick tiene 50 ms y corre en un solo hilo. Cerca de 100 %, el servidor ya no llega a 20 TPS "
                   "aunque la máquina tenga CPU libre")
barras("CPU sobre su límite", CPU_LIMITE, f"{{{{{SVC}}}}}", 8, 8, 7, maximo=100,
       umbral=umbrales(("green", None), ("orange", 70), ("red", 90)),
       descripcion="CPU usada sobre la cuota del contenedor (CPUS_SERVIDOR). En 100 % el kernel lo frena")
barras("Memoria sobre el límite del contenedor",
       mem_sobre_limite(JUEGO),
       f"{{{{{SVC}}}}}", 16, 8, 7, maximo=100, umbral=umbrales(("green", None), ("orange", 80), ("red", 90)))
y += 7
barras("Tiempo frenado por el límite de CPU", FRENADO, f"{{{{{SVC}}}}}", 0, 8, 8, maximo=100,
       umbral=umbrales(("green", None), ("orange", 10), ("red", 25)),
       descripcion="Porcentaje de intervalos de 100 ms en los que el contenedor agotó su cuota y tuvo que esperar. "
                   "Alto durante el arranque es normal; alto jugando = servidor saturado")
serie("Tiempo frenado en el tiempo", [(FRENADO, f"{{{{{SVC}}}}}")], 8, 8, "percent",
      umbrales(("transparent", None), ("red", 25)), linea_umbral=True, minimo=0, maximo=100)
serie("CPU sobre su límite en el tiempo", [(CPU_LIMITE, f"{{{{{SVC}}}}}")], 16, 8, "percent",
      umbrales(("transparent", None), ("red", 90)), linea_umbral=True, minimo=0)
y += 8
serie("Presupuesto del tick usado en el tiempo", [("100 * mc_tick_duration_average / 5e7", "{{servidor}}")], 0, 12,
      "percent", umbrales(("transparent", None), ("orange", 60), ("red", 90)), linea_umbral=True, minimo=0)
serie("Parte de la CPU de su nodo que usa cada servidor" if K8S else "Parte de la CPU de la máquina que usa cada servidor",
      [(f"100 * sum by ({SVC}, node) (rate(container_cpu_usage_seconds_total{{{JUEGO}}}[1m]))"
        " / on (node) group_left machine_cpu_cores" if K8S else
        f"100 * sum by ({SVC}) (rate(container_cpu_usage_seconds_total{{{JUEGO}}}[1m]))"
        f" / scalar({NUCLEOS})", f"{{{{{SVC}}}}}")],
      12, 12, "percent", minimo=0, extra={"custom": {"lineWidth": 1, "fillOpacity": 60, "gradientMode": "none",
                                                     "showPoints": "never", "stacking": {"mode": "normal"}}})
y += 8
serie("Hilos de la JVM", [("mc_jvm_threads_current", "{{servidor}}")], 0, 12, minimo=0)
serie("Carga por núcleo de cada nodo", [(
        'node_load1 / on (instance) count by (instance) (node_cpu_seconds_total{mode="idle"})'
        " * on (instance) group_left (nodename) node_uname_info", "{{nodename}} (1 min)")],
      12, 12, umbral=umbrales(("transparent", None), ("red", 1)), linea_umbral=True, minimo=0, decimales=2,
      descripcion="Por encima de 1 hay más trabajo que núcleos: todo se encola")
y += 8

# ---------------------------------------------------------------- Escalado vertical (solo Kubernetes)
if K8S:
    fila("Escalado vertical")
    VPA = "kube_customresource_vpa_recomendacion"
    LIM = 'kube_pod_container_resource_limits{namespace="juego"'
    serie("Memoria: límite actual y recomendación del VPA",
          [(f'max by (container) ({LIM},resource="memory",container!~".*mc-backup"}})', "{{container}} límite"),
           (f'max by (container) ({VPA}{{namespace="juego",resource="memory",container!~".*mc-backup"}})', "{{container}} VPA")],
          0, 8, "bytes", minimo=0,
          descripcion="Si la recomendación pasa el límite del perfil, toca el perfil siguiente. Con la CPU frenada, "
                      "el VPA subestima: mirar también el tick")
    serie("CPU: límite actual y recomendación del VPA",
          [(f'max by (container) ({LIM},resource="cpu",container!~".*mc-backup"}})', "{{container}} límite"),
           (f'max by (container) ({VPA}{{namespace="juego",resource="cpu",container!~".*mc-backup"}})', "{{container}} VPA")],
          8, 8, minimo=0, decimales=2)
    serie("Heap usado (alerta de escalado en 85 %)",
          [('100 * (sum by (servidor) (mc_jvm_memory{type="allocated"}) - sum by (servidor) (mc_jvm_memory{type="free"}))'
            ' / sum by (servidor) (mc_jvm_memory{type="max"})', "{{servidor}}")],
          16, 8, "percent", umbrales(("transparent", None), ("orange", 85)), linea_umbral=True, minimo=0, maximo=100,
          descripcion="El heap sube y baja con el recolector de basura: importa si se queda arriba de 85 % varios minutos")
    y += 8

# ---------------------------------------------------------------- Por mundo
fila("Por mundo")
barras("Mundos con más chunks cargados", "topk(10, sum by (servidor, world) (mc_loaded_chunks_total) > 0)",
       "{{servidor}} / {{world}}", 0, 12, 8, unidad="short", umbral=umbrales(("blue", None), ("orange", 1500), ("red", 3000)))
barras("Mundos con más entidades", "topk(10, sum by (servidor, world) (mc_entities_total) > 0)",
       "{{servidor}} / {{world}}", 12, 12, 8, unidad="short", umbral=umbrales(("blue", None), ("orange", 500), ("red", 1500)))
y += 8
serie("Chunks cargados por mundo", [("sum by (servidor, world) (mc_loaded_chunks_total) > 0", "{{servidor}} / {{world}}")],
      0, 8, minimo=0)
serie("Entidades por mundo", [("sum by (servidor, world) (mc_entities_total) > 0", "{{servidor}} / {{world}}")],
      8, 8, minimo=0)
serie("Jugadores por mundo", [("sum by (servidor, world) (mc_players_online_total) > 0", "{{servidor}} / {{world}}")],
      16, 8, minimo=0, decimales=0)
y += 8
serie("Tipos de entidad más numerosos",
      [("topk(8, sum by (servidor, type) (mc_entities_total))", "{{servidor}}: {{type}}")], 0, 24, minimo=0)
y += 8

# ---------------------------------------------------------------- Jugadores
fila("Jugadores")
serie("Jugadores por servidor", [("minecraft_status_players_online_count", "{{server_host}}")], 0, 16, decimales=0)
panel("bargauge", "Ahora", [("minecraft_status_players_online_count", "{{server_host}}")], 16, 8, 8,
      umbral=umbrales(("blue", None)), decimales=0,
      opciones={"orientation": "horizontal", "displayMode": "gradient", "showUnfilled": True,
                "reduceOptions": {"calcs": ["lastNotNull"]}})
y += 8

# ---------------------------------------------------------------- Rendimiento
fila("Rendimiento del juego")
serie("TPS", [("mc_tps", "{{servidor}}")], 0, 8, umbral=umbrales(("red", None), ("transparent", 18)),
      linea_umbral=True, minimo=0, maximo=20.5)
serie("Duración media del tick (MSPT)", [("mc_tick_duration_average / 1e6", "{{servidor}}")], 8, 8, "ms",
      umbrales(("transparent", None), ("red", 50)), linea_umbral=True, minimo=0)
serie("Tick más lento", [("mc_tick_duration_max / 1e6", "{{servidor}}")], 16, 8, "ms",
      umbrales(("transparent", None), ("red", 50)), linea_umbral=True, minimo=0)
y += 8

# ---------------------------------------------------------------- JVM
fila("Memoria de la JVM")
serie("Heap usado sobre el máximo",
      [('100 * (sum by (servidor) (mc_jvm_memory{type="allocated"}) - sum by (servidor) (mc_jvm_memory{type="free"}))'
        ' / sum by (servidor) (mc_jvm_memory{type="max"})', "{{servidor}}")],
      0, 8, "percent", umbrales(("transparent", None), ("red", 90)), linea_umbral=True, minimo=0, maximo=100)
serie("Heap usado",
      [('sum by (servidor) (mc_jvm_memory{type="allocated"}) - sum by (servidor) (mc_jvm_memory{type="free"})',
        "{{servidor}}")], 8, 8, "bytes", minimo=0)
serie("Tiempo en recolección de basura", [("sum by (servidor) (rate(mc_jvm_gc_collection_seconds_sum[1m]))",
                                            "{{servidor}}")], 16, 8, "s", minimo=0)
y += 8

# ---------------------------------------------------------------- Mundo
fila("Mundo")
serie("Chunks cargados", [("sum by (servidor) (mc_loaded_chunks_total)", "{{servidor}}")], 0, 8, minimo=0)
serie("Entidades", [("sum by (servidor) (mc_entities_total)", "{{servidor}}")], 8, 8, minimo=0,
      descripcion="Si sube sin parar y vuelve después de limpiar, algo las está generando")
serie("Tamaño del mundo en disco", [("sum by (servidor) (mc_world_size)", "{{servidor}}")], 16, 8, "bytes")
y += 8

# ---------------------------------------------------------------- Disponibilidad
fila("Disponibilidad")
estados("¿Responde al ping del protocolo?", [("minecraft_status_healthy", "{{server_host}}")], 0, 24, 6)
y += 6
serie("Tiempo de respuesta", [("minecraft_status_response_time_seconds * 1000", "{{server_host}}")], 0, 12, "ms",
      minimo=0)
estados("¿Prometheus llega a cada exportador?", [("up", "{{job}} {{servidor}}")], 12, 12, 8, ok="Arriba", mal="Caído")
y += 8

# ---------------------------------------------------------------- Contenedores
fila("Contenedores")
serie("Memoria usada sobre el límite",
      [(mem_sobre_limite(PROY),
        f"{{{{{SVC}}}}}")],
      0, 12, "percent", umbrales(("transparent", None), ("red", 90)), linea_umbral=True, minimo=0, maximo=110,
      descripcion="Si llega al 100 %, el kernel mata el contenedor (OOM)")
serie("CPU por contenedor (núcleos)",
      [(f"sum by ({SVC}) (rate(container_cpu_usage_seconds_total{{{PROY}}}[1m]))", f"{{{{{SVC}}}}}")],
      12, 12, minimo=0)
y += 8
panel("bargauge", "Reinicios (última hora)",
      [(f"sum by ({SVC}) (changes(container_start_time_seconds{{{PROY}}}[1h]))", f"{{{{{SVC}}}}}")],
      0, 12, 8, umbral=umbrales(("green", None), ("red", 1)), decimales=0,
      opciones={"orientation": "horizontal", "displayMode": "basic", "showUnfilled": True,
                "reduceOptions": {"calcs": ["lastNotNull"]}})
panel("bargauge", "Contenedores terminados por falta de memoria (última hora)",
      [(f"sum by ({SVC}) (increase(container_oom_events_total{{{PROY}}}[1h]))", f"{{{{{SVC}}}}}")],
      12, 12, 8, umbral=umbrales(("green", None), ("red", 1)), decimales=0,
      opciones={"orientation": "horizontal", "displayMode": "basic", "showUnfilled": True,
                "reduceOptions": {"calcs": ["lastNotNull"]}})
y += 8

# ---------------------------------------------------------------- Red y disco
fila("Red y disco por contenedor")
serie("Red: recibe (+) y envía (−)",
      [(f"sum by ({RED_POR}) (rate(container_network_receive_bytes_total{{{RED}}}[1m]))", f"{{{{{RED_POR}}}}} recibe"),
       (f"-sum by ({RED_POR}) (rate(container_network_transmit_bytes_total{{{RED}}}[1m]))", f"{{{{{RED_POR}}}}} envía")],
      0, 12, "Bps")
serie("Disco: escribe (+) y lee (−)",
      [(f"sum by ({SVC}) (rate(container_fs_writes_bytes_total{{{JUEGO}}}[1m]))", f"{{{{{SVC}}}}} escribe"),
       (f"-sum by ({SVC}) (rate(container_fs_reads_bytes_total{{{JUEGO}}}[1m]))", f"{{{{{SVC}}}}} lee")],
      12, 12, "Bps")
y += 8

# ---------------------------------------------------------------- Host
POR_NODO = " * on (instance) group_left (nodename) node_uname_info"
fila("Nodos" if K8S else "Máquina")
if K8S:
    panel("table", "Qué servidor corre en cada nodo", [('kube_pod_info{namespace="juego"}', "")], 0, 24, 6,
          opciones={"showHeader": True},
          extra={"custom": {"align": "auto"}})
    paneles[-1]["targets"][0].update({"format": "table", "instant": True})
    paneles[-1]["transformations"] = [{"id": "organize", "options": {
        "excludeByName": {"Time": True, "Value": True, "__name__": True, "job": True, "instance": True,
                          "endpoint": True, "service": True, "uid": True, "host_ip": True, "host_network": True,
                          "created_by_kind": True, "priority_class": True, "container": True, "namespace": True},
        "renameByName": {"pod": "Pod", "node": "Nodo", "pod_ip": "IP del pod", "created_by_name": "Creado por"}}}]
    y += 6
serie("CPU", [('100 * (1 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[1m])))' + POR_NODO,
               "{{nodename}}")], 0, 8, "percent", minimo=0, maximo=100)
serie("Memoria", [("100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)" + POR_NODO,
                   "{{nodename}}")], 8, 8, "percent", minimo=0, maximo=100)
serie("Disco /", [(f'max by (instance) (100 - 100 * node_filesystem_avail_bytes{{{RAIZ}}} / node_filesystem_size_bytes{{{RAIZ}}})'
                   + POR_NODO, "{{nodename}}")], 16, 8, "percent", umbrales(("transparent", None), ("red", 95)),
      linea_umbral=True, minimo=0, maximo=100)
y += 8

if K8S:
    LOKI = {"type": "loki", "uid": "loki"}

    def logs(titulo, expr, x, w, h, descripcion=None):
        p = {"id": nuevo_id(), "type": "logs", "title": titulo, "datasource": LOKI,
             "gridPos": {"x": x, "y": y, "w": w, "h": h},
             "targets": [{"refId": "A", "datasource": LOKI, "expr": expr}],
             "options": {"showTime": True, "wrapLogMessage": True, "sortOrder": "Descending",
                         "enableLogDetails": True, "dedupStrategy": "none"}}
        if descripcion:
            p["description"] = descripcion
        paneles.append(p)

    fila("Servicios y logs")
    estados("Bedrock (Geyser, UDP)", [('max(minecraft_status_healthy{server_host="proxy-bedrock"})', "Bedrock")], 0, 6, 4)
    paneles[-1]["description"] = "Ping de Bedrock por UDP 19132 al Service del proxy, desde mc-monitor."
    estados("Base de datos (MariaDB)", [('max(kube_statefulset_status_replicas_ready{namespace="juego",statefulset="mariadb"})', "MariaDB")],
            6, 6, 4, ok="Lista", mal="Caída")
    paneles[-1]["description"] = "LuckPerms la usa para rangos y permisos en todos los servidores."
    estados("Mapa web (BlueMap en survival)", [('max(kube_pod_container_status_ready{namespace="juego",container="survival"})', "Mapa")],
            12, 6, 4, ok="Arriba", mal="Caído")
    paneles[-1]["description"] = "El mapa lo sirve el propio survival en el puerto 8100: si el survival cae, el mapa también."
    stat("Errores en logs (15 min)", 'sum(count_over_time({namespace="juego"} |~ "(?i)(error|exception)" [15m])) or vector(0)',
         18, umbral=umbrales(("green", None), ("orange", 1), ("red", 20)))
    paneles[-1]["datasource"] = LOKI
    paneles[-1]["targets"][0]["datasource"] = LOKI
    y += 4
    logs("Advertencias y errores", '{namespace="juego"} |~ "(?i)(warn|error|exception)"', 0, 24, 9,
         "Todas las líneas con WARN, ERROR o excepciones de todos los contenedores del juego.")
    y += 9
    logs("Logs de $servidor", '{namespace="juego", servidor=~"$servidor"}', 0, 24, 12,
         "Elegir el servidor arriba. El proxy no tiene etiqueta servidor: está en el panel de arriba y en Explore.")
    y += 12

dashboard = {
    "uid": "red-minecraft",
    "title": "Red Minecraft",
    "description": "Jugadores, rendimiento, memoria, disponibilidad y contenedores de la red",
    "tags": ["minecraft"],
    "schemaVersion": 39,
    "editable": True,
    "graphTooltip": 1,
    "refresh": "5s",
    "time": {"from": "now-15m", "to": "now"},
    "links": [{"title": "Node Exporter Full", "type": "link", "url": "/d/node-exporter-full", "icon": "dashboard"}],
    "panels": paneles,
}
if K8S:
    dashboard["templating"] = {"list": [{
        "name": "servidor", "label": "Servidor (logs)", "type": "query",
        "datasource": {"type": "loki", "uid": "loki"},
        "query": {"label": "servidor", "stream": "", "type": 1}, "definition": "label_values(servidor)",
        "refresh": 2, "includeAll": True, "multi": True, "current": {"text": "All", "value": "$__all"}}]}

destino = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).parent / "dashboards" / "red-minecraft.json"
destino.write_text(json.dumps(dashboard, ensure_ascii=False, indent=2) + "\n")
print(f"{destino} ({len(paneles)} paneles)")
