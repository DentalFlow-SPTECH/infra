# Sobe o Dental Flow completo com Docker: banco com os dados da apresentação, API Spring Boot e frontend.
# Chamado por subir.cmd. Opções: --resetar (volta o banco aos dados da apresentação) e --sem-navegador.
$ErrorActionPreference = 'Continue'
Set-Location (Split-Path $PSScriptRoot -Parent)

$resetar = $args -contains '--resetar'
$navegador = -not ($args -contains '--sem-navegador')

function Falhar($mensagem) {
    Write-Host $mensagem -ForegroundColor Red
    exit 1
}

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Falhar 'Docker não encontrado. Instale o Docker Desktop: https://www.docker.com/products/docker-desktop/'
}
cmd /c 'docker info >nul 2>&1'
if ($LASTEXITCODE -ne 0) {
    Falhar 'O Docker Desktop não está aberto. Abra o Docker Desktop, espere ele iniciar e rode de novo.'
}
cmd /c 'docker compose version >nul 2>&1'
if ($LASTEXITCODE -ne 0) {
    Falhar "Falta o Docker Compose v2 (comando 'docker compose'). Atualize o Docker Desktop."
}

if ($resetar) {
    Write-Host 'Voltando o banco aos dados da apresentação...'
    docker compose down -v
    if ($LASTEXITCODE -ne 0) { Falhar "Não foi possível resetar o banco." }
}

Write-Host 'Subindo banco, API e frontend (baixando as imagens publicadas)...'
docker compose up -d --wait --wait-timeout 300
if ($LASTEXITCODE -ne 0) {
    Falhar 'Não foi possível subir os containers. Veja as mensagens acima.'
}

$endereco = @(docker compose port web 80)[0]
if ($LASTEXITCODE -ne 0 -or -not $endereco) { Falhar 'Não foi possível identificar a porta do frontend.' }
$porta = ($endereco -split ':')[-1]
$url = "http://localhost:$porta"

Write-Host ''
Write-Host "Dental Flow no ar: $url" -ForegroundColor Green
Write-Host 'Entre com ana (dentista) ou carla (recepção). A senha está no README.'
Write-Host 'Para parar: parar.cmd'
if ($navegador) {
    Start-Process $url
}
