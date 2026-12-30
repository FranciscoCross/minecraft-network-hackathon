import base64, os, sys
ICON = os.path.join(os.path.dirname(__file__), 'icons/package/icons')
W, H = 1920, 1470
out = []
def add(s): out.append(s)
def icon(path, cx, cy, s=56):
    data = base64.b64encode(open(os.path.join(ICON, path), 'rb').read()).decode()
    add(f'<image href="data:image/svg+xml;base64,{data}" x="{cx-s/2}" y="{cy-s/2}" width="{s}" height="{s}"/>')
def text(x, y, t, size=13, weight=400, fill='#232F3E', anchor='middle'):
    from xml.sax.saxutils import escape
    lines = escape(t).split('\n')
    for i, ln in enumerate(lines):
        add(f'<text x="{x}" y="{y + i*(size+3)}" font-size="{size}" font-weight="{weight}" fill="{fill}" text-anchor="{anchor}">{ln}</text>')
def node(path, cx, cy, label, s=56, size=13):
    icon(path, cx, cy, s)
    text(cx, cy + s/2 + 17, label, size)
def group(x, y, w, h, color, label, gicon=None, dash=False, bg='none', lcolor=None):
    da = ' stroke-dasharray="6 5"' if dash else ''
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{bg}" stroke="{color}" stroke-width="2"{da}/>')
    if gicon:
        icon(gicon, x + 16, y + 16, 32)
        text(x + 40, y + 21, label, 14, 600, lcolor or color, 'start')
    else:
        text(x + 12, y + 21, label, 14, 600, lcolor or color, 'start')
def arrow(d, color='#232F3E', dash=False, w=2):
    da = ' stroke-dasharray="7 5"' if dash else ''
    mk = 'arr' if color == '#232F3E' else ('arrR' if color == '#D13212' else 'arrG')
    add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{w}"{da} marker-end="url(#{mk})"/>')
def badge(x, y, n, color='#232F3E'):
    add(f'<circle cx="{x}" cy="{y}" r="13" fill="{color}"/>')
    text(x, y + 5, str(n), 14, 700, '#fff')

add(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Inter, Arial, sans-serif">')
add('<defs>'
    '<marker id="arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#232F3E"/></marker>'
    '<marker id="arrR" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#D13212"/></marker>'
    '<marker id="arrG" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#7D8998"/></marker>'
    '</defs>')
add(f'<rect width="{W}" height="{H}" fill="#FFFFFF"/>')
text(40, 52, 'Red Minecraft en AWS · arquitectura de referencia', 28, 700, '#232F3E', 'start')
text(40, 82, 'Cliente ficticio de la hackatón de Craftech · us-east-1 · 3 zonas de disponibilidad · cifras y nombres a validar', 15, 400, '#545B64', 'start')

# Internet zone
group(30, 110, 230, 1150, '#7D8998', 'Internet', None, False, '#F7F8F8', '#545B64')
node('resource/Users.svg', 145, 300, 'Jugadores\n(cliente Java)', 64)
add('<rect x="60" y="660" width="170" height="90" rx="6" fill="#FFFFFF" stroke="#7D8998" stroke-width="1.5"/>')
icon('resource/Internet.svg', 145, 690, 40)
text(145, 732, 'Mojang · autenticación', 12.5, 600)

# AWS Cloud
group(285, 110, 1605, 1150, '#232F3E', 'AWS Cloud', 'architecture-group/AWSCloudlogo.svg')
node('architecture-service/AmazonRoute53.svg', 440, 200, 'Route 53\nplay.<dominio> + SRV')
node('architecture-service/AWSShield.svg', 640, 200, 'Shield Standard\n(incluido)')

# Region
group(310, 280, 1560, 965, '#00A4A6', 'Región us-east-1', 'architecture-group/Region.svg', True)
# VPC
group(335, 330, 1155, 900, '#8C4FFF', 'VPC (CIDR /16 a definir)', 'architecture-group/VirtualprivatecloudVPC.svg')
# AZs
AZ = [('A', 360), ('B', 735), ('C', 1110)]
AW = 360
X = {n: x for n, x in AZ}
cx = {n: x + AW/2 for n, x in AZ}
for name, x in AZ:
    add(f'<rect x="{x}" y="380" width="{AW}" height="835" fill="none" stroke="#147EBA" stroke-width="2" stroke-dasharray="6 5"/>')
    text(x + 14, 400, f'Zona de disponibilidad {name}', 13.5, 600, '#147EBA', 'start')
    rows = [(415, 130, '#7AA116', '#F2F6E8', 'Subred pública', 'architecture-group/Publicsubnet.svg'),
            (575, 125, '#00A4A6', '#E6F6F7', 'Privada · proxy', 'architecture-group/Privatesubnet.svg'),
            (715, 270, '#00A4A6', '#E6F6F7', 'Privada · juego', 'architecture-group/Privatesubnet.svg'),
            (1015, 185, '#00A4A6', '#E6F6F7', 'Privada · datos', 'architecture-group/Privatesubnet.svg')]
    for y, h, c, bg, lab, gi in rows:
        add(f'<rect x="{x+12}" y="{y}" width="{AW-24}" height="{h}" fill="{bg}" stroke="{c}" stroke-width="1.5"/>')
        icon(gi, x + 12 + 13, y + 13, 26)
        text(x + 12 + 32, y + 18, lab, 12.5, 600, c if c != '#00A4A6' else '#007E80', 'start')

# NAT per AZ (left side of public subnet)
NATX = {'A': X['A'] + 270, 'B': X['B'] + 80, 'C': X['C'] + 270}
for n in 'ABC':
    node('resource/AmazonVPCNATGateway.svg', NATX[n], 475, 'NAT Gateway', 44, 12)
# NLB in AZ B (right side), IGW above it on the VPC border
NLBX, NLBY = X['B'] + 265, 472
node('resource/ElasticLoadBalancingNetworkLoadBalancer.svg', NLBX, NLBY, 'Network Load Balancer\nTCP 25565 · 3 zonas', 52, 12)
IGW = (NLBX, 330)
icon('resource/AmazonVPCInternetGateway.svg', IGW[0], IGW[1], 48)
text(IGW[0] + 30, 300, 'Internet Gateway', 12.5, 600, '#232F3E', 'start')

# EKS cluster boundary
add('<rect x="350" y="567" width="1125" height="433" fill="none" stroke="#ED7100" stroke-width="2.5" stroke-dasharray="10 6"/>')
add('<rect x="1148" y="989" width="318" height="22" fill="#FFFFFF"/>')
icon('architecture-service/AmazonElasticKubernetesService.svg', 1166, 1000, 22)
text(1182, 1005, 'Clúster EKS · Agones · Karpenter', 13, 700, '#ED7100', 'start')

# Proxy row
for n in 'ABC':
    icon('resource/AmazonElasticContainerServiceContainer1.svg', cx[n], 640, 44)
    text(cx[n] - 30, 645, 'Proxy Velocity', 12, 400, '#232F3E', 'end')

# Game row
C = 'resource/AmazonElasticContainerServiceContainer1.svg'
gy = 790
pods = {'A': ['Lobby', 'Minijuegos', 'Survival'], 'B': ['Lobby', 'Minijuegos', 'Survival'], 'C': ['Lobby', 'Minijuegos', 'Prometheus\nGrafana']}
for n in 'ABC':
    for i, lab in enumerate(pods[n]):
        node(C, cx[n] + (i - 1) * 110, gy, lab, 40, 12)
    text(X[n] + 26, 955, 'Nodos EC2', 11.5, 600, '#545B64', 'start')
    text(X[n] + 26, 970, 'on-demand y Spot', 11.5, 400, '#545B64', 'start')
for n in 'AB':
    node('resource/AmazonElasticBlockStoreVolumegp3.svg', cx[n] + 110, 885, 'EBS gp3', 36, 11.5)

# Data row
node('architecture-service/AmazonRDS.svg', cx['A'], 1090, 'RDS primaria\npermisos y rangos', 52, 12)
node('architecture-service/AmazonRDS.svg', cx['B'], 1090, 'RDS standby\n(Multi-AZ)', 52, 12)
node('architecture-service/AmazonElastiCache.svg', cx['C'], 1090, 'ElastiCache Redis\nsincronización', 52, 12)
arrow(f"M{cx['A']+30} 1090 H{cx['B']-32}", '#7D8998', True, 1.5)

# Regional services column
RX = 1680
group(1515, 330, 330, 900, '#7D8998', 'Servicios regionales', None, True, 'none', '#545B64')
node('architecture-service/AmazonSimpleStorageService.svg', RX, 430, 'S3 · respaldos de mundos', 52, 12.5)
node('architecture-service/AmazonElasticContainerRegistry.svg', RX, 560, 'ECR · imágenes de servidor', 52, 12.5)
node('architecture-service/AWSSecretsManager.svg', RX, 690, 'Secrets Manager\nRCON, Velocity, base', 52, 12.5)
node('architecture-service/AmazonCloudWatch.svg', RX, 840, 'CloudWatch\nlogs y métricas del NLB', 52, 12.5)
node('architecture-service/AWSSystemsManager.svg', RX, 990, 'Systems Manager\nacceso a nodos sin SSH', 52, 12.5)
node('architecture-service/AmazonElasticBlockStore.svg', RX, 1125, 'Data Lifecycle Manager\nsnapshots de EBS', 44, 12.5)

# Flows
# 1 DNS
arrow('M175 280 C 250 230, 330 205, 404 202')
badge(285, 228, 1)
# 2 player -> IGW -> NLB
arrow(f'M180 309 H{IGW[0]-26}')
arrow(f'M{IGW[0]} {IGW[1]+25} V{NLBY-28}')
badge(600, 309, 2)
# 3 NLB -> bus -> proxies
add(f'<path d="M{NLBX-27} {NLBY} H{cx["B"]} V560" fill="none" stroke="#232F3E" stroke-width="2"/>')
add(f'<path d="M{cx["A"]} 560 H{cx["C"]}" fill="none" stroke="#232F3E" stroke-width="2"/>')
for n in 'ABC':
    arrow(f'M{cx[n]} 560 V616')
badge(cx['B'] - 24, 540, 3)
# 4 proxy -> game
for n in 'ABC':
    arrow(f'M{cx[n]} 663 V768')
badge(cx['A'] - 24, 708, 4)
# 5 auth: proxy A -> NAT A -> IGW -> Mojang
arrow(f"M{cx['A']+23} 640 H{NATX['A']+60} V475 H{NATX['A']+24}", '#D13212', True)
arrow(f"M{NATX['A']} 452 V366 H{IGW[0]-12} V356", '#D13212', True)
arrow(f"M{IGW[0]-26} 322 H272 V690 H232", '#D13212', True)
badge(NATX['A'] + 60, 600, 5, '#D13212')
# 6 game -> data
arrow(f"M{cx['A']} 850 V1062")
arrow(f"M{cx['C']} 850 V1062")
badge(cx['A'] + 22, 1040, 6)
# 7 to regional services
arrow('M1478 760 H1625', '#7D8998', True, 1.5)
badge(1550, 742, 7, '#7D8998')

# Legend
LY = 1290
add(f'<rect x="30" y="{LY}" width="1860" height="160" fill="#F7F8F8" stroke="#D5DBDB"/>')
text(50, LY + 30, 'Recorrido', 15, 700, '#232F3E', 'start')
steps = [
 '1  El jugador resuelve play.<dominio> o el SRV _minecraft._tcp.<dominio> en Route 53.',
 '2  Abre TCP 25565 contra el NLB a través del Internet Gateway; Shield Standard protege la entrada.',
 '3  El NLB reparte entre proxies Velocity en las 3 zonas (proxy protocol v2, security group propio).',
 '4  Velocity manda al jugador al lobby y de ahí a minijuegos o survival (pods de Agones en EKS).',
 '5  Velocity autentica la cuenta contra Mojang saliendo por el NAT Gateway (línea roja).',
 '6  Los servidores leen permisos de RDS (Multi-AZ) y sincronizan cambios por Redis.',
 '7  Respaldos a S3, imágenes desde ECR, secretos de Secrets Manager, logs y métricas a CloudWatch.',
]
for i, s in enumerate(steps):
    col = 0 if i < 4 else 1
    row = i if i < 4 else i - 4
    text(50 + col * 930, LY + 60 + row * 25, s, 13.5, 400, '#232F3E', 'start')
add('</svg>')
open(sys.argv[1], 'w').write('\n'.join(out))
