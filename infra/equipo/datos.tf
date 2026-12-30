# Datos compartidos de la red en servicios administrados de AWS, lo más barato de cada uno, en las subredes de
# datos (red.tf), cada uno con su SG que solo deja entrar desde los nodos.
#
# - MariaDB (LuckPerms y Plan): RDS for MariaDB en db.t4g.small, una zona, 20 GB gp3 (el mínimo) y sin copias
#   automáticas: US$ 0,069/h + 20 GB a US$ 0,219 por GB-mes (≈ 0,006/h). https://aws.amazon.com/rds/mariadb/pricing/
#   Por las conexiones, no por la carga: LuckPerms y Plan usan 28 con todo despierto (ver luckperms_env y plan_env
#   en modules/juego) y un reinicio llega a 30, el tope de db.t4g.micro (medido el 13/10/2026). db.t4g.small
#   (2 GiB) acepta ~65-70 según la fórmula de RDS (memoria disponible / 24 MiB; el valor exacto, con SHOW GLOBAL
#   VARIABLES LIKE 'max_connections'): alcanza para más réplicas de lobby y proxy (100 jugadores).
#   https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/CHAP_Limits.html#RDS_Limits.MaxConnections
#   Aurora no conviene: es MySQL o PostgreSQL, y Aurora Serverless no se pausa con conexiones abiertas (LuckPerms
#   mantiene su pool), así que cobraría al menos 0,5 ACU todo el tiempo.
#   https://docs.aws.amazon.com/AmazonRDS/latest/AuroraUserGuide/aurora-serverless-v2-auto-pause.html
# - Redis (TAB y Maintenance): ElastiCache Serverless for Valkey. Cobra el dato guardado con un mínimo de 100 MB
#   (US$ 0,133 por GB-hora → ≈ 0,013/h) más US$ 0,0037 por millón de ECPU. TAB publica y escucha mensajes y
#   Maintenance guarda unas pocas claves. Es más barato que el nodo más chico (cache.t4g.micro con Valkey,
#   0,024/h). Los topes de uso acotan el gasto.
#   https://aws.amazon.com/elasticache/pricing/
# Precios on-demand de sa-east-1 (Price List API, 14/10/2026).
#
# Las contraseñas no están en el código. La de RDS la genera AWS y la guarda en Secrets Manager
# (manage_master_user_password); la de Valkey sale de random_password. Las dos llegan al Secret mcnet-secretos
# del clúster y, como el resto de las contraseñas del equipo, quedan en el estado (bucket cifrado; los
# participantes no lo leen).

locals {
  puerto_mariadb = 3306
  puerto_valkey  = 6379

  # TAB entra con su usuario: con un grupo de usuarios, Valkey apaga el usuario default.
  # https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/Clusters.RBAC.html
  usuario_valkey = "mcnet"
}

module "mariadb" {
  source  = "terraform-aws-modules/rds/aws"
  version = "7.2.2"

  identifier     = local.nombre
  engine         = "mariadb"
  engine_version = "12.3.3" # la misma versión mayor que la MariaDB interna (local)
  # Sin engine_lifecycle_support: RDS no ofrece soporte extendido para 12.3.3 y rechaza el valor que lo apaga
  # ("open-source-rds-extended-support-disabled is not available for mariadb-12.3.3", prueba del 13/10/2026).
  auto_minor_version_upgrade = false # versión fija: una actualización en la ventana de mantenimiento haría drift
  instance_class             = "db.t4g.small"
  allocated_storage          = 20
  storage_type               = "gp3"

  db_name  = "mcnet"
  username = "mcnet"
  port     = local.puerto_mariadb
  # Contraseña en Secrets Manager, generada por RDS, que borra el secreto junto con la base. RDS la rota cada 7
  # días si no se dice otra cosa: el Secret del clúster quedaría viejo y LuckPerms dejaría de conectarse. Cada
  # 30 días, más que lo que vive un equipo. https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/rds-secrets-manager.html
  manage_master_user_password                            = true
  manage_master_user_password_rotation                   = true
  master_user_password_rotate_immediately                = false
  master_user_password_rotation_automatically_after_days = 30
  # El juego no entra con el usuario maestro sino con mcnet_app, que crea el Job de datos_usuario (abajo).

  multi_az               = false
  create_db_subnet_group = false
  db_subnet_group_name   = module.vpc.database_subnet_group_name
  vpc_security_group_ids = [aws_security_group.mariadb.id]

  # El grupo de parámetros por defecto de mariadb12.3 trae require_secure_transport = 1: solo TLS. LuckPerms
  # verifica el certificado con la CA de RDS (certificados/).
  create_db_parameter_group = false
  create_db_option_group    = false
  ca_cert_identifier        = "rds-ca-rsa2048-g1"

  # Equipo descartable: sin copias ni instantánea final, se borra sin protección y aplica los cambios ya.
  backup_retention_period = 0
  skip_final_snapshot     = true
  deletion_protection     = false
  apply_immediately       = true
}

# TAB entra con usuario y contraseña (ACL de Valkey). Recursos sueltos y no el submódulo user-group de
# terraform-aws-modules/elasticache: ese siempre agrega un usuario default, que Valkey no necesita.
resource "random_password" "valkey" {
  length  = 32
  special = false
}

resource "aws_elasticache_user" "valkey" {
  user_id   = "${local.nombre}-${local.usuario_valkey}"
  user_name = local.usuario_valkey
  engine    = "valkey"
  # Solo lo que usan TAB (publicar y escuchar mensajes) y Maintenance (su estado en las claves maintenance:*: un
  # texto, un conjunto, dos hashes y un stream; RedisHandler.java), más los comandos de conexión. Escrito como lo
  # devuelve AWS (agrega -@all): de otra forma, cada plan muestra un cambio.
  # https://github.com/kennytv/Maintenance/blob/main/core-proxy/src/main/java/eu/kennytv/maintenance/core/proxy/redis/RedisHandler.java
  access_string = "on ~maintenance:* &* -@all +@pubsub +@connection +get +set +sadd +srem +smembers +hset +hdel +hgetall +xadd +xread +xrevrange"

  authentication_mode {
    type      = "password"
    passwords = [random_password.valkey.result]
  }
}

resource "aws_elasticache_user_group" "valkey" {
  user_group_id = local.nombre
  engine        = "valkey"
  user_ids      = [aws_elasticache_user.valkey.user_id]
}

module "valkey" {
  source  = "terraform-aws-modules/elasticache/aws//modules/serverless-cache"
  version = "1.11.2"

  cache_name           = local.nombre
  description          = "Mensajes entre las réplicas del proxy (TAB, Maintenance), equipo ${local.equipo}"
  engine               = "valkey"
  major_engine_version = "8"
  # Topes de gasto: TAB y Maintenance guardan casi nada y mandan pocos mensajes. Los mínimos que acepta AWS.
  cache_usage_limits = {
    data_storage    = { maximum = 1, unit = "GB" }
    ecpu_per_second = { maximum = 1000 }
  }
  subnet_ids         = module.vpc.database_subnets
  security_group_ids = [aws_security_group.valkey.id]
  user_group_id      = aws_elasticache_user_group.valkey.user_group_id
}

# Un SG por servicio, con la etiqueta Equipo (default_tags): los participantes pueden revisarlos y arreglarlos
# como el resto de la red. Los pods salen con el SG de los nodos, el del clúster (Auto Mode no usa SG por pod).
resource "aws_security_group" "mariadb" {
  name        = "${local.nombre}-mariadb"
  description = "MariaDB (RDS) desde los nodos del cluster"
  vpc_id      = module.vpc.vpc_id
  tags        = { Name = "${local.nombre}-mariadb" }
}

resource "aws_vpc_security_group_ingress_rule" "mariadb" {
  security_group_id = aws_security_group.mariadb.id
  description       = "LuckPerms desde los nodos"
  ip_protocol       = "tcp"
  # Falla sg-db: la regla abre otro puerto; las conexiones nuevas a la base se descartan.
  from_port                    = coalesce(var.fallas.sg_db_puerto, local.puerto_mariadb)
  to_port                      = coalesce(var.fallas.sg_db_puerto, local.puerto_mariadb)
  referenced_security_group_id = module.eks.cluster_primary_security_group_id
}

resource "aws_security_group" "valkey" {
  name        = "${local.nombre}-valkey"
  description = "Valkey (ElastiCache) desde los nodos del cluster"
  vpc_id      = module.vpc.vpc_id
  tags        = { Name = "${local.nombre}-valkey" }
}

resource "aws_vpc_security_group_ingress_rule" "valkey" {
  security_group_id            = aws_security_group.valkey.id
  description                  = "TAB (proxy) desde los nodos"
  ip_protocol                  = "tcp"
  from_port                    = local.puerto_valkey
  to_port                      = local.puerto_valkey
  referenced_security_group_id = module.eks.cluster_primary_security_group_id
}

# La contraseña que generó RDS, para el Secret del clúster.
data "aws_secretsmanager_secret_version" "mariadb" {
  secret_id = module.mariadb.db_instance_master_user_secret_arn
}

locals {
  datos_externos = {
    base_datos = {
      interna = false
      host    = module.mariadb.db_instance_address
      puerto  = module.mariadb.db_instance_port
      nombre  = "mcnet"
      usuario = local.usuario_mariadb_app
      # CA de RDS de la región (paquete público de AWS, en el repo): https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/UsingWithRDS.SSL.html
      ca_pem = file("${path.module}/certificados/rds-${var.region}-bundle.pem")
      # La misma CA en PKCS12, para Plan (certificados/generar-p12.sh).
      ca_pkcs12 = filebase64("${path.module}/certificados/rds-${var.region}-bundle.p12")
    }
    redis = {
      interna = false
      host    = module.valkey.serverless_cache_endpoint[0].address
      puerto  = module.valkey.serverless_cache_endpoint[0].port
      tls     = true # ElastiCache Serverless solo acepta TLS
      usuario = local.usuario_valkey
    }
  }
}

# Usuario de la base para el juego (LuckPerms y Plan), con permisos solo sobre mcnet: los equipos pueden leer el Secret
# del juego (editan el namespace juego) y con el maestro entrarían a todo. Lo crea un Job dentro del clúster (RDS solo
# se alcanza desde la VPC) con el usuario maestro, que queda en el namespace datos (los equipos no leen sus Secrets).
# El SQL es idempotente: si el Job se vuelve a correr, deja la misma contraseña.
locals {
  usuario_mariadb_app = "mcnet_app"
  # El nombre del Job cambia con lo que hace: un Job no se puede modificar, así que un cambio crea uno nuevo.
  job_usuario = "mariadb-usuario-${substr(sha1(join(",", [module.mariadb.db_instance_address, local.usuario_mariadb_app, random_password.mariadb_app.result, local.sql_usuario_app])), 0, 8)}"
  # $APP lo reemplaza bash con la contraseña del Secret (sin caracteres especiales: random_password.mariadb_app).
  sql_usuario_app = <<-EOT
    CREATE USER IF NOT EXISTS '${local.usuario_mariadb_app}'@'%' IDENTIFIED BY '$APP' REQUIRE SSL;
    ALTER USER '${local.usuario_mariadb_app}'@'%' IDENTIFIED BY '$APP' REQUIRE SSL;
    GRANT ALL PRIVILEGES ON \`mcnet\`.* TO '${local.usuario_mariadb_app}'@'%';
  EOT
}

resource "random_password" "mariadb_app" {
  length  = 32
  special = false
}

resource "helm_release" "datos_usuario" {
  namespace        = "datos"
  create_namespace = true
  name             = "datos-usuario"
  repository       = "https://bedag.github.io/helm-charts"
  chart            = "raw"
  version          = "2.0.2"
  wait             = true
  wait_for_jobs    = true
  timeout          = 300

  values = [yamlencode({
    resources = [
      {
        apiVersion = "v1", kind = "Secret", metadata = { name = "mariadb-admin" }
        stringData = {
          usuario      = module.mariadb.db_instance_username
          password     = jsondecode(data.aws_secretsmanager_secret_version.mariadb.secret_string).password
          password-app = random_password.mariadb_app.result
        }
      },
      { apiVersion = "v1", kind = "ConfigMap", metadata = { name = "rds-ca" }, data = { "ca.pem" = local.datos_externos.base_datos.ca_pem } },
      {
        apiVersion = "batch/v1", kind = "Job", metadata = { name = local.job_usuario }
        spec = {
          backoffLimit = 6
          template = { spec = {
            restartPolicy = "OnFailure"
            nodeSelector  = { "mcnet/pool" = "sistema" }
            containers = [{
              name  = "usuario"
              image = "mariadb:12.3.3"
              command = ["bash", "-c", <<-EOT
                set -euo pipefail
                mariadb --host=${module.mariadb.db_instance_address} --port=${module.mariadb.db_instance_port} --user="$ADMIN" \
                  --ssl-ca=/ca/ca.pem --ssl-verify-server-cert --execute="${local.sql_usuario_app}"
                echo "usuario ${local.usuario_mariadb_app} listo"
              EOT
              ]
              env = [
                { name = "ADMIN", valueFrom = { secretKeyRef = { name = "mariadb-admin", key = "usuario" } } },
                { name = "MYSQL_PWD", valueFrom = { secretKeyRef = { name = "mariadb-admin", key = "password" } } },
                { name = "APP", valueFrom = { secretKeyRef = { name = "mariadb-admin", key = "password-app" } } },
              ]
              volumeMounts = [{ name = "ca", mountPath = "/ca", readOnly = true }]
            }]
            volumes = [{ name = "ca", configMap = { name = "rds-ca" } }]
          } }
        }
      },
    ]
  })]

  depends_on = [module.mariadb, helm_release.nodos]
}
