@echo off
setlocal
if exist "%~dp0AtlasUSB.exe" (
  "%~dp0AtlasUSB.exe"
  exit /b
)
echo AtlasUSB source launcher. For the portable app, download AtlasUSB.exe.
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -File "%~dp0AtlasUSB.ps1"
if errorlevel 1 (
  echo Start as Administrator. If script execution is restricted, use the compiled EXE.
  pause
)
