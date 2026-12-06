<# Lance le wrangler local du projet avec le Node portable, sans dependre du PATH.
   Exemples : .\wr.ps1 whoami   |   .\wr.ps1 login   |   .\wr.ps1 deploy          #>
$ErrorActionPreference = 'Stop'
$node = Join-Path $env:LOCALAPPDATA 'node-v26.14.0-win-x64\node.exe'
$cli  = Join-Path $PSScriptRoot 'backend\node_modules\wrangler\bin\wrangler.js'
if (-not (Test-Path $node)) { Write-Host "ECHEC: node.exe absent ($node). Lance install-toolchain.ps1." -ForegroundColor Red; exit 1 }
if (-not (Test-Path $cli))  { Write-Host "ECHEC: wrangler absent ($cli). Lance npm install dans backend\." -ForegroundColor Red; exit 1 }
$env:WRANGLER_SEND_METRICS = 'false'
$env:Path = (Split-Path $node -Parent) + ';' + $env:Path
Set-Location (Join-Path $PSScriptRoot 'backend')
& $node $cli @args
exit $LASTEXITCODE
