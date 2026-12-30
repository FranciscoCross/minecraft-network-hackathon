import base64, os, sys
# Vista simplificada del servicio de cada equipo: cómo llega el jugador y qué componentes hay. El detalle de red
# y nodos está en arch_equipo.py. Si cambia la infra, actualizar este dibujo. Las bases ya aparecen en RDS y
# ElastiCache, adonde se mudan desde el clúster.
# Se muestra a participantes: sin puerto del SRV, origen del security group, salida a internet ni Grafana detrás del
# ALB (fallas dns-srv, sg-nlb, ruta-nat y host-grafana).
ICON = os.path.join(os.path.dirname(__file__), 'icons/package/icons')
W, H = 1920, 1030
# Para la presentación (presentacion/img/), ESCALA_TEXTO=1.3 agranda la letra sin mover nada más.
ESCALA_TEXTO = float(os.environ.get('ESCALA_TEXTO', '1'))
out = []
def add(s): out.append(s)
def icon(path, cx, cy, s=56):
    data = base64.b64encode(open(os.path.join(ICON, path), 'rb').read()).decode()
    add(f'<image href="data:image/svg+xml;base64,{data}" x="{cx-s/2}" y="{cy-s/2}" width="{s}" height="{s}"/>')
def text(x, y, t, size=13, weight=400, fill='#232F3E', anchor='middle'):
    from xml.sax.saxutils import escape
    if ESCALA_TEXTO != 1:
        size = round(size * ESCALA_TEXTO, 1)
    lines = escape(t).split('\n')
    for i, ln in enumerate(lines):
        add(f'<text x="{x}" y="{y + i*(size+3)}" font-size="{size}" font-weight="{weight}" fill="{fill}" text-anchor="{anchor}">{ln}</text>')
def node(path, cx, cy, label, s=56, size=13):
    icon(path, cx, cy, s)
    text(cx, cy + s/2 + 18, label, size)
def group(x, y, w, h, color, label, gicon=None, dash=False, bg='none', lcolor=None):
    da = ' stroke-dasharray="6 5"' if dash else ''
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{bg}" stroke="{color}" stroke-width="2"{da}/>')
    if gicon:
        icon(gicon, x + 16, y + 16, 32)
        text(x + 40, y + 21, label, 14, 600, lcolor or color, 'start')
    else:
        text(x + 12, y + 21, label, 14, 600, lcolor or color, 'start')
def box(x, y, w, h, color, bg, label, dash=False, size=13, abajo=False):
    da = ' stroke-dasharray="5 4"' if dash else ''
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="{bg}" stroke="{color}" stroke-width="1.5"{da}/>')
    text(x + 14, y + h - 10 if abajo else y + 22, label, size, 700, color, 'start')
def arrow(d, color='#232F3E', dash=False, w=2):
    da = ' stroke-dasharray="7 5"' if dash else ''
    mk = 'arr' if color == '#232F3E' else 'arrG'
    add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{w}"{da} marker-end="url(#{mk})"/>')
def line(d, color='#232F3E', dash=False, w=2):
    da = ' stroke-dasharray="7 5"' if dash else ''
    add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{w}"{da}/>')

add(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Inter, Arial, sans-serif">')
add('<defs>'
    '<marker id="arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#232F3E"/></marker>'
    '<marker id="arrG" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#7D8998"/></marker>'
    '</defs>')
add(f'<rect width="{W}" height="{H}" fill="#FFFFFF"/>')
text(40, 52, 'Arquitectura del servicio', 28, 700, '#232F3E', 'start')
text(40, 82, 'Lo que tiene cada equipo en AWS', 15, 400, '#545B64', 'start')

C = 'resource/AmazonElasticContainerServiceContainer1.svg'

# Internet
group(30, 110, 200, 890, '#7D8998', 'Internet', None, False, '#F7F8F8', '#545B64')
node('resource/Client.svg', 120, 350, 'PC con Java', 56)
node('resource/Mobileclient.svg', 120, 500, 'Celular y consola\ncon Bedrock', 52)
node('resource/User.svg', 120, 760, 'Mapa web\n(navegador)', 52)

# AWS: servicios fuera de la VPC
group(260, 110, 1630, 890, '#232F3E', 'AWS Cloud', 'architecture-group/AWSCloudlogo.svg')
node('architecture-service/AmazonRoute53.svg', 560, 180, 'Route 53 · DNS', 50)
node('architecture-service/AmazonElasticContainerRegistry.svg', 1250, 180, 'ECR · imagen de los servidores', 50)
node('architecture-service/AmazonSimpleStorageService.svg', 1460, 180, 'S3 · mapas y addons', 50)

# VPC
group(290, 270, 1580, 715, '#8C4FFF', 'VPC', 'architecture-group/VirtualprivatecloudVPC.svg')
group(310, 310, 250, 655, '#7AA116', 'Subred pública', 'architecture-group/Publicsubnet.svg', False, '#F2F6E8', '#5B7A10')
node('resource/ElasticLoadBalancingNetworkLoadBalancer.svg', 435, 420, 'NLB', 52)
node('resource/ElasticLoadBalancingApplicationLoadBalancer.svg', 435, 760, 'ALB\nHTTPS', 52)

# Clúster: los nodos y los pods corren en las subredes privadas (salen a internet por el NAT); dos namespaces
group(590, 310, 920, 655, '#00A4A6', 'Subred privada · EKS Auto Mode (nodos y pods)', 'architecture-service/AmazonElasticKubernetesService.svg',
      True, '#F2FAFA', '#007E80')
box(610, 355, 880, 345, '#B85A00', '#FFF8F1', 'namespace juego')
PX = 740
node(C, PX, 420, 'Proxy Velocity\n+ Geyser (Bedrock a Java)', 50)
box(760, 520, 710, 165, '#D9A066', 'none', 'Servidores Paper · un disco EBS cada uno', True, 12.5, True)
SRV = [('Lobby', 840), ('Minijuego', 985), ('Skyblock', 1130), ('PvP', 1275), ('Survival\n+ mapa web', 1420)]
for lab, x in SRV:
    node(C, x, 595, lab, 40)
box(610, 820, 880, 130, '#E7157B', '#FEF1F7', 'namespace monitoreo')
for lab, x in [('Prometheus', 780), ('Grafana', 1045), ('Loki', 1310)]:
    node(C, x, 885, lab, 38)

# Bases
group(1530, 310, 320, 655, '#00A4A6', 'Subred de bases · sin internet', 'architecture-group/Privatesubnet.svg', False, '#E6F6F7', '#007E80')
node('architecture-service/AmazonElastiCache.svg', 1690, 420, 'ElastiCache Valkey', 52)
node('architecture-service/AmazonRDS.svg', 1690, 595, 'RDS MariaDB', 52)

# Flujo del juego: Java por TCP y Bedrock por UDP, los dos al NLB
arrow('M120 322 V180 H528', '#7D8998', True, 1.5)
text(130, 172, 'DNS', 12, 600, '#545B64', 'start')
arrow('M150 350 H272 V410 H407')
text(162, 342, 'TCP 25565', 11.5, 600, '#232F3E', 'start')
arrow('M148 500 H272 V430 H407')
text(162, 492, 'UDP 19132', 11.5, 600, '#232F3E', 'start')
arrow(f'M462 420 H{PX-28}')
# Primero al lobby; después el proxy lo pasa a los demás servidores
arrow(f'M{PX+26} 428 H840 V573')
text(850, 470, 'al entrar', 12, 600, '#232F3E', 'start')
line(f'M{PX+26} 412 H905 V500 H1420', '#232F3E', True, 1.5)
for x in (985, 1130, 1275, 1420):
    arrow(f'M{x} 500 V575', '#232F3E', True, 1.5)
text(915, 490, 'después (NPCs o /server)', 12, 600, '#232F3E', 'start')
arrow('M1470 595 H1661')
arrow(f'M{PX} 394 V340 H1690 V392', '#7D8998', True, 1.5)
# Mapa web (Grafana va por el mismo ALB, pero no se dibuja: es la falla host-grafana)
arrow('M148 760 H405')
arrow('M462 760 H1420 V682')
# Imagen y artefactos que bajan los servidores al arrancar
arrow('M1250 230 V518', '#7D8998', True, 1.5)
arrow('M1460 230 V518', '#7D8998', True, 1.5)
add('</svg>')
open(sys.argv[1], 'w').write('\n'.join(out))
