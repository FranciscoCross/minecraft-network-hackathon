# Configuración fija del backend S3. El bucket (craftech-hackaton-tfstate-<ID de la cuenta>, lo crea bootstrap) y el
# perfil los agrega iniciar() de comun.sh, y la clave, cada raíz: make compartido / make equipo-init.
# El bucket del estado está en us-east-1 aunque los equipos corran en sa-east-1 (desde el 14/10/2026): se creó antes
# del cambio de región y su nombre es único en todo S3; solo guarda el estado. Vale para cualquier región de trabajo.
region       = "us-east-1"
use_lockfile = true
encrypt      = true
