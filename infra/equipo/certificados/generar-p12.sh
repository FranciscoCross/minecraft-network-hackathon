#!/usr/bin/env bash
# Pasa el paquete de CA de RDS de una región (rds-<región>-bundle.pem) a un almacén PKCS12 sin contraseña
# (rds-<región>-bundle.p12): el driver MySQL Connector/J que usa Plan lee CA de JKS o PKCS12, no de PEM.
# Son certificados públicos: el almacén no protege nada, por eso sin contraseña (Java 18 o más nuevo lo lee así).
#   generar-p12.sh [región]   (sa-east-1 si no se indica)
# https://dev.mysql.com/doc/connector-j/en/connector-j-connp-props-security.html
set -euo pipefail
cd "$(dirname "$0")"
region=${1:-sa-east-1}
pem=rds-$region-bundle.pem
p12=rds-$region-bundle.p12
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT

awk -v d="$tmp" '/BEGIN CERTIFICATE/{n++} {print > (d "/ca-" n ".pem")}' "$pem"
rm -f "$p12"
for c in "$tmp"/ca-*.pem; do
  cn=$(openssl x509 -in "$c" -noout -subject -nameopt multiline | sed -n 's/^ *commonName *= *//p')
  keytool -importcert -noprompt -storetype PKCS12 -keystore "$p12" -storepass sin-clave \
    -alias "$cn" -file "$c" \
    -J-Dkeystore.pkcs12.certProtectionAlgorithm=NONE -J-Dkeystore.pkcs12.macAlgorithm=NONE >/dev/null
done
keytool -list -storetype PKCS12 -keystore "$p12" -storepass sin-clave | grep -c trustedCertEntry | xargs echo "certificados en $p12:"
