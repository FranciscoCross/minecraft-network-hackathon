import base64, os, sys
# Lo que despliega infra/ para cada equipo (infra/equipo). Si cambia la infra, actualizar este dibujo.
# Sin fallas marcadas: la imagen se puede mostrar a participantes.
ICON = os.path.join(os.path.dirname(__file__), 'icons/package/icons')
W, H = 1920, 1480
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
def line(d, color='#232F3E', dash=False, w=2):
    da = ' stroke-dasharray="7 5"' if dash else ''
    add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{w}"{da}/>')
def badge(x, y, n, color='#232F3E'):
    add(f'<circle cx="{x}" cy="{y}" r="13" fill="{color}"/>')
    text(x, y + 5, str(n), 14, 700, '#fff')
def band(x, y, w, h, label, sub):
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="#FFFFFF" stroke="#ED7100" stroke-width="1.5"/>')
    icon('resource/AmazonEC2Instances.svg', x + 18, y + 18, 26)
    text(x + 38, y + 23, label, 13, 700, '#B85A00', 'start')
    text(x + w - 14, y + 23, sub, 12, 400, '#545B64', 'end')

add(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="Inter, Arial, sans-serif">')
add('<defs>'
    '<marker id="arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#232F3E"/></marker>'
    '<marker id="arrR" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#D13212"/></marker>'
    '<marker id="arrG" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="#7D8998"/></marker>'
    '</defs>')
add(f'<rect width="{W}" height="{H}" fill="#FFFFFF"/>')
text(40, 52, 'Infraestructura de cada equipo en AWS · lo que despliega infra/', 28, 700, '#232F3E', 'start')
text(40, 82, 'Un clúster EKS Auto Mode por equipo (un workspace de Terraform) · sa-east-1 (São Paulo) · 2 zonas · todos los equipos en la misma cuenta · actualizado 2026-10-14', 15, 400, '#545B64', 'start')

C = 'resource/AmazonElasticContainerServiceContainer1.svg'

# Internet
group(30, 110, 230, 1110, '#7D8998', 'Internet', None, False, '#F7F8F8', '#545B64')
node('resource/Users.svg', 145, 250, 'Jugadores\nJava y Bedrock\n(y el mapa web)', 64)
node('resource/User.svg', 145, 520, 'Participantes\n(navegador)', 60)
add('<rect x="55" y="720" width="180" height="96" rx="6" fill="#FFFFFF" stroke="#7D8998" stroke-width="1.5"/>')
icon('resource/Internet.svg', 145, 750, 40)
text(145, 790, 'Imágenes públicas, Geyser\ny Mojang (online_mode)', 12, 600)
node('resource/User.svg', 145, 1010, 'Organizadores\n(Terraform)', 60)

# AWS Cloud y servicios globales
group(285, 110, 1605, 1110, '#232F3E', 'AWS Cloud', 'architecture-group/AWSCloudlogo.svg')
node('architecture-service/AmazonRoute53.svg', 450, 185, 'Route 53 · zona de la hackatón (compartida)\nplay, mapa, grafana y plan.<equipo> · SRV', 50, 12)
node('architecture-service/AWSIdentityandAccessManagement.svg', 1110, 185, 'IAM · usuario mc-<equipo>-equipo\nsolo consola, sin claves de acceso', 50, 12)

# Región y VPC
group(310, 262, 1560, 943, '#00A4A6', 'Región sa-east-1 (São Paulo)', 'architecture-group/Region.svg', True)
group(335, 312, 1140, 878, '#8C4FFF', 'VPC del equipo · 10.60.0.0/16 · Flow Logs', 'architecture-group/VirtualprivatecloudVPC.svg')
AZ = [('a', 355), ('b', 915)]
AW = 545
cx = {n: x + AW / 2 for n, x in AZ}
for name, x in AZ:
    add(f'<rect x="{x}" y="362" width="{AW}" height="815" fill="none" stroke="#147EBA" stroke-width="2" stroke-dasharray="6 5"/>')
    text(x + 14, 382, f'Zona sa-east-1{name}', 13.5, 600, '#147EBA', 'start')
    rows = [(395, 130, '#7AA116', '#F2F6E8', 'Subred pública', 'architecture-group/Publicsubnet.svg'),
            (540, 430, '#00A4A6', '#E6F6F7', 'Subred privada · nodos y pods · NACL propia', 'architecture-group/Privatesubnet.svg'),
            (980, 75, '#00A4A6', '#E6F6F7', 'Subred intra · plano de control', 'architecture-group/Privatesubnet.svg'),
            (1065, 105, '#00A4A6', '#E6F6F7', 'Subred de datos · sin internet', 'architecture-group/Privatesubnet.svg')]
    for y, h, c, bg, lab, gi in rows:
        add(f'<rect x="{x+12}" y="{y}" width="{AW-24}" height="{h}" fill="{bg}" stroke="{c}" stroke-width="1.5"/>')
        icon(gi, x + 12 + 13, y + 13, 26)
        text(x + 12 + 32, y + 18, lab, 12.5, 600, c if c != '#00A4A6' else '#007E80', 'start')

# Entrada: IGW en el borde de la VPC, NAT único en la zona a, NLB y ALB en las dos zonas (los crea Auto Mode)
IGW = (900, 312)
icon('resource/AmazonVPCInternetGateway.svg', IGW[0], IGW[1], 46)
text(IGW[0] + 30, 300, 'Internet Gateway', 12.5, 600, '#232F3E', 'start')
NAT = (570, 462)
node('resource/AmazonVPCNATGateway.svg', NAT[0], NAT[1], 'NAT Gateway\n(uno solo)', 44, 12)
NLB = (760, 460)
node('resource/ElasticLoadBalancingNetworkLoadBalancer.svg', NLB[0], NLB[1], 'NLB · 2 zonas\nTCP 25565 · UDP 19132', 48, 12)
ALB = (1300, 460)
node('resource/ElasticLoadBalancingApplicationLoadBalancer.svg', ALB[0], ALB[1], 'ALB · 2 zonas · HTTPS\nmapa, Grafana y Plan', 48, 12)

# Clúster EKS (subredes privadas e intra)
add('<rect x="345" y="532" width="1120" height="530" fill="none" stroke="#ED7100" stroke-width="2.5" stroke-dasharray="10 6"/>')
add('<rect x="990" y="521" width="290" height="22" fill="#FFFFFF"/>')
icon('architecture-service/AmazonElasticKubernetesService.svg', 1006, 532, 22)
text(1022, 537, 'EKS 1.36 Auto Mode · mc-<equipo>', 13, 700, '#ED7100', 'start')

# NodePool sistema
SY = 575
band(380, SY, 1050, 165, 'NodePool sistema · Auto Mode', 'spot · 8 GiB o más · dos como mínimo: un proxy en cada uno')
sis = [('Proxy Velocity ×2 + Geyser\nTAB · Maintenance', 640), ('Prometheus · Grafana\nLoki · Alertmanager', 930),
       ('metrics-server\nVPA (recomendaciones)', 1200)]
for lab, x in sis:
    node(C, x, SY + 80, lab, 40, 12)
PX = 640

# Un NodePool por servidor
GY = 755
band(380, GY, 1050, 200, 'NodePools juego-<servidor> · Auto Mode', 'un nodo por servidor · survival y skyblock on-demand, el resto spot')
srv = [('Lobby-0', 640), ('Lobby-1', 770), ('Minijuego', 900), ('Survival\n+ mapa · respaldo', 1030), ('Skyblock', 1160), ('PvP', 1290)]
for lab, x in srv:
    node(C, x, GY + 75, lab, 40, 12)
    icon('resource/AmazonElasticBlockStoreVolumegp3.svg', x, GY + 150, 28)
text(1405, GY + 188, 'EBS gp3 por servidor (mundos) · los mundos vacíos se duermen', 11.5, 400, '#545B64', 'end')
SURV = 1030

# Plano de control
ENI = {n: cx[n] + 40 for n in 'ab'}
for n in 'ab':
    icon('architecture-service/AmazonElasticKubernetesService.svg', ENI[n], 1017, 30)
    text(ENI[n] + 22, 1022, 'ENI del plano de control', 12, 400, '#232F3E', 'start')
text(ENI['b'] + 22, 1040, 'API pública (kubectl)', 11.5, 600, '#545B64', 'start')

# Datos administrados, fuera del clúster
RDS = (620, 1112)
node('architecture-service/AmazonRDS.svg', RDS[0], RDS[1], '', 40)
text(RDS[0] + 30, RDS[1] - 2, 'RDS for MariaDB · db.t4g.small', 12, 600, '#232F3E', 'start')
text(RDS[0] + 30, RDS[1] + 15, 'una zona · solo TLS · LuckPerms y Plan', 11.5, 400, '#545B64', 'start')
VK = (1180, 1112)
node('resource/AmazonElastiCacheElastiCacheforValkey.svg', VK[0], VK[1], '', 40)
text(VK[0] + 30, VK[1] - 2, 'ElastiCache Serverless · Valkey', 12, 600, '#232F3E', 'start')
text(VK[0] + 30, VK[1] + 15, 'las dos zonas · solo TLS · TAB y Maintenance', 11.5, 400, '#545B64', 'start')

# Servicios regionales
RX = 1672
group(1500, 312, 345, 878, '#7D8998', 'Servicios regionales', None, True, 'none', '#545B64')
node('architecture-service/AWSCloudShell.svg', RX, 400, 'CloudShell\nkubectl y aws de los participantes', 48, 12)
node('architecture-service/AWSCertificateManager.svg', RX, 530, 'ACM · certificado de mapa,\ngrafana y plan.<equipo>.<dominio>', 48, 12)
node('architecture-service/AmazonElasticContainerRegistry.svg', RX, 660, 'ECR · imágenes de Paper y del\nproxy precargadas (compartidas)', 48, 12)
node('architecture-service/AmazonSimpleStorageService.svg', RX, 790, 'S3 · artefactos (mapa del lobby,\naddon) y respaldos del survival', 48, 12)
node('architecture-service/AWSSecretsManager.svg', RX, 920, 'Secrets Manager · consola del\nequipo y clave maestra de RDS', 48, 12)
node('architecture-service/AmazonCloudWatch.svg', RX, 1060, 'CloudWatch Logs\nFlow Logs y auditoría de EKS', 48, 12)

# Endpoint de gateway de S3, en el borde de la VPC: S3 y las capas de ECR sin pasar por el NAT
EP = (1475, 905)
add(f'<rect x="{EP[0]-38}" y="{EP[1]+19}" width="76" height="30" fill="#FFFFFF"/>')
node('resource/AmazonVPCEndpoints.svg', EP[0], EP[1], 'Endpoint\nde S3', 34, 11)

# Recorridos
# 1 DNS
arrow('M180 228 C 250 190, 330 182, 418 184')
badge(300, 195, 1)
# 2 y 4: jugadores -> IGW -> NLB / ALB
arrow(f'M182 250 H{IGW[0]} V{IGW[1]-25}')
line(f'M{IGW[0]} {IGW[1]+24} V425')
arrow(f'M{IGW[0]} 425 H{NLB[0]} V{NLB[1]-27}')
arrow(f'M{IGW[0]} 425 H{ALB[0]} V{ALB[1]-27}')
badge(620, 250, 2)
badge(ALB[0] + 24, 425, 4)
# 3 NLB -> proxy -> servidores
arrow(f'M{NLB[0]} {NLB[1]+58} V560 H{PX} V{SY+58}')
badge(NLB[0] + 22, 545, 3)
arrow(f'M{PX} {SY+140} V{GY+53}')
# 4 ALB -> survival (BlueMap); Grafana y Plan, por el mismo ALB
arrow(f'M{ALB[0]} {ALB[1]+58} V560 H1440 V{GY+35} H{SURV} V{GY+53}')
# 5 salida a internet por el NAT
arrow(f'M{PX-24} {SY+80} H400 V{NAT[1]} H{NAT[0]-24}', '#7D8998', True, 1.5)
arrow(f'M{NAT[0]} {NAT[1]-24} V345 H{IGW[0]-12} V336', '#7D8998', True, 1.5)
arrow(f'M{IGW[0]-24} 302 H272 V768 H237', '#7D8998', True, 1.5)
badge(400, 632, 5, '#7D8998')
# 6 participantes -> IAM (consola) y CloudShell -> API de EKS
arrow('M180 505 H250 V150 H1110 V158', '#7D8998', True, 1.5)
badge(700, 150, 6, '#7D8998')
arrow(f'M{RX-30} 420 H1520 V1046 H{ENI["b"]} V1034', '#7D8998', True, 1.5)
badge(1520, 470, 6, '#7D8998')
# 7 pods y nodos -> endpoint de S3 -> servicios regionales
arrow(f'M1430 905 H{EP[0]-19}', '#7D8998', True, 1.5)
arrow(f'M{EP[0]+19} 905 H1520 V790 H{RX-30}', '#7D8998', True, 1.5)
badge(1520, 860, 7, '#7D8998')
# 8 servidores y proxy -> RDS y Valkey (TLS)
arrow(f'M{RDS[0]} {GY+200} V{RDS[1]-24}', '#232F3E', True, 1.5)
arrow(f'M{VK[0]} {GY+200} V{VK[1]-24}', '#232F3E', True, 1.5)
badge(RDS[0] - 38, RDS[1], 8)
# 9 organizadores -> Terraform (todo el equipo)
arrow('M180 1010 H330', '#232F3E', False, 2)
badge(255, 1010, 9)

# Recorrido
LY = 1240
add(f'<rect x="30" y="{LY}" width="1860" height="222" fill="#F7F8F8" stroke="#D5DBDB"/>')
text(50, LY + 30, 'Recorrido', 15, 700, '#232F3E', 'start')
steps = [
 '1  El jugador resuelve play.<equipo>.<dominio> o el SRV _minecraft._tcp.<equipo>.<dominio> en Route 53.',
 '2  Java entra por TCP 25565 y Bedrock por UDP 19132 al NLB del equipo, que Auto Mode crea desde el Service juego.',
 '3  El NLB llega directo a los pods del proxy (destinos IP); Velocity manda al jugador al lobby y de ahí a cada',
 '    servidor. Cada servidor corre en su propio nodo (un NodePool por servidor); los mundos vacíos se duermen.',
 '4  El mapa, Grafana y Plan entran por el ALB (HTTPS con certificado de ACM); Grafana y Plan, solo desde las IP permitidas.',
 '5  Lo que sale a internet pasa por un solo NAT en la zona a: imágenes públicas, Geyser y Mojang (si online_mode).',
 '6  Los participantes entran a la consola con el usuario del equipo y usan CloudShell para kubectl y aws:',
 '    ven toda la cuenta y solo cambian la red etiquetada con su equipo.',
 '7  Por el endpoint de S3, sin NAT: artefactos, capas de las imágenes de ECR y respaldos; los logs van a CloudWatch.',
 '8  LuckPerms y Plan usan RDS for MariaDB, y TAB y Maintenance, Valkey: en subredes sin internet y solo por TLS.',
 '9  Los organizadores crean todo con Terraform (estado en S3, en us-east-1) y siembran o reparan las fallas.',
]
for i, s in enumerate(steps):
    col = 0 if i < 6 else 1
    row = i if i < 6 else i - 6
    sangria = 18 if s.startswith(' ') else 0  # continuación del paso anterior
    text(50 + col * 930 + sangria, LY + 60 + row * 25, s.lstrip(' '), 13, 400, '#232F3E', 'start')
add('</svg>')
open(sys.argv[1], 'w').write('\n'.join(out))
