mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111", arn = "arn:aws:sts::111111111111:assumed-role/organizacion/sesion" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_iam_session_context" {
    defaults = { issuer_arn = "arn:aws:iam::111111111111:role/organizacion" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mcnet-panel" }
  }
  # La zona la crea bootstrap: acá solo se lee.
  mock_data "aws_route53_zone" {
    defaults = { zone_id = "Z0000000000000", name_servers = ["ns-1.awsdns-01.org", "ns-2.awsdns-02.net"] }
  }
}
variables {
  perfil_aws = "falso"
}
run "sin_dominio" {
  command = plan
  variables {
    dominio = null # hackaton.auto.tfvars pone el de la hackatón
  }
  assert {
    condition     = length(data.aws_route53_zone.hackaton) == 0 && output.zona_id == null && output.zona_ns == null
    error_message = "Sin dominio no busca la zona y las salidas de DNS quedan en null"
  }
}
run "con_todo" {
  command = plan
  variables {
    dominio            = "hackaton.ejemplo.com"
    presupuesto_usd    = 100
    avisos_presupuesto = ["organizacion@ejemplo.com"]
    organizadores      = ["arn:aws:iam::111111111111:role/organizacion"]
  }
}

# Sin variables: el subdominio sale de hackaton.auto.tfvars.
run "dominio_de_la_hackaton" {
  command = plan
  assert {
    condition     = output.dominio == "minecraft.example.com" && data.aws_route53_zone.hackaton[0].name == "minecraft.example.com" && output.zona_id == "Z0000000000000" && length(output.zona_ns) == 2
    error_message = "No tomó el dominio de hackaton.auto.tfvars o no publica la zona de bootstrap en zona_id y zona_ns"
  }
}
