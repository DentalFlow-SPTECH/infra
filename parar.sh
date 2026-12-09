#!/usr/bin/env bash
# Para o Dental Flow. Os dados do banco continuam guardados para a próxima subida.
set -uo pipefail
cd "$(dirname "$0")"
DOCKER=(docker)
docker info >/dev/null 2>&1 || { docker info 2>&1 | grep -qi "permission denied" && DOCKER=(sudo docker); }
"${DOCKER[@]}" info >/dev/null 2>&1 || { echo "O Docker não está rodando; o Dental Flow já está parado."; exit 0; }
if "${DOCKER[@]}" compose version >/dev/null 2>&1; then COMPOSE=("${DOCKER[@]}" compose); else COMPOSE=(docker-compose); fi
"${COMPOSE[@]}" -p "${DENTALFLOW_PROJETO:-dentalflow}" down || exit 1
echo "Dental Flow parado. Os dados continuam guardados. Para subir de novo: ./subir.sh"
