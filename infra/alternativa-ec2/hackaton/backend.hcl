# Bucket creado por infra/bootstrap (sufijo = ID de la cuenta). REEMPLAZAR <ID_CUENTA_AWS> y el perfil por los propios.
bucket       = "craftech-hackaton-tfstate-<ID_CUENTA_AWS>"
key          = "hackaton/terraform.tfstate"
region       = "us-east-1"
profile      = "default"
use_lockfile = true
encrypt      = true
