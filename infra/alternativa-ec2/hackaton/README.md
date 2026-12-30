# alternativa-ec2/hackaton/

> Plan B, no se mantiene. La vigente es `infra/equipo` (EKS Auto Mode).

Raíz de Terraform del plan B: **todos los equipos en un solo estado**, un módulo `../modules/equipo` por equipo.

| Archivo | Qué hace |
| --- | --- |
| `versions.tf` | Versiones, proveedores y backend S3 |
| `backend.hcl` | Bucket del estado (el mismo de `infra/bootstrap`) |
| `variables.tf` | Perfil, región, zona, `dominio`, `online_mode`, `tipo_instancia` y `equipos` (con las fallas de cada uno) |
| `main.tf` | Bucket de artefactos, paquete del stack de Docker Compose (`stack/` comprimido) y un módulo por equipo |
| `dns.tf` | Zona del subdominio y, por equipo, `play.<equipo>` al NLB y el SRV |
| `ssm.tf` | Documento de Systems Manager para volver a desplegar el stack de un equipo (`make desplegar`) |
| `outputs.tf` | Datos de cada equipo, servidores de nombres de la zona y bucket de artefactos |
| `terraform.tfvars.example` | Plantilla de `terraform.tfvars` (no se versiona) |
| `.terraform.lock.hcl` | Versiones exactas de los proveedores |
