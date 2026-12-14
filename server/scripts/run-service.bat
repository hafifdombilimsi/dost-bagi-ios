@echo off
rem Dost Bagi sunucusu: zamanlanmis gorev tarafindan calistirilir. Cokerse 5 sn sonra yeniden baslar.
chcp 65001 >nul
cd /d "%~dp0.."
if not exist "data" mkdir "data"
:loop
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ensure-tunnel.ps1"
"C:\Program Files\nodejs\node.exe" src\index.js >> data\server.log 2>&1
echo %date% %time% sunucu durdu, yeniden baslatiliyor >> data\server.log
timeout /t 5 /nobreak >nul
goto loop
