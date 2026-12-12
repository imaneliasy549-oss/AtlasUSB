$ErrorActionPreference='Stop'
Set-Location (Split-Path $PSScriptRoot)
$compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
New-Item -ItemType Directory -Force -Path dist | Out-Null
& $compiler /nologo /target:exe /platform:x64 /optimize+ /out:dist\AtlasUSB.exe /resource:AtlasUSB.ps1,AtlasUSB.ps1 windows\Launcher.cs
if ($LASTEXITCODE) { throw 'Compiler failed' }
& .\dist\AtlasUSB.exe --self-test
if ($LASTEXITCODE) { throw 'Packaged self-test failed' }
