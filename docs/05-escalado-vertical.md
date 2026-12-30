# Runbook: escalado vertical de un servidor de Minecraft

8 de octubre de 2026 · Craftech

Un servidor con mundo propio (survival, skyblock) **no escala horizontalmente**: es un solo mundo y la
lógica del juego corre en un hilo. Cuando se queda corto hay que darle más CPU y memoria a ese único
servidor. El cambio vive en el código (perfil en Terraform), así que se mantiene.

## Perfiles

| Perfil | EKS (CPU / memoria / heap) | Local k3d (CPU / memoria / heap) |
| --- | --- | --- |
| chico | 2 / 3 GiB / 70 % | 1 / 1,5 GiB / 50 % |
| mediano | 4 / 6 GiB / 70 % | 2 / 2,5 GiB / 65 % |
| grande | 8 / 12 GiB / 70 % | 3 / 3,5 GiB / 70 % |

El heap de Java es un porcentaje del límite del contenedor (`INIT_MEMORY`/`MAX_MEMORY` con `%`, que la
imagen traduce a `-XX:InitialRAMPercentage`/`MaxRAMPercentage`;
[opciones JVM de itzg](https://docker-minecraft-server.readthedocs.io/en/latest/configuration/jvm-options/)):
cambiar de perfil cambia todo junto. La memoria fuera del heap es casi fija (~450 a 650 MB con estos
plugins), por eso en contenedores chicos el porcentaje es menor.

## Cuándo escalar

| Señal | Dónde se ve | Umbral |
| --- | --- | --- |
| Presupuesto del tick | Alerta `TickCercaDelLimite`; dashboard → Saturación | > 60 % durante 3 min |
| CPU frenada por el límite | Dashboard → Tiempo frenado | > 25 % sostenido: más CPU sí ayuda |
| Heap usado | Alerta `HeapCercaDelLimite`; dashboard → Escalado vertical | > 85 % durante 3 min |
| Memoria del contenedor | Alertas `MemoriaAlLimite`, `TerminadoPorMemoria` | > 95 % o un OOMKilled |
| Recomendación del VPA | Dashboard → Escalado vertical; `kubectl -n juego get vpa` | Por encima del límite del perfil |

- **La memoria del contenedor sola no sirve como señal temprana**: con Aikar el heap se reserva entero al
  arrancar y el contenedor siempre se ve alto. Importa el heap *usado* y la memoria fuera del heap.
- **Si el tick está alto pero la CPU no está frenada**, más núcleos no lo arreglan (el tick usa uno):
  buscar la causa (entidades, chunks, redstone) antes de escalar.
- **El VPA subestima la CPU cuando el límite la está frenando**: mide lo que el servidor pudo usar.
- Los jugadores son contexto, no la señal: 100 jugadores quietos no cargan lo mismo que 100 explorando.

## Procedimiento

1. Avisar a los jugadores (habrá un corte de ~15 a 20 s en local; en EKS más si Auto Mode tiene que crear
   el nodo. Velocity los manda al lobby).
2. Escalar:
   ```bash
   infra/local/pruebas/escalar.sh survival mediano     # local
   # EKS: cambiar el perfil del servidor en el tfvars del equipo y make -C infra plan apply EQUIPO=<equipo>
   ```
   El script guarda el mundo (`save-all flush`), cambia el perfil en `servidores.auto.tfvars.json`, aplica
   y mide el corte. El pod se recrea con más recursos; si no entra en su nodo, se muda (en EKS Auto Mode
   crea un nodo a medida en la zona del disco EBS; en local va al nodo "grande").
3. Verificar: dashboard (tick, heap, CPU frenada), `kubectl -n juego get pod <servidor>-0 -o wide`.

## Por qué el corte es corto

El corte es casi todo arranque del servidor, no el disco. Para acortarlo (detalle en
`infra/local/pruebas/README.md`):

- **Imagen precargada** (`infra/imagenes/paper/`): Paper, los plugins y las configuraciones por defecto
  vienen adentro, con checksum. El arranque no consulta la red.
- **Más CPU solo al arrancar** ([kube-startup-cpu-boost](https://github.com/google/kube-startup-cpu-boost)):
  duplica pedido y límite de CPU hasta que el pod está listo y los devuelve sin reiniciarlo. Paper arranca
  en ~10 s en vez de ~18 s. La JVM queda fijada a los núcleos del perfil (`-XX:ActiveProcessorCount`)
  para no quedarse con hilos de más ([efectos secundarios](https://github.com/google/kube-startup-cpu-boost#side-effects)).
- **Sondas sin el retraso de 30 s** del chart: el pod queda listo apenas Paper responde.

En EKS el aumento también sube el pedido de CPU durante el arranque, y Auto Mode elige el nodo por el
pedido: puede crear un nodo más grande que lo necesario. Por eso está apagado por defecto en el módulo
(`arranque_rapido`); decidirlo al medir en AWS.

## Si sale mal

- **El pod queda `Pending`**: el perfil no entra en ningún nodo o el disco no puede seguirlo. El script
  muestra el motivo. Volver al perfil anterior **y borrar el pod a mano**: un StatefulSet no reemplaza
  solo un pod que nunca llegó a estar listo
  ([forced rollback](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/#forced-rollback)).
- **El disco no puede moverse**: con almacenamiento local de instancia (NVMe) el servidor queda atado a su
  nodo y no puede escalar así. Con EBS se mueve dentro de la zona.
- **El servidor se apaga solo al generar mucho mundo de golpe** (código 70, watchdog de Paper): un comando
  que genera cientos de chunks en un tick lo bloquea más de 60 s. Pregenerar el mapa o hacerlo de a poco.

## Resultado de la práctica en local (2026-10-08, actualizado 2026-10-09)

Survival en perfil chico con 1600 chunks forzados y 4500 entidades: tick de 81 a 131 %, CPU frenada 50 a
100 %, memoria del contenedor 98 % y, al sumar entidades, **OOMKilled** (alertas `TerminadoPorMemoria` y
`ContenedorReiniciado` en *firing*). El VPA recomendó 1168m de CPU y 2,2 GB de memoria. Escalado a
mediano: se mudó al nodo grande con su disco, **67 s sin responder**, el mundo intacto. Con la misma carga:
memoria 69 %, CPU frenada 0 %, CPU al 6 a 8 % de su límite. La vuelta a chico tardó 90 s. Con el arranque rápido (9/10): 15 s sin responder al escalar y 20 s al volver.

## Para practicar

`infra/local/pruebas/carga.sh` simula carga sin clientes (chunks explorados de a poco, entidades) y
`infra/local/pruebas/06-escalado.sh` corre el ejercicio entero: carga → alerta → VPA → escalar → verificar
el mundo → volver.
