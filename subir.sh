#!/usr/bin/env bash
# Sobe o Dental Flow completo (banco, API, site e Swagger) com Docker no Linux, no macOS ou dentro do WSL.
# Opções:
#   --restaurar-apresentacao  guarda uma cópia do banco atual em backups/ e volta aos dados da apresentação
#   --publicado               usa as imagens publicadas no Docker Hub mesmo havendo o código ao lado
#   --sem-atualizar           não baixa as últimas alterações dos repositórios com git pull
#   --porta 5190              usa outra porta para o site (padrão 5180)
#   --porta-swagger 8081      usa outra porta para o Swagger (padrão 8080)
#   --sem-navegador           só exibe os endereços no terminal
set -uo pipefail
cd "$(dirname "$0")"
INFRA="$(pwd)"
RAIZ="$(dirname "$INFRA")"
PROJETO="${DENTALFLOW_PROJETO:-dentalflow}"  # outro nome permite uma segunda cópia isolada (testes)

restaurar=false; navegador=true; publicado=false; atualizar=true
porta="${WEB_PORT:-5180}"
porta_swagger="${SWAGGER_PORT:-8080}"
while [ $# -gt 0 ]; do
    case "$1" in
        --restaurar-apresentacao|--resetar) restaurar=true ;;
        --sem-navegador) navegador=false ;;
        --publicado) publicado=true ;;
        --sem-atualizar) atualizar=false ;;
        --porta|--porta-swagger)
            opcao="$1"
            shift
            if [ "$opcao" = --porta ]; then porta="${1:-}"; else porta_swagger="${1:-}"; fi ;;
        *) echo "Opção desconhecida: $1"; exit 2 ;;
    esac
    shift
done

verde() { printf '\033[32m%s\033[0m\n' "$*"; }
amarelo() { printf '\033[33m%s\033[0m\n' "$*"; }
falhar() { printf '\n\033[31m%s\033[0m\n' "$*"; exit 1; }
perguntar() { local r; read -r -p "$1 [S/n] " r </dev/tty || r=n; [[ -z "$r" || "$r" =~ ^[sSyY] ]]; }
for numero in "$porta" "$porta_swagger"; do
    [[ "$numero" =~ ^[0-9]{1,5}$ ]] && ((10#$numero >= 1 && 10#$numero <= 65535)) \
        || falhar 'Informe uma porta de 1 a 65535 em --porta e --porta-swagger.'
done
porta=$((10#$porta))
porta_swagger=$((10#$porta_swagger))
[ "$porta" != "$porta_swagger" ] || falhar 'O site e o Swagger usam portas diferentes. Use --porta ou --porta-swagger.'
sistema="$(uname -s)"

echo; echo "=== Dental Flow ==="

# 1. Docker: instala se faltar, inicia se estiver parado e usa sudo quando o usuário não tem permissão.
DOCKER=(docker)
if ! command -v docker >/dev/null 2>&1; then
    amarelo "O Docker não está instalado. O Dental Flow roda dentro dele."
    if [ "$sistema" = "Darwin" ]; then
        if command -v brew >/dev/null 2>&1 && perguntar "Instalar o Docker Desktop pelo Homebrew?"; then
            brew install --cask docker && open -a Docker
            falhar "Docker Desktop instalado. Aceite os termos na primeira abertura e rode ./subir.sh de novo."
        fi
        open "https://www.docker.com/products/docker-desktop/" 2>/dev/null
        falhar "Instale o Docker Desktop e rode ./subir.sh de novo."
    fi
    if perguntar "Instalar o Docker agora com o instalador oficial (pede a senha de administrador)?"; then
        curl -fsSL https://get.docker.com | sudo sh || falhar "A instalação do Docker falhou. Veja https://docs.docker.com/engine/install/"
        sudo systemctl enable --now docker >/dev/null 2>&1 || true
        sudo usermod -aG docker "$USER" >/dev/null 2>&1 || true
    else
        falhar "Instale o Docker (https://docs.docker.com/engine/install/) e rode ./subir.sh de novo."
    fi
fi
if ! docker info >/dev/null 2>&1; then
    if docker info 2>&1 | grep -qi "permission denied"; then
        amarelo "Seu usuário ainda não tem permissão no Docker; usando sudo."
        DOCKER=(sudo docker)
    elif [ "$sistema" = "Darwin" ]; then
        amarelo "Abrindo o Docker Desktop..."; open -a Docker 2>/dev/null || true
    elif grep -qi microsoft /proc/version 2>/dev/null; then
        amarelo "Abra o Docker Desktop no Windows (com a integração do WSL ligada). Aguardando..."
    else
        amarelo "Iniciando o serviço do Docker (pode pedir a senha de administrador)..."
        sudo systemctl start docker 2>/dev/null || sudo service docker start 2>/dev/null || true
    fi
    for _ in $(seq 60); do "${DOCKER[@]}" info >/dev/null 2>&1 && break; sleep 5; done
    "${DOCKER[@]}" info >/dev/null 2>&1 || falhar "O Docker não respondeu em 5 minutos. Inicie o Docker e rode ./subir.sh de novo."
fi
if "${DOCKER[@]}" compose version >/dev/null 2>&1; then
    COMPOSE=("${DOCKER[@]}" compose); v2=true
elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE=(docker-compose); [ "${DOCKER[0]}" = sudo ] && COMPOSE=(sudo docker-compose); v2=false
else
    falhar "Falta o Docker Compose. Instale o plugin: https://docs.docker.com/compose/install/"
fi

# 2. Últimas alterações dos repositórios (só quando não há alterações locais pendentes)
atualizar_repo() {
    local pasta="$1" nome; nome="$(basename "$pasta")"
    [ -d "$pasta/.git" ] && command -v git >/dev/null 2>&1 || return 0
    if [ -n "$(git -C "$pasta" status --porcelain 2>/dev/null)" ]; then echo "  $nome: há alterações locais; mantendo como está."; return 0; fi
    git -C "$pasta" rev-parse --abbrev-ref '@{u}' >/dev/null 2>&1 || return 0
    if git -C "$pasta" pull --ff-only --quiet >/dev/null 2>&1; then echo "  $nome: atualizado."
    else amarelo "  $nome: não foi possível atualizar (sem internet ou versão diferente); usando a versão local."; fi
}
arquivos=(-f docker-compose.yml)
usar_codigo=false
if ! $publicado && [ -f "$RAIZ/backend/Dockerfile" ] && [ -f "$RAIZ/frontend/Dockerfile" ]; then usar_codigo=true; fi
if $atualizar; then
    echo "Buscando a versão mais recente..."
    atualizar_repo "$INFRA"
    if $usar_codigo; then atualizar_repo "$RAIZ/backend"; atualizar_repo "$RAIZ/frontend"; fi
fi
if $usar_codigo; then
    arquivos+=(-f docker-compose.build.yml)
    echo "Montando a API e o site a partir do código desta pasta (a primeira vez leva alguns minutos)."
else
    echo "Usando as versões publicadas no Docker Hub."
fi
arquivos+=(-f docker-compose.swagger.yml)
compose() { "${COMPOSE[@]}" -p "$PROJETO" "${arquivos[@]}" "$@"; }

# 3. Configuração da apresentação: portas, dados e chave das sessões
definir_env() {
    touch .env
    grep -v "^$1=" .env > .env.tmp || true
    echo "$1=$2" >> .env.tmp
    mv .env.tmp .env
}
definir_env WEB_PORT "$porta"
definir_env SWAGGER_PORT "$porta_swagger"
export WEB_PORT="$porta" SWAGGER_PORT="$porta_swagger"
definir_env DB_INIT_SQL apresentacao.sql
if ! grep -q '^JWT_SECRET=.\+' .env; then
    definir_env JWT_SECRET "$(head -c 48 /dev/urandom | base64 | tr -d '\n/+=')"
fi

# 4. Confere as portas antes de iniciar ou restaurar a apresentação.
confirmar_porta() {
    local numero="$1" alternativa="$2" oferecer_parar="$3" ocupantes outros p ocupada=false
    ocupantes=$("${DOCKER[@]}" ps --filter "publish=$numero" \
        --format '{{if .Label "com.docker.compose.project"}}{{.Label "com.docker.compose.project"}}{{else}}(fora do Compose){{end}}' 2>/dev/null)
    outros=$(printf '%s\n' "$ocupantes" | grep -vFx "$PROJETO" | sort -u)
    if [[ "$outros" == *'(fora do Compose)'* ]] || { [ -n "$outros" ] && ! "$oferecer_parar"; }; then
        falhar "A porta $numero está com outro container do Docker. Libere a porta ou use: $alternativa"
    fi
    if [ -n "$outros" ]; then
        if perguntar "A porta $numero está com outra cópia do sistema (${outros//$'\n'/, }). Parar essa cópia? Os dados dela ficam guardados."; then
            for p in $outros; do "${DOCKER[@]}" stop $("${DOCKER[@]}" ps -q --filter "label=com.docker.compose.project=$p") >/dev/null; done
        else
            falhar "Escolha outra porta, por exemplo: $alternativa"
        fi
    elif [ -z "$ocupantes" ]; then
        if command -v ss >/dev/null 2>&1; then ss -ltn 2>/dev/null | grep -q "[:.]$numero[[:space:]]" && ocupada=true
        elif command -v lsof >/dev/null 2>&1; then lsof -iTCP:"$numero" -sTCP:LISTEN >/dev/null 2>&1 && ocupada=true; fi
        $ocupada && falhar "A porta $numero está sendo usada por outro programa. Feche-o ou use: $alternativa"
    fi
}
confirmar_porta "$porta_swagger" './subir.sh --porta-swagger 8081' false
confirmar_porta "$porta" './subir.sh --porta 5190' true

# 5. Restaurar a apresentação: guarda o banco atual e recria o volume
if $restaurar; then
    db="$(compose ps -q db 2>/dev/null | head -n 1)"
    if [ -n "$db" ]; then
        mkdir -p backups
        arquivo="backups/antes_de_restaurar_$(date +%Y%m%d_%H%M%S).sql"
        echo "Guardando o banco atual em infra/$arquivo..."
        if ! { compose exec -T db sh -c 'MYSQL_PWD=$MYSQL_ROOT_PASSWORD mysqldump -uroot --single-transaction --routines dentalFlow > /tmp/dentalflow_backup.sql' \
               && "${DOCKER[@]}" cp "$db:/tmp/dentalflow_backup.sql" "$arquivo" >/dev/null; }; then
            perguntar "Não consegui guardar uma cópia do banco atual. Restaurar mesmo assim?" || exit 1
        fi
    fi
    echo "Voltando o banco aos dados da apresentação..."
    compose down --volumes --remove-orphans || falhar "Não foi possível apagar o banco atual."
fi

# 6. Subir
echo "Subindo banco, API com Swagger e site..."
subida=(up --detach --remove-orphans)
$usar_codigo && subida+=(--build)
$v2 && subida+=(--wait --wait-timeout 900)
if ! compose "${subida[@]}"; then
    echo; amarelo "Últimas mensagens dos serviços:"
    compose logs --tail 30 backend db web
    falhar "Não foi possível subir o sistema. Veja as mensagens acima."
fi

url="http://localhost:$porta"
base_api='/dentalflow-api/v1'
swagger_url="http://127.0.0.1:$porta_swagger$base_api/swagger-ui.html"
pronto=false
for _ in $(seq 90); do
    if command -v curl >/dev/null 2>&1; then curl -fs -m 5 -o /dev/null "http://127.0.0.1:$porta" && { pronto=true; break; }
    elif command -v wget >/dev/null 2>&1; then wget -q -T 5 -O /dev/null "http://127.0.0.1:$porta" && { pronto=true; break; }
    else pronto=true; break; fi
    sleep 3
done
$pronto || falhar "Os serviços subiram, mas $url não respondeu. Rode ./subir.sh de novo ou veja: docker compose -p dentalflow logs"

verificar_swagger() {
    local caminho="$base_api/$1"
    if command -v curl >/dev/null 2>&1; then curl -fsSL -m 15 -o /dev/null "http://127.0.0.1:$porta_swagger$caminho"
    elif command -v wget >/dev/null 2>&1; then wget -q -T 15 -O /dev/null "http://127.0.0.1:$porta_swagger$caminho"
    else compose exec -T backend curl -fsSL -m 15 -o /dev/null "http://127.0.0.1:8080$caminho"; fi
}
verificar_swagger v3/api-docs && verificar_swagger swagger-ui.html \
    || falhar "O site subiu, mas o Swagger não está pronto em $swagger_url. Veja: docker compose -p $PROJETO logs backend"

echo
verde "Dental Flow no ar: $url"
verde "Swagger no ar: $swagger_url"
echo "Entre com ana (dentista), carla ou marina (recepção). A senha está no README da infra."
echo "Para parar: ./parar.sh. Para voltar aos dados da apresentação: ./subir.sh --restaurar-apresentacao"
abrir_navegador() {
    if [ "$sistema" = "Darwin" ]; then open "$1"
    elif grep -qi microsoft /proc/version 2>/dev/null; then cmd.exe /c start "" "$1" >/dev/null 2>&1 || wslview "$1" >/dev/null 2>&1
    else xdg-open "$1" >/dev/null 2>&1; fi || true
}
if $navegador; then
    abrir_navegador "$url"
    abrir_navegador "$swagger_url"
fi
