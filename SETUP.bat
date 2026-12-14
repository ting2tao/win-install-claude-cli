@echo off
setlocal DisableDelayedExpansion
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-claude.ps1"
set "rc=%errorlevel%"
if "%rc%"=="3010" echo Restart Windows to finish installation.
if not "%rc%"=="0" if not "%rc%"=="3010" echo Installation failed. Exit code %rc%.
pause
exit /b %rc%
