# modules/monitoreo/

La plataforma de monitoreo del clúster, en el namespace `monitoreo`. Ver qué se mide y qué alertas hay en
[`docs/02-monitoreo.md`](../../../docs/02-monitoreo.md).

| Archivo | Qué hace |
| --- | --- |
| `main.tf` | Contraseña de Grafana en un Secret (`grafana-admin`; también es una salida, que `equipo` copia a Secrets Manager para el panel); kube-prometheus-stack (Prometheus con disco propio de 10 GiB, Alertmanager, Grafana con visor anónimo, node-exporter y kube-state-metrics); recomendador de VPA (no cambia pods; una réplica, sin PodDisruptionBudget); Loki en un solo proceso y Alloy, que lee los logs de la API de Kubernetes |
| `.terraform.lock.hcl` | Versiones exactas de los proveedores (helm, random) |

Variables: `selector_sistema` (dónde corren los pods), `logs_namespaces` (de qué namespaces junta logs Alloy)
y `alertas_desactivadas` (reglas que no aplican, por ejemplo en k3d). Output: `namespace`.

Grafana carga los dashboards de los ConfigMap con `grafana_dashboard=1`. Sin los ~25 que trae kube-prometheus-stack:
solo los que sirven para la hackatón, copiados del chart en `dashboards/` (CoreDNS, red y recursos por pod del
namespace, volúmenes persistentes y nodos; `local.dashboards`). El de los servidores está en `../juego/dashboards`.
