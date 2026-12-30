#!/usr/bin/env bash
# Compila el plugin con Maven en Docker (Java 25, como la API 4.2.0 de Velocity) y deja despertador.jar en esta
# carpeta. El jar va en git: el módulo juego lo monta en el proxy desde un ConfigMap, sin compilar al desplegar.
# Al cambiar el código: correrlo y commitear el jar.
set -euo pipefail
cd "$(dirname "$0")"

docker run --rm -u "$(id -u):$(id -g)" -e MAVEN_CONFIG=/tmp/m2 -v "$PWD:/src" -w /src \
  -v "$PWD/.m2:/tmp/m2" maven:3.9.11-eclipse-temurin-25 \
  mvn -q -B -Dmaven.repo.local=/tmp/m2/repository package
cp target/despertador.jar despertador.jar
rm -rf target
ls -l despertador.jar
