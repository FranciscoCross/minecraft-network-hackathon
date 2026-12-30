#!/usr/bin/env bash
# Descarga las dependencias de los generadores de imágenes (no se versionan).
# Requiere: node/npm, python3 y playwright para Python con Chromium.
set -euo pipefail
cd "$(dirname "$0")"

# Fuentes (licencia OFL) para los banners
pushd banners >/dev/null
for pkg in @fontsource/poppins @fontsource/press-start-2p @fontsource/jetbrains-mono; do
  npm pack "$pkg@5.3.0" >/dev/null  # la versión de las rutas de banner.html
done
for f in fontsource-*.tgz; do
  d="${f%.tgz}"; rm -rf "$d"; tar xzf "$f" && mv package "$d" && rm "$f"
done
popd >/dev/null

# Íconos de arquitectura de AWS (paquete npm aws-icons, licencia MIT)
pushd arquitectura >/dev/null
rm -rf icons && mkdir icons && cd icons
npm pack aws-icons@3.3.0 >/dev/null && tar xzf aws-icons-3.3.0.tgz && rm aws-icons-3.3.0.tgz
popd >/dev/null

echo "Listo. Ver tools/README.md para generar las imágenes."
