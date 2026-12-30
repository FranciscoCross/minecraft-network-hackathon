# compartido/tests/

`simulado.tftest.hcl`: `terraform test` con el proveedor de AWS simulado (`mock_provider`), sin credenciales.

| Prueba | Qué comprueba |
| --- | --- |
| `sin_dominio` | El plan con los valores por defecto: sin subdominio, sin presupuesto y sin organizadores; no busca la zona y `zona_id`/`zona_ns` quedan en null |
| `con_todo` | El plan con subdominio, presupuesto, correos de aviso y un organizador |
| `dominio_de_la_hackaton` | Toma el subdominio de `hackaton.auto.tfvars` y publica la zona de `bootstrap` (simulada) en `zona_id` y `zona_ns` |

Se corre con `make probar` desde `infra/`. Necesita los archivos de `../../stack/externos/` (`make externos`).
