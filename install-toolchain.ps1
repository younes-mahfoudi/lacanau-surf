<#
  Installe la chaine de build sur CETTE machine :
    - Connect IQ SDK 9.3.0   -> %APPDATA%\Garmin\ConnectIQ\Sdks\
    - Connect IQ SDK Manager -> %LOCALAPPDATA%\Garmin\sdk-manager\
    - Node.js 26.14.0 LTS    -> %LOCALAPPDATA%\node-v26.14.0-win-x64\
  Les trois archives sont verifiees par SHA256. Idempotent : reexecutable sans risque.
#>
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$items = @(
  @{ Name = 'Connect IQ SDK 9.3.0'
     Url  = 'https://developer.garmin.com/downloads/connect-iq/sdks/connectiq-sdk-win-9.3.0-2026-10-20-95888f262.zip'
     Sha  = '0aa422e4cc1fce10219a5051ea3608a4e87174d156c9e921bc9bd7cf3bfc1dde'
     Dest = (Join-Path $env:APPDATA 'Garmin\ConnectIQ\Sdks\connectiq-sdk-win-9.3.0-2026-10-20-95888f262')
     Probe= 'bin\monkeybrains.jar' }
  @{ Name = 'Connect IQ SDK Manager 1.0.16'
     Url  = 'https://developer.garmin.com/downloads/connect-iq/sdk-manager/connectiq-sdk-manager-windows.zip'
     Sha  = '9b92b25ca3df314a6618df493d5d3a8854bce98915f92e98ca749316bc5dc2fb'
     Dest = (Join-Path $env:LOCALAPPDATA 'Garmin\sdk-manager')
     Probe= 'sdkmanager.exe' }
  @{ Name = 'Node.js 26.14.0 LTS'
     Url  = 'https://nodejs.org/dist/v26.14.0/node-v26.14.0-win-x64.zip'
     Sha  = '3a86e25cddbf8d669289f91130c59ba6b0d4a0f4726a5a1d85f26ea50806920c'
     Dest = (Join-Path $env:LOCALAPPDATA 'node-v26.14.0-win-x64')
     Probe= 'npx.cmd'
     Strip= $true }
)

$tmp = Join-Path $env:TEMP 'lacanau-toolchain'
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

foreach ($it in $items) {
  Write-Host ""
  Write-Host "==> $($it.Name)" -ForegroundColor Cyan
  if (Test-Path (Join-Path $it.Dest $it.Probe)) {
    Write-Host "    deja installe : $($it.Dest)" -ForegroundColor DarkGray
    continue
  }
  $zip = Join-Path $tmp (Split-Path $it.Url -Leaf)
  if (-not (Test-Path $zip)) {
    Write-Host "    telechargement..."
    $wc = New-Object Net.WebClient
    $wc.Headers.Add('User-Agent', 'curl')
    try { $wc.DownloadFile($it.Url, $zip) } finally { $wc.Dispose() }
  }
  $got = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
  if ($got -ne $it.Sha) {
    Remove-Item $zip -Force
    throw "SHA256 incorrect pour $($it.Name). Attendu $($it.Sha), obtenu $got. Archive supprimee."
  }
  Write-Host "    SHA256 OK"
  # Strip = l'archive contient deja un dossier racine -> extraire dans le parent
  $target = $it.Dest
  if ($it.Strip) { $target = Split-Path $it.Dest -Parent }
  New-Item -ItemType Directory -Force -Path $target | Out-Null
  Write-Host "    extraction vers $($it.Dest)"
  Expand-Archive -LiteralPath $zip -DestinationPath $target -Force
  if (-not (Test-Path (Join-Path $it.Dest $it.Probe))) { throw "extraction incomplete : $($it.Probe) absent de $($it.Dest)" }
  Write-Host "    OK" -ForegroundColor Green
  Remove-Item $zip -Force
}

# SDK actif + dossier des devices
$ciq = Join-Path $env:APPDATA 'Garmin\ConnectIQ'
$sdkPath = Join-Path $ciq 'Sdks\connectiq-sdk-win-9.3.0-2026-10-20-95888f262'
Set-Content -Path (Join-Path $ciq 'current-sdk.cfg') -Value ($sdkPath + '\') -Encoding ascii -NoNewline
New-Item -ItemType Directory -Force -Path (Join-Path $ciq 'Devices') | Out-Null

Write-Host ""
Write-Host "================ VERIFICATION ================" -ForegroundColor Cyan
& java -cp (Join-Path $sdkPath 'bin\monkeybrains.jar') com.garmin.monkeybrains.Monkeybrains --version
& (Join-Path $env:LOCALAPPDATA 'node-v26.14.0-win-x64\node.exe') --version
Write-Host "SDK Manager : $(Join-Path $env:LOCALAPPDATA 'Garmin\sdk-manager\sdkmanager.exe')"
$dev = Join-Path $ciq 'Devices\fr55\compiler.json'
if (Test-Path $dev) { Write-Host "Device fr55 : OK" -ForegroundColor Green }
else { Write-Host "Device fr55 : ABSENT -> lance sdkmanager.exe, connecte-toi, onglet Devices" -ForegroundColor Yellow }
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
