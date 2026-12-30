# panel/tests/

Pruebas sin AWS del panel. Las corre `make probar` desde `infra/` (sobre una copia, con archivos vacíos en lugar de
lo que arma `construir.sh`).

| Archivo | Qué comprueba |
| --- | --- |
| `simulado.tftest.hcl` | `terraform test` con el proveedor de AWS simulado y las Lambdas reemplazadas (`override_module`): con dominio, el panel en `panel.<dominio>` con sus registros DNS; Cognito con MFA obligatorio y sin registro abierto; el cliente público con código y PKCE; el validador apagado al nacer; CodeBuild sin perfil, sin lista fija de equipos y con `tarea.sh` en un buildspec válido (cada comando es texto); sin login solo el tablero y el canal del cliente; sin dominio, sin DNS |
| `test_api.py` | `lambda/api.py` con boto3 simulado: el tablero sin nombres de fallas ni equipos dados de baja; el estado con la lista, el clúster y las direcciones de cada equipo; alta al final, reactivación en su lugar y baja solo sin clúster; nombres inválidos; la contraseña de consola y la de Grafana; el detalle de un equipo (direcciones, DNS, servicios, chequeos en vivo simulados, uno que falla sin cortar los demás); validación de los pedidos; un trabajo por equipo libre y el tiempo de cada acción; prender el validador; reiniciar todo (apaga el validador, repara solo los equipos con clúster, avisa cuánto esperar al ciclo en curso y vacía los canales); comenzar el juego solo sin puntos de los ensayos, sin fallas sembradas ni trabajos en curso; el canal del cliente: la organización lo lee con los síntomas abiertos y escribe como el cliente, el equipo lo abre solo con la firma de su enlace, no ve el síntoma ni quién escribió, y responde con texto limpio y acotado |
| `test_catalogo.py` | `catalogo.py` contra la guía: cada falla de `fallas.sh` tiene su síntoma, solución, chequeo y puntos en `docs/03-fallas-hackaton.md`; A5 comparte nota y chequeo; una falla sin documentar hace fallar la construcción |

```bash
python3 -I infra/panel/tests/test_api.py        # solo la API
python3 -I infra/panel/tests/test_catalogo.py   # solo el catálogo
```

Las del cliente simulado (`../../validador/tests/test_cliente.py`, también en `make probar`): consulta SRV contra un DNS
falso (con nombre comprimido y NXDOMAIN), motivo de desconexión en JSON y en NBT, login contra un proxy falso que
llega al lobby o lo rechaza, y las reglas de los mensajes (queja al segundo ciclo, insistencias, cierre, "volvió a
pasar" sin repetir el saludo, cambio de motivo solo si se repite dos ciclos, el nombre y el login comparados con su
ronda, errores de la sonda que no son quejas, sin dato que no corta la racha, cortes periódicos de D1 y que ningún
texto diga la causa).
