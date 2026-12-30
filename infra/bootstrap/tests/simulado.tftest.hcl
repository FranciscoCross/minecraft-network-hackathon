mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
}
run "plan" {
  command = plan
  assert {
    condition     = output.zona_id == null && output.zona_ns == null
    error_message = "Sin dominio no crea la zona DNS"
  }
}

# Como lo corre make bootstrap: el subdominio sale del archivo de compartido.
run "zona_del_subdominio" {
  command = plan
  variables {
    dominio = "minecraft.example.com"
  }
  assert {
    condition     = module.zona.name == "minecraft.example.com"
    error_message = "Con dominio, bootstrap crea la zona del subdominio"
  }
}
