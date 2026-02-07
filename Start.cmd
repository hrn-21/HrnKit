@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
set "USBROOT=%~d0\"
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0hrnkit.ps1" --usbRoot "%USBROOT%" %*
endlocal
exit /b 0
