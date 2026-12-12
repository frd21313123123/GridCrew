@echo off
setlocal
set "PSBIN=%ProgramFiles%\PowerShell\7\pwsh.exe"
if not exist "%PSBIN%" set "PSBIN=%USERPROFILE%\.cache\codex-runtimes\codex-primary-runtime\dependencies\native\powershell\pwsh.exe"
if not exist "%PSBIN%" set "PSBIN=pwsh.exe"
set "MODE="
if /i "%~1"=="-CheckOnly" set "MODE=-CheckOnly"
if /i "%~1"=="-KSeries" set "MODE=-KSeries"
if /i "%~1"=="-Tyres" set "MODE=-Tyres"
"%PSBIN%" -NoProfile -File "%~dp0Start-GridCrewLocal.ps1" %MODE%
if errorlevel 1 (
  echo Check the error above. No server settings have been changed.
  pause
  exit /b 1
)
endlocal
