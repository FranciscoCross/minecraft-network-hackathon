# Configuración de la hackatón que no es secreta (Terraform carga *.auto.tfvars solo). Lo demás, en
# terraform.tfvars (no se versiona): presupuesto, correos y organizadores (ver terraform.tfvars.ejemplo).

# REEMPLAZAR por el subdominio propio. minecraft.example.com es un ejemplo (RFC 2606) y no funciona.
# Subdominio de la hackatón: el dominio padre (aquí example.com, por ejemplo en Cloudflare) delega
# minecraft.example.com en la zona de Route 53 que crea bootstrap (make bootstrap lee este archivo; make delegacion
# muestra los NS). Cada equipo cuelga de ahí: <equipo>.minecraft.example.com. null = sin DNS (se entra por el
# nombre del NLB y el mapa va por HTTP).
dominio = "minecraft.example.com"
