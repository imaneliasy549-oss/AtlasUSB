@echo off
setlocal
set "ATLAS_SCRIPT=%~dp0AtlasUSB.ps1"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -Command "Start-Process -Verb RunAs -Wait -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -STA -ExecutionPolicy RemoteSigned -File ' + [char]34 + $env:ATLAS_SCRIPT + [char]34)"
pause
