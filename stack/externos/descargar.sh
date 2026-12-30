#!/usr/bin/env bash
# Verifica el hash de los archivos externos y los baja solo si faltan. No están en el repositorio:
# origen, licencia y qué cuidar en LICENCIAS.md.
#
# lobby.zip: mapa "Server HUB" de DarkRossi (construido por remcov1 y Kymma).
#   https://www.planetminecraft.com/project/server-hub-3494648/
#   Permiso: "Anyone may use this for their server network, no need to ask permission!"
#   Cubre usarlo en un servidor, no publicarlo: no subirlo a un repositorio público (LICENCIAS.md).
#
# BSkyBlock.jar: addon de BentoBox (EPL-2.0) que va en plugins/BentoBox/addons/,
#   donde la variable PLUGINS de la imagen no puede ponerlo.
#   https://modrinth.com/plugin/bskyblock
set -euo pipefail
cd "$(dirname "$0")"

verificar() { # archivo algoritmo hash
  [[ -f "$1" ]] && echo "$3  $1" | "${2}sum" -c --quiet 2>/dev/null
}

bajar() { # destino algoritmo hash url
  local destino=$1 alg=$2 hash=$3 url=$4
  if verificar "$destino" "$alg" "$hash"; then echo "$destino: ya está y es correcto"; return; fi
  curl -fsSL -o "$destino.tmp" "$url"
  verificar "$destino.tmp" "$alg" "$hash" || { echo "$destino: el hash no coincide; no se usa" >&2; rm -f "$destino.tmp"; exit 1; }
  mv "$destino.tmp" "$destino"
  echo "$destino: descargado y verificado"
}

lobby_sha=4fbee8b31783fd96552a5b171ce6a1e1ea2376ab86486ec3b6e2a5cd27817516
if verificar lobby.zip sha256 "$lobby_sha"; then
  echo "lobby.zip: ya está y es correcto"
else
  # MediaFire devuelve una página; el enlace directo (temporal) está en el botón de descarga.
  pagina=https://www.mediafire.com/download/yzbq8er6b0imd7d/world.zip
  url=$(curl -fsSL "$pagina" | grep -oE 'href="https?://download[0-9]*\.mediafire\.com/[^"]+"' | head -1 | cut -d'"' -f2)
  [[ -n "$url" ]] || { echo "No encontré el enlace de descarga en $pagina" >&2; exit 1; }
  bajar lobby.zip sha256 "$lobby_sha" "$url"
fi

bajar BSkyBlock.jar sha512 \
  ab31116d8e58f5b67931ed711ccb95cc04957692e762ae103accf03c6843745cdf57e3c80875b8ec01097b4b415079ed9ea28349e2d72332c2aba6a5c26c7a26 \
  https://cdn.modrinth.com/data/ASGn77Qd/versions/3kLVOQCM/BSkyBlock-1.20.0.jar
