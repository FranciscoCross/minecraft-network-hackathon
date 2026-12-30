# Cómo contribuir

- **Antes de abrir un cambio en `infra/`:** `make -C infra probar` (Terraform con proveedores simulados y pruebas de
  Python, sin credenciales de AWS). La primera vez baja los proveedores y los archivos externos.
- **Fallas nuevas:** tienen que ser de red (DNS, puertos, firewall, ruteo, UDP, sistema operativo), no de
  configuración interna de Minecraft. Documentarlas en `docs/03-fallas-hackaton.md` (síntoma, solución, chequeo del
  validador) y sumar su prueba.
- **Binarios de terceros:** no se suben al repositorio. Se agregan a `fuentes.txt` (sha256 y URL) con su licencia en
  `LICENCIAS.md`; los baja `descargar.sh`.
- **Nunca** incluir credenciales, IDs de cuentas reales, IPs propias ni dominios propios: usar los ejemplos
  (`<ID_CUENTA_AWS>`, `203.0.113.10`, `minecraft.example.com`).
- Documentación en español neutro.
