#!/usr/bin/env bash
# Sobe o Dental Flow completo com Docker: banco com os dados da apresentação, API Spring Boot e frontend.
# Uso:
#   ./subir.sh                  sobe (ou atualiza) e abre o navegador
#   ./subir.sh --resetar        descarta o que foi alterado no banco e volta aos dados da apresentação
#   ./subir.sh --sem-navegador  não abre o navegador no final
set -euo pipefail
cd "$(dirname "$0")"

resetar=false
navegador=true
for opcao in "$@"; do
    case "$opcao" in
        --resetar) resetar=true ;;
        --sem-navegador) navegador=false ;;
        *) echo "Opção desconhecida: $opcao"; exit 2 ;;
    esac
done

compose=(docker compose)

if ! command -v docker >/dev/null 2>&1; then
    echo "Docker não encontrado. Instale: https://docs.docker.com/engine/install/"
    exit 1
fi
if ! docker info >/dev/null 2>&1; then
    echo "O Docker não está rodando (ou falta permissão). Inicie o Docker e tente de novo."
    exit 1
fi
if ! docker compose version >/dev/null 2>&1; then
    echo "Falta o Docker Compose v2 (comando 'docker compose')."
    exit 1
fi

if $resetar; then
    echo "Voltando o banco aos dados da apresentação..."
    "${compose[@]}" down -v
fi

echo "Subindo banco, API e frontend (baixando as imagens publicadas)..."
"${compose[@]}" up -d --wait --wait-timeout 300

# Consulta a porta resolvida pelo Compose, incluindo sobrescritas via .env.
porta=$("${compose[@]}" port web 80 | head -n 1)
url="http://localhost:${porta##*:}"

echo
echo "Dental Flow no ar: $url"
echo "Entre com ana (dentista) ou carla (recepção). A senha está no README."
echo "Para parar: ./parar.sh"
if $navegador; then
    (xdg-open "$url" || open "$url") >/dev/null 2>&1 || true
fi
