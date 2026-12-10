@echo off
rem Sobe o Dental Flow com Swagger (dois cliques aqui). Na primeira vez pode oferecer instalar o Docker.
rem Opcoes: --restaurar-apresentacao  --publicado  --sem-atualizar  --porta 5190  --porta-swagger 8081  --sem-navegador
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\subir.ps1" %*
set codigo=%errorlevel%
pause
exit /b %codigo%
