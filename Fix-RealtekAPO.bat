@echo off
rem Realtek APO Fix - double-click launcher. It only starts Fix-RealtekAPO.ps1, which
rem asks for administrator rights itself. The execution policy is bypassed for that
rem one process, and the system setting is not changed.
setlocal DisableDelayedExpansion
title Realtek APO Fix

rem Opened from inside the .zip, Explorer extracts this file alone.
if not exist "%~dp0Fix-RealtekAPO.ps1" goto :missing

"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Fix-RealtekAPO.ps1"
if not errorlevel 1 exit /b 0
pause
exit /b 1

:missing
echo.
echo   Extract the whole .zip first, then open this file from the extracted folder.
echo   Extraia o .zip inteiro primeiro e abra este arquivo na pasta extraida.
echo.
pause
exit /b 1
