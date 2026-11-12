# Para o Dental Flow. Os dados do banco continuam guardados para a próxima subida. Chamado por parar.cmd.
Set-Location (Split-Path $PSScriptRoot -Parent)
docker compose down
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Write-Host 'Dental Flow parado. Para subir de novo: subir.cmd'
