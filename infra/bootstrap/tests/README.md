# bootstrap/tests/

`simulado.tftest.hcl`: `terraform test` con el proveedor de AWS simulado (`mock_provider`). Comprueba que el
plan de `bootstrap` se arma sin errores, sin credenciales ni acceso a AWS: sin dominio no crea la zona DNS
(`plan`) y con el subdominio de la hackatón sí (`zona_del_subdominio`). Se corre con `make probar` (desde
`infra/`), que usa una copia temporal para no tocar el `.terraform` de la carpeta.
