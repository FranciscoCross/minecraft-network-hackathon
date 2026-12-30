# Canal del cliente de cada equipo (cliente.html): el enlace lleva una firma (HMAC del nombre del equipo) que calcula
# KMS con esta clave. La clave nunca sale de KMS: no hay nada secreto en el estado ni en la Lambda, y no se guarda
# nada por equipo. Borrar la clave (o crear otra) invalida los enlaces repartidos.
# https://docs.aws.amazon.com/kms/latest/developerguide/hmac.html

module "clave_canal" {
  source  = "terraform-aws-modules/kms/aws"
  version = "4.0.0"

  description              = "Firma de los enlaces del canal del cliente de cada equipo (panel de la hackatón)"
  key_usage                = "GENERATE_VERIFY_MAC"
  customer_master_key_spec = "HMAC_256"
  enable_key_rotation      = false # las claves HMAC no rotan solas
  deletion_window_in_days  = 7
  aliases                  = ["mcnet-panel/canal"]
}
