# Funções usadas por subir.ps1 e parar.ps1 (Windows PowerShell 5.1 ou mais novo).
$ErrorActionPreference = 'Continue'
$script:Infra = Split-Path $PSScriptRoot -Parent
$script:Raiz = Split-Path $script:Infra -Parent
# DENTALFLOW_PROJETO permite uma segunda cópia isolada (testes).
$script:Projeto = if ($env:DENTALFLOW_PROJETO) { $env:DENTALFLOW_PROJETO } else { 'dentalflow' }
$script:ModoDocker = $null     # 'windows' ou 'wsl'
$script:ComposeV2 = $true
$script:ArquivosCompose = @('-f', 'docker-compose.yml')
Set-Location $script:Infra

function Escrever($texto, $cor = 'Gray') { Write-Host $texto -ForegroundColor $cor }
function Falhar($texto) { Write-Host ''; Write-Host $texto -ForegroundColor Red; exit 1 }
function Perguntar($pergunta) {
    $resposta = Read-Host "$pergunta [S/n]"
    return ($resposta -eq '' -or $resposta -match '^[sSyY]')
}

# Executa o Docker pelo Windows ou, quando só ele responde, pelo Docker de dentro do WSL.
# Funções simples (sem param): assim -v, -d e afins chegam ao Docker em vez de virar -Verbose/-Debug do PowerShell.
function Invoke-Docker {
    $resto = @($args)
    if ($script:ModoDocker -eq 'wsl') { & wsl.exe --cd $script:Infra -e docker @resto }
    else { & docker @resto }
}

function Invoke-Compose {
    $resto = @($args)
    $base = @('-p', $script:Projeto) + $script:ArquivosCompose
    if ($script:ComposeV2) { Invoke-Docker compose @base @resto }
    elseif ($script:ModoDocker -eq 'wsl') { & wsl.exe --cd $script:Infra -e docker-compose @base @resto }
    else { & docker-compose @base @resto }
}

function Test-DockerPronto {
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        cmd /c 'docker info >nul 2>&1'
        if ($LASTEXITCODE -eq 0) { $script:ModoDocker = 'windows'; return $true }
    }
    if (Get-Command wsl.exe -ErrorAction SilentlyContinue) {
        cmd /c 'wsl.exe -e sh -c "docker info >/dev/null 2>&1" >nul 2>&1'
        if ($LASTEXITCODE -eq 0) { $script:ModoDocker = 'wsl'; return $true }
    }
    return $false
}

function Find-DockerDesktop {
    foreach ($pasta in @($env:ProgramFiles, $env:LOCALAPPDATA)) {
        if (-not $pasta) { continue }
        $exe = Join-Path $pasta 'Docker\Docker\Docker Desktop.exe'
        if (Test-Path $exe) { return $exe }
    }
    return $null
}

# Garante um Docker funcionando: abre o Docker Desktop se estiver fechado e oferece a instalação se faltar.
function Initialize-Docker {
    if (Test-DockerPronto) { return }
    $desktop = Find-DockerDesktop
    if ($desktop -or (Get-Command docker -ErrorAction SilentlyContinue)) {
        if ($desktop) {
            Escrever 'Abrindo o Docker Desktop. A primeira abertura pode levar alguns minutos...' 'Yellow'
            Start-Process $desktop
        } else {
            Escrever 'O Docker está instalado, mas não respondeu. Aguardando ele iniciar...' 'Yellow'
        }
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Seconds 5
            if (Test-DockerPronto) { Escrever 'Docker pronto.' 'Green'; return }
        }
        Falhar ("O Docker não respondeu em 5 minutos. Abra o Docker Desktop, espere o aviso 'Engine running' " +
                "e rode o subir.cmd de novo. Se for a primeira vez, aceite os termos que o Docker Desktop mostrar.")
    }
    Escrever 'O Docker não está instalado neste computador. O Dental Flow roda dentro dele.' 'Yellow'
    if ((Get-Command winget -ErrorAction SilentlyContinue) -and (Perguntar 'Instalar o Docker Desktop agora pelo winget?')) {
        winget install -e --id Docker.DockerDesktop
        Escrever ''
        Escrever 'Instalação concluída. Se o instalador pedir, reinicie o computador.' 'Green'
        Escrever 'Depois abra o Docker Desktop uma vez, aceite os termos e rode o subir.cmd de novo.' 'Green'
        exit 1
    }
    Start-Process 'https://www.docker.com/products/docker-desktop/'
    Falhar 'Instale o Docker Desktop pela página que abriu no navegador e rode o subir.cmd de novo.'
}

function Initialize-Compose {
    Invoke-Docker compose version *> $null
    if ($LASTEXITCODE -eq 0) { $script:ComposeV2 = $true; return }
    $script:ComposeV2 = $false
    if ($script:ModoDocker -eq 'wsl') { cmd /c 'wsl.exe -e sh -c "command -v docker-compose" >nul 2>&1' }
    else { cmd /c 'where docker-compose >nul 2>&1' }
    if ($LASTEXITCODE -ne 0) { Falhar 'Falta o Docker Compose. Atualize o Docker Desktop e tente de novo.' }
}

# Grava uma chave no .env da infra (lido pelo Compose no Windows e no WSL), preservando as demais.
function Set-ConfigEnv($chave, $valor) {
    $arquivo = Join-Path $script:Infra '.env'
    $linhas = @()
    if (Test-Path $arquivo) { $linhas = @(Get-Content $arquivo | Where-Object { $_ -notmatch "^$chave=" }) }
    $linhas += "$chave=$valor"
    [IO.File]::WriteAllLines($arquivo, [string[]]$linhas, (New-Object Text.UTF8Encoding $false))
}

function Get-ConfigEnv($chave) {
    $arquivo = Join-Path $script:Infra '.env'
    if (-not (Test-Path $arquivo)) { return '' }
    $linha = Get-Content $arquivo | Where-Object { $_ -match "^$chave=" } | Select-Object -Last 1
    if ($linha) { return $linha.Substring($chave.Length + 1) }
    return ''
}
