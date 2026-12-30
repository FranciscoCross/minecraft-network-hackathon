# alternativa-ec2/modules/equipo/plantillas/

> Plan B, no se mantiene.

| Archivo | Qué hace |
| --- | --- |
| `cloud-init.yaml.tftpl` | Primer arranque de la instancia: instala Docker y el script de despliegue. Los secretos no viajan en `user_data`; los lee el script con el rol de la instancia |
| `mcnet-deploy.sh` | Baja el stack y el entorno del equipo de S3 y los secretos de Secrets Manager, genera la configuración y levanta los contenedores. Correrlo de nuevo vuelve la instancia al estado definido en S3 (los mundos se conservan) |
