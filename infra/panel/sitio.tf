# Sitio estático (sitio/) en S3 detrás de CloudFront, con /api/* hacia API Gateway: mismo origen, sin CORS. Con
# dominio: https://panel.<dominio> (certificado de ACM en us-east-1, que es donde CloudFront los busca:
# https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/cnames-and-https-requirements.html).

locals {
  tipos = { html = "text/html; charset=utf-8", js = "text/javascript; charset=utf-8", css = "text/css; charset=utf-8", svg = "image/svg+xml", png = "image/png" }
  # Sin archivos ni carpetas ocultos (.claude/ y similares, que dejan las herramientas locales): el sitio es público.
  archivos_sitio = toset([for f in fileset("${path.module}/sitio", "**") : f if !startswith(f, ".") && !strcontains(f, "/.")])
  # Lo que el sitio necesita saber para el login (nada secreto: el cliente de Cognito es público, sin secreto).
  config_sitio = {
    region       = var.region
    dominio      = "${aws_cognito_user_pool_domain.panel.domain}.auth.${var.region}.amazoncognito.com"
    cliente      = aws_cognito_user_pool_client.panel.id
    redireccion  = "https://${local.host}/organizacion.html"
    version_java = local.version_java
  }
}

module "certificado" {
  source  = "terraform-aws-modules/acm/aws"
  version = "6.3.1"

  create_certificate = local.host_propio != null
  region             = "us-east-1"
  domain_name        = coalesce(local.host_propio, "sin-dominio.invalid")
  zone_id            = try(local.compartido.zona_id, null)
  validation_method  = "DNS"
}

module "cdn" {
  source  = "terraform-aws-modules/cloudfront/aws"
  version = "6.7.1"

  comment             = "Panel de la hackatón"
  aliases             = local.host_propio != null ? [local.host_propio] : []
  default_root_object = "index.html"
  price_class         = "PriceClass_All" # sa-east-1 (São Paulo) solo está en la clase completa
  http_version        = "http2and3"
  wait_for_deployment = false

  origin_access_control = {
    s3 = { origin_type = "s3", signing_behavior = "always", signing_protocol = "sigv4" }
  }

  origin = {
    sitio = {
      domain_name               = module.bucket.s3_bucket_bucket_regional_domain_name
      origin_path               = "/sitio"
      origin_access_control_key = "s3"
    }
    api = {
      domain_name = replace(module.api.api_endpoint, "https://", "")
      custom_origin_config = {
        http_port              = 80
        https_port             = 443
        origin_protocol_policy = "https-only"
      }
    }
  }

  # Sin caché: el sitio son cuatro archivos y cambia en cada make panel.
  default_cache_behavior = {
    target_origin_id             = "sitio"
    viewer_protocol_policy       = "redirect-to-https"
    cache_policy_name            = "Managed-CachingDisabled"
    response_headers_policy_name = "Managed-SecurityHeadersPolicy"
  }

  # La API: el token viaja en Authorization, que CloudFront solo manda al origen si está en la clave de caché (de
  # ahí la política propia, con TTL máximo de 1 s; la API responde Cache-Control: no-store). El resto de los
  # encabezados, sin Host (API Gateway necesita el suyo).
  ordered_cache_behavior = [{
    path_pattern               = "/api/*"
    target_origin_id           = "api"
    viewer_protocol_policy     = "https-only"
    allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods             = ["GET", "HEAD"]
    cache_policy_key           = "api"
    origin_request_policy_name = "Managed-AllViewerExceptHostHeader"
  }]

  cache_policies = {
    api = {
      name        = "mcnet-panel-api"
      comment     = "API del panel: Authorization en la clave para que llegue al origen; sin caché"
      min_ttl     = 0
      default_ttl = 0
      max_ttl     = 1
      parameters_in_cache_key_and_forwarded_to_origin = {
        cookies_config       = { cookie_behavior = "none" }
        headers_config       = { header_behavior = "whitelist", headers = { items = ["Authorization"] } }
        query_strings_config = { query_string_behavior = "all" }
      }
    }
  }

  viewer_certificate = local.host_propio != null ? {
    acm_certificate_arn      = module.certificado.acm_certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
    } : {
    cloudfront_default_certificate = true
  }
}

resource "aws_route53_record" "panel" {
  for_each = local.host_propio != null ? toset(["A", "AAAA"]) : toset([])

  zone_id = local.compartido.zona_id
  name    = local.host_propio
  type    = each.key
  alias {
    name                   = module.cdn.cloudfront_distribution_domain_name
    zone_id                = module.cdn.cloudfront_distribution_hosted_zone_id
    evaluate_target_health = false
  }
}

resource "aws_s3_object" "sitio" {
  for_each = local.archivos_sitio

  bucket       = module.bucket.s3_bucket_id
  key          = "sitio/${each.value}"
  source       = "${path.module}/sitio/${each.value}"
  etag         = filemd5("${path.module}/sitio/${each.value}")
  content_type = lookup(local.tipos, reverse(split(".", each.value))[0], "application/octet-stream")
  # El navegador pregunta siempre si hay una versión nueva (con el etag, sin bajar de nuevo lo que no cambió): el archivo de
  # acceso lo arma panel.js en el navegador, y con uno guardado en caché salía viejo después de publicar.
  cache_control = "no-cache"
}

# El panel de costo de la caída (tools/panel/), para proyectar: es la portada del sitio (y sigue en costo.html). Publicado
# en el mismo origen que la API, lee el tablero (api/tablero): puntos, barra de vida y caída de cada equipo. Se edita en
# tools/panel/index.html; la mascota va donde la busca su ruta relativa (../../assets/logo/, que desde la raíz del sitio
# es /assets/logo/).
# La portada era el tablero (sitio/index.html): misma clave en S3, así que se mueve en lugar de borrarla y crearla (el
# orden entre las dos no está garantizado y podía quedar sin portada).
moved {
  from = aws_s3_object.sitio["index.html"]
  to   = aws_s3_object.costo["index.html"]
}

resource "aws_s3_object" "costo" {
  for_each = {
    "index.html" = "tools/panel/index.html"
    "costo.html" = "tools/panel/index.html"
    # El diagrama de arquitectura que va en el archivo de acceso de cada equipo (panel.js lo embebe).
    "img/arquitectura-servicio.svg"   = "presentacion/img/arquitectura-servicio.svg"
    "assets/logo/mascota-sticker.png" = "assets/logo/mascota-sticker.png"
  }

  bucket        = module.bucket.s3_bucket_id
  key           = "sitio/${each.key}"
  source        = "${path.module}/../../${each.value}"
  etag          = filemd5("${path.module}/../../${each.value}")
  content_type  = lookup(local.tipos, reverse(split(".", each.key))[0], "application/octet-stream")
  cache_control = "no-cache"
}

resource "aws_s3_object" "config_sitio" {
  bucket       = module.bucket.s3_bucket_id
  key          = "sitio/config.json"
  content      = jsonencode(local.config_sitio)
  content_type = "application/json"
}
