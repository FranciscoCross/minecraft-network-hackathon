"""Pruebas de catalogo.py sin AWS: cada falla de fallas.sh tiene en docs/03-fallas-hackaton.md su síntoma, su solución
y su chequeo (si alguien agrega una falla sin documentarla, el panel no tendría qué mostrar). make probar las corre.

    python3 -I infra/panel/tests/test_catalogo.py
"""
import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

PANEL = Path(__file__).resolve().parent.parent
INFRA = PANEL.parent
GUIA = INFRA.parent / "docs" / "03-fallas-hackaton.md"


class PruebaCatalogo(unittest.TestCase):
    def armar(self, ids, guia=GUIA):
        entrada = json.dumps([{"id": i, "clave": i, "valor": "", "descripcion": "", "variantes": []} for i in ids])
        return subprocess.run([sys.executable, "-I", str(PANEL / "catalogo.py"), str(guia)], input=entrada,
                              capture_output=True, text=True, timeout=30)

    def test_todas_las_fallas_documentadas(self):
        ids = sorted(set(re.findall(r"^clave\[([a-z0-9-]+)\]=", (INFRA / "fallas.sh").read_text(), re.M)))
        self.assertGreaterEqual(len(ids), 8)
        r = self.armar(ids)
        self.assertEqual(r.returncode, 0, r.stderr)
        for f in json.loads(r.stdout):
            for campo in ("cambia", "sintoma", "solucion", "chequeo"):
                self.assertTrue(f.get(campo), f"{f['id']} sin {campo}")
            self.assertIsInstance(f.get("puntos"), int, f["id"])
            self.assertNotIn("](", f["sintoma"] + f["solucion"], f"{f['id']}: quedó un enlace de Markdown")

    def test_notas_y_a5_compartida(self):
        por_id = {f["id"]: f for f in json.loads(self.armar(["ruta-nat", "host-grafana", "nacl-udp"]).stdout)}
        self.assertTrue(por_id["ruta-nat"]["nota"])  # la nota de la imagen precargada
        self.assertEqual(por_id["host-grafana"]["nota"], "")
        self.assertEqual(por_id["nacl-udp"]["puntos"], 200)  # su chequeo es el suyo, no el de A5

    def test_falla_sin_documentar(self):
        r = self.armar(["dns-srv", "z9"])
        self.assertEqual(r.returncode, 1)
        self.assertIn("z9", r.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=1)
