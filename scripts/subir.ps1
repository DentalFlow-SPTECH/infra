# Sobe o Dental Flow completo (banco, API, site e Swagger) com Docker. Chamado por subir.cmd.
# Opções:
#   --restaurar-apresentacao  guarda uma cópia do banco atual em backups\ e volta aos dados da apresentação
#   --publicado               usa as imagens publicadas no Docker Hub mesmo havendo o código ao lado
#   --sem-atualizar           não baixa as últimas alterações dos repositórios com git pull
#   --porta 5190              usa outra porta para o site (padrão 5180)
#   --porta-swagger 8081      usa outra porta para o Swagger (padrão 8080)
#   --sem-navegador           só exibe os endereços no terminal
. (Join-Path $PSScriptRoot 'comum.ps1')

$opcoes = @($args)
$restaurar = ($opcoes -contains '--restaurar-apresentacao') -or ($opcoes -contains '--resetar')
$navegador = -not ($opcoes -contains '--sem-navegador')
$publicado = $opcoes -contains '--publicado'
$atualizar = -not ($opcoes -contains '--sem-atualizar')
function Get-Porta($opcao, $padrao) {
    $indice = [array]::IndexOf($opcoes, $opcao)
    $valor = if ($indice -ge 0) { $opcoes[$indice + 1] } else { $padrao }
    $numero = 0
    if ($valor -notmatch '^[0-9]{1,5}$' -or -not [int]::TryParse([string]$valor, [ref]$numero) -or $numero -lt 1 -or $numero -gt 65535) {
        Falhar "Informe uma porta de 1 a 65535 em $opcao."
    }
    return $numero
}
$porta = Get-Porta '--porta' $(if ($env:WEB_PORT) { $env:WEB_PORT } else { 5180 })
$portaSwagger = Get-Porta '--porta-swagger' $(if ($env:SWAGGER_PORT) { $env:SWAGGER_PORT } else { 8080 })
if ($porta -eq $portaSwagger) { Falhar 'O site e o Swagger usam portas diferentes. Use --porta ou --porta-swagger.' }

Escrever ''
Escrever '=== Dental Flow ===' 'Cyan'

# 1. Docker
Initialize-Docker
Initialize-Compose
if ($script:ModoDocker -eq 'wsl') { Escrever 'Usando o Docker do WSL.' }

# 2. Últimas alterações dos repositórios (só quando não há alterações locais pendentes)
function Update-Repositorio($pasta) {
    if (-not (Test-Path (Join-Path $pasta '.git'))) { return }
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return }
    $nome = Split-Path $pasta -Leaf
    if (git -C $pasta status --porcelain 2>$null) { Escrever "  $nome`: há alterações locais; mantendo como está."; return }
    git -C $pasta rev-parse --abbrev-ref '@{u}' *> $null
    if ($LASTEXITCODE -ne 0) { return }
    git -C $pasta pull --ff-only --quiet *> $null
    if ($LASTEXITCODE -eq 0) { Escrever "  $nome`: atualizado." }
    else { Escrever "  $nome`: não foi possível atualizar (sem internet ou versão diferente); usando a versão local." 'Yellow' }
}
$backend = Join-Path $script:Raiz 'backend'
$frontend = Join-Path $script:Raiz 'frontend'
$usarCodigo = (-not $publicado) -and (Test-Path (Join-Path $backend 'Dockerfile')) -and (Test-Path (Join-Path $frontend 'Dockerfile'))
if ($atualizar) {
    Escrever 'Buscando a versão mais recente...'
    Update-Repositorio $script:Infra
    if ($usarCodigo) { Update-Repositorio $backend; Update-Repositorio $frontend }
}
if ($usarCodigo) {
    $script:ArquivosCompose += @('-f', 'docker-compose.build.yml')
    Escrever 'Montando a API e o site a partir do código desta pasta (a primeira vez leva alguns minutos).'
} else {
    Escrever 'Usando as versões publicadas no Docker Hub.'
}
$script:ArquivosCompose += @('-f', 'docker-compose.swagger.yml')

# 3. Configuração da apresentação: portas, dados e chave das sessões
Set-ConfigEnv 'WEB_PORT' $porta
Set-ConfigEnv 'SWAGGER_PORT' $portaSwagger
$env:WEB_PORT = "$porta"
$env:SWAGGER_PORT = "$portaSwagger"
Set-ConfigEnv 'DB_INIT_SQL' 'apresentacao.sql'
if (-not (Get-ConfigEnv 'JWT_SECRET')) {
    $bytes = New-Object byte[] 48
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    Set-ConfigEnv 'JWT_SECRET' (([Convert]::ToBase64String($bytes)) -replace '[+/=]', '')
}

# 4. Confere as portas antes de iniciar ou restaurar a apresentação.
function Confirmar-Porta($numero, $alternativa, $oferecerParar) {
    # {{.Labels}} evita aspas no formato, que o PowerShell 5.1 não repassa direito a programas externos.
    $ocupantes = @(Invoke-Docker ps --filter "publish=$numero" --format '{{.Labels}}' 2>$null | ForEach-Object {
        if ($_ -match 'com\.docker\.compose\.project=([^,]+)') { $Matches[1] } else { '(fora do Compose)' } })
    $outros = @($ocupantes | Where-Object { $_ -ne $script:Projeto } | Select-Object -Unique)
    if ($outros -contains '(fora do Compose)' -or ($outros.Count -gt 0 -and -not $oferecerParar)) {
        Falhar "A porta $numero está com outro container do Docker. Libere a porta ou use: $alternativa"
    }
    if ($outros.Count -gt 0) {
        $lista = $outros -join ', '
        if (Perguntar "A porta $numero está com outra cópia do sistema ($lista). Parar essa cópia? Os dados dela ficam guardados.") {
            foreach ($p in $outros) {
                $ids = @(Invoke-Docker ps -q --filter "label=com.docker.compose.project=$p")
                if ($ids.Count -gt 0) { Invoke-Docker stop @ids | Out-Null }
            }
        } else { Falhar "Escolha outra porta, por exemplo: $alternativa" }
    } elseif ($ocupantes.Count -eq 0) {
        $escuta = Get-NetTCPConnection -LocalPort $numero -State Listen -ErrorAction SilentlyContinue
        if ($escuta) {
            $processo = (Get-Process -Id ($escuta | Select-Object -First 1).OwningProcess -ErrorAction SilentlyContinue).ProcessName
            if ($processo -notmatch 'docker|wslrelay|vpnkit|com\.docker') {
                Falhar "A porta $numero está sendo usada por outro programa ($processo). Feche-o ou use: $alternativa"
            }
        }
    }
}
Confirmar-Porta $portaSwagger 'subir.cmd --porta-swagger 8081' $false
Confirmar-Porta $porta 'subir.cmd --porta 5190' $true

# 5. Restaurar a apresentação: guarda o banco atual e recria o volume
if ($restaurar) {
    $db = @(Invoke-Compose ps -q db 2>$null | Where-Object { $_ })
    if ($db.Count -gt 0) {
        New-Item -ItemType Directory -Force (Join-Path $script:Infra 'backups') | Out-Null
        $arquivo = 'backups/antes_de_restaurar_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.sql'
        Escrever "Guardando o banco atual em infra/$arquivo..."
        Invoke-Compose exec -T db sh -c 'MYSQL_PWD=$MYSQL_ROOT_PASSWORD mysqldump -uroot --single-transaction --routines dentalFlow > /tmp/dentalflow_backup.sql'
        if ($LASTEXITCODE -eq 0) { Invoke-Docker cp "$($db[0]):/tmp/dentalflow_backup.sql" $arquivo | Out-Null }
        if ($LASTEXITCODE -ne 0) {
            if (-not (Perguntar 'Não consegui guardar uma cópia do banco atual. Restaurar mesmo assim?')) { exit 1 }
        }
    }
    Escrever 'Voltando o banco aos dados da apresentação...'
    Invoke-Compose down --volumes --remove-orphans
    if ($LASTEXITCODE -ne 0) { Falhar 'Não foi possível apagar o banco atual.' }
}

# 6. Subir
Escrever 'Subindo banco, API com Swagger e site...'
$subida = @('up', '--detach', '--remove-orphans')
if ($usarCodigo) { $subida += '--build' }
if ($script:ComposeV2) { $subida += @('--wait', '--wait-timeout', '900') }
Invoke-Compose @subida
if ($LASTEXITCODE -ne 0) {
    Escrever ''
    Escrever 'Últimas mensagens dos serviços:' 'Yellow'
    Invoke-Compose logs --tail 30 backend db web
    Falhar 'Não foi possível subir o sistema. Veja as mensagens acima.'
}

$url = "http://localhost:$porta"
$api = "http://127.0.0.1:$portaSwagger/dentalflow-api/v1"
$swaggerUrl = "$api/swagger-ui.html"
$pronto = $false
for ($i = 0; $i -lt 90 -and -not $pronto; $i++) {
    try { $pronto = (Invoke-WebRequest -UseBasicParsing -TimeoutSec 5 "http://127.0.0.1:$porta").StatusCode -eq 200 } catch { Start-Sleep -Seconds 3 }
}
if (-not $pronto) { Falhar "Os serviços subiram, mas $url não respondeu. Rode subir.cmd de novo ou veja: docker compose -p dentalflow logs" }

try {
    $spec = Invoke-RestMethod -UseBasicParsing -TimeoutSec 15 "$api/v3/api-docs" -ErrorAction Stop
    $ui = Invoke-WebRequest -UseBasicParsing -TimeoutSec 15 $swaggerUrl -ErrorAction Stop
    if (-not $spec.openapi -or $ui.StatusCode -ne 200) { throw 'Resposta incompleta do Swagger.' }
} catch {
    Falhar "O site subiu, mas o Swagger não está pronto em $swaggerUrl. Veja: docker compose -p $script:Projeto logs backend"
}

Escrever ''
Escrever "Dental Flow no ar: $url" 'Green'
Escrever "Swagger no ar: $swaggerUrl" 'Green'
Escrever 'Entre com ana (dentista), carla ou marina (recepção). A senha está no README da infra.'
Escrever 'Para parar: parar.cmd. Para voltar aos dados da apresentação: subir.cmd --restaurar-apresentacao'
if ($navegador) {
    Start-Process $url
    Start-Process $swaggerUrl
}
