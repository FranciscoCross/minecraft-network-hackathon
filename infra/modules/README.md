# modules/

Módulos de Terraform propios que se usan **igual en EKS (`../equipo`) y en local (`../local`)**: lo que
corre dentro de Kubernetes. Lo de AWS (red, balanceadores, clúster) sale de `terraform-aws-modules`
directamente en `../equipo`.

| Módulo | Qué despliega |
| --- | --- |
| [`juego/`](juego/README.md) | El juego: proxy Velocity con Geyser, servidores Paper, MariaDB, Redis y el monitoreo propio del juego |
| [`monitoreo/`](monitoreo/README.md) | La plataforma de monitoreo: kube-prometheus-stack, Loki, Alloy y el recomendador de VPA |
