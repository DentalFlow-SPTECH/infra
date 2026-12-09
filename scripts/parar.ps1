# Para o Dental Flow. Os dados do banco continuam guardados para a próxima subida. Chamado por parar.cmd.
. (Join-Path $PSScriptRoot 'comum.ps1')
if (-not (Test-DockerPronto)) { Falhar 'O Docker não está rodando; o Dental Flow já está parado.' }
Initialize-Compose
Invoke-Compose down
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Escrever 'Dental Flow parado. Os dados continuam guardados. Para subir de novo: subir.cmd' 'Green'
