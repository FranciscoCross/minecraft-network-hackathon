# bootstrap/

Crea **el bucket de S3 donde Terraform guarda el estado** de todo lo demás (`compartido` y cada equipo) y **la zona
de Route 53 del subdominio**. Se aplica **una sola vez por cuenta**, con estado local, antes que cualquier otra cosa:
`make bootstrap`, que toma el subdominio de `../compartido/hackaton.auto.tfvars`.

La zona está acá para que no se recree entre pruebas: cada zona nueva recibe otros NS, y había que volver a
cargarlos en Cloudflare y esperar la delegación antes de desplegar. Con la zona fija, `compartido` y los equipos se
destruyen y se vuelven a crear sin tocar el DNS del dominio padre. Cuesta US$ 0,50 por mes
([Route 53](https://aws.amazon.com/route53/pricing/)).

| Archivo | Qué hace |
| --- | --- |
| `main.tf` | Bucket `craftech-hackaton-tfstate-<ID de la cuenta>` con versionado y cifrado (módulo `terraform-aws-modules/s3-bucket`). El bloqueo lo da S3 con `use_lockfile` (Terraform >= 1.10), sin tabla de DynamoDB. Zona del subdominio (módulo `terraform-aws-modules/route53`, solo con `dominio`). Outputs: `bucket_estado`, `zona_id` y `zona_ns` |
| `.terraform.lock.hcl` | Versión exacta del proveedor de AWS |
| `tests/` | Prueba sin AWS del plan ([README](tests/README.md)) |

El estado de esta carpeta queda en `terraform.tfstate` local (no se versiona): si se pierde, el bucket sigue
existiendo y se puede importar. `../backend.hcl` tiene el nombre del bucket para el resto de las raíces.
