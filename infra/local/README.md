# local/

**El mismo juego y monitoreo que en EKS, sobre k3d en la laptop**, para probar antes de gastar en AWS. Usa
los módulos de `../modules` sin cambios y deja afuera lo propio de AWS (Auto Mode, NLB, NACL, IAM).

| Archivo | Qué hace |
| --- | --- |
| `Makefile` | `cluster`, `imagen`, `apply`, `estado`, `grafana` y `destruir` (`make -C infra/local <objetivo>`) |
| `cluster.sh` | Crea el clúster k3d `mcnet` con la forma de EKS: un nodo de sistema y un nodo de juego por servidor, con las mismas etiquetas y taints, más un nodo "grande" para practicar escalado vertical. Los discos de los mundos se pueden mover entre nodos, como EBS |
| `main.tf` | Raíz de Terraform (estado local): `../modules/monitoreo` y `../modules/juego` con perfiles a escala de laptop, proxy y mapa expuestos en `localhost` y artefactos leídos de `stack/externos` |
| `servidores.auto.tfvars.json` | Los servidores del entorno local y su perfil; `pruebas/escalar.sh` lo modifica |
| `.terraform.lock.hcl` | Versiones exactas de los proveedores |
| `pruebas/` | Pruebas de resiliencia y escalado contra el clúster local ([README](pruebas/README.md)) |

Uso y requisitos (k3d, ~14 GB de RAM libres): ver "Probar en local" en [`../README.md`](../README.md#probar-en-local-k3d).
Publica Minecraft Java en `localhost:25565`, Bedrock en `localhost:19132` (UDP), el mapa en `http://localhost:8100`
y Plan en `http://localhost:8804`. En un clúster creado antes de que existiera ese puerto:
`k3d cluster edit mcnet --port-add "8804:8804@loadbalancer"`.
