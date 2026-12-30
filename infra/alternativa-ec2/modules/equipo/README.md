# alternativa-ec2/modules/equipo/

> Plan B, no se mantiene.

Un equipo del plan B: una VPC en una sola zona y una instancia EC2 con el stack de Docker Compose.

| Archivo | Qué crea |
| --- | --- |
| `red.tf` | VPC con subred pública (NLB y NAT) y privada (instancia y endpoints), NACL privada (para A5) y endpoints de Session Manager y Secrets Manager |
| `nlb.tf` | NLB TCP 25565 con security group propio y target group de tipo instancia con PROXY protocol v2 |
| `instancia.tf` | Instancia Ubuntu 24.04 sin IP pública ni SSH (se entra por Session Manager), su rol de IAM, el secreto del equipo y el entorno del stack en S3 |
| `variables.tf` | Nombre, CIDR, zona, tipo de instancia, `online_mode`, orígenes de los jugadores, artefactos, `fallas` y etiquetas |
| `outputs.tf` | Instancia, DNS y zona del NLB, target group, secreto y VPC |
| `versions.tf` | Versiones de Terraform y proveedores |
| [`plantillas/`](plantillas/README.md) | cloud-init y el script que despliega el stack en la instancia |
