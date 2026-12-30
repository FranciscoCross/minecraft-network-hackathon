# Documento para desplegar (o reiniciar) el stack de un equipo después de un apply.
# make desplegar EQUIPO=<nombre>
resource "aws_ssm_document" "desplegar" {
  name            = "mcnet-deploy"
  document_type   = "Command"
  document_format = "YAML"
  content = yamlencode({
    schemaVersion = "2.2"
    description   = "Despliega el stack desde S3"
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "desplegar"
      inputs = {
        timeoutSeconds = "900"
        runCommand     = ["/usr/local/sbin/mcnet-deploy"]
      }
    }]
  })
}
