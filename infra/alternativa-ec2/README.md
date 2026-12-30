# Alternativa: un equipo por instancia EC2 con Docker Compose (plan B)

> Reemplazada por `../equipo` (EKS Auto Mode). Se conserva por si EKS no llega a tiempo. No se mantiene.

Una copia reducida de la red del cliente por equipo: VPC en una zona, NLB TCP 25565,
NAT, instancia EC2 (Ubuntu 24.04) con el stack de `../../stack` en Docker Compose, endpoints
para Session Manager y Secrets Manager, y Flow Logs. Todo sale de módulos de
`terraform-aws-modules`; las fallas se prenden por equipo con la variable `fallas`.

| Ruta | Qué hay |
| --- | --- |
| `../bootstrap/` | Bucket del estado, compartido con la versión EKS (se aplica una vez, con estado local) |
| [`hackaton/`](hackaton/README.md) | Raíz: bucket de artefactos, paquete del stack, zona DNS, documento SSM y un módulo por equipo |
| [`modules/equipo/`](modules/equipo/README.md) | VPC, endpoints, NLB, EC2, IAM, secretos y entorno de un equipo |

## Requisitos

- Terraform >= 1.10, AWS CLI v2, plugin de Session Manager, `jq`.
- Perfil `<perfil-aws>` en `~/.aws/config` (rol en la cuenta sandbox). Nunca se guardan claves en el repo.

## Primer despliegue

```bash
make -C infra/alternativa-ec2 identidad          # confirmar cuenta y rol
make -C infra/alternativa-ec2 bootstrap          # una sola vez
cp infra/alternativa-ec2/hackaton/terraform.tfvars.example infra/alternativa-ec2/hackaton/terraform.tfvars
make -C infra/alternativa-ec2 init plan          # revisar el plan
make -C infra/alternativa-ec2 apply
make -C infra/alternativa-ec2 verificar EQUIPO=staff
```

La instancia tarda unos minutos en instalar Docker y bajar las imágenes la primera vez.

## Sembrar y reiniciar fallas

1. Editar `fallas` del equipo en `terraform.tfvars` (los nombres están documentados en `modules/equipo/variables.tf`).
2. `make -C infra/alternativa-ec2 plan apply`: aplica las fallas de AWS (A1 a A5) y actualiza el entorno del equipo en S3.
3. `make -C infra/alternativa-ec2 desplegar EQUIPO=<nombre>`: aplica las fallas de la instancia (A4, B, C) y reinicia el stack. Los mundos se conservan.

A5 corta la salida a internet: sembrarla después de que la instancia terminó su primer arranque.

## Acceso de organizadores

- `make -C infra/alternativa-ec2 sesion EQUIPO=<nombre>`: shell en la instancia (Session Manager, sin SSH).
- `make -C infra/alternativa-ec2 grafana EQUIPO=<nombre>`: Grafana en http://localhost:3000. Usuario `admin`; la contraseña está en el secreto `mcnet/<nombre>` de Secrets Manager.

## Pendiente

- Rol de participantes por equipo (depende de cómo accedan: consola, SSM o SSH).
- Documentos de Run Command para D1 y D2.
- Validador y tablero.
