<#
  Compile le cadran Lacanau Surf et, en option, le copie sur la montre.

  Exemples :
    .\build.ps1                                      # compile pour fr55
    .\build.ps1 -DataUrl https://.../lacanau.json    # regle l'URL puis compile
    .\build.ps1 -Install                             # compile + copie sur la montre
    .\build.ps1 -Device fr255 -Install
#>
param(
  [string]$Device  = 'fr55',
  [string]$DataUrl,
  [switch]$Install
)

$ErrorActionPreference = 'Stop'
$proj = Join-Path $PSScriptRoot 'watchface'
$props = Join-Path $proj 'resources\settings\properties.xml'

function Fail($msg) { Write-Host "ECHEC: $msg" -ForegroundColor Red; exit 1 }
function Step($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }

# --- 1. SDK -----------------------------------------------------------------
$sdkRoot = Join-Path $env:APPDATA 'Garmin\ConnectIQ\Sdks'
if (-not (Test-Path $sdkRoot)) { Fail "aucun SDK Connect IQ dans $sdkRoot" }
$sdk = Get-ChildItem $sdkRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1
if (-not $sdk) { Fail "aucun SDK Connect IQ dans $sdkRoot" }
$jar = Join-Path $sdk.FullName 'bin\monkeybrains.jar'
if (-not (Test-Path $jar)) { Fail "monkeybrains.jar introuvable dans $($sdk.FullName)" }
Step "SDK : $($sdk.Name)"

# --- 2. Cle developpeur -----------------------------------------------------
$key = Join-Path $env:USERPROFILE '.Garmin\developer_key.der'
if (-not (Test-Path $key)) {
  Fail "cle developpeur absente ($key). Genere-la : openssl genrsa -out k.pem 4096 ; openssl pkcs8 -topk8 -inform PEM -outform DER -in k.pem -out developer_key.der -nocrypt"
}

# --- 3. Device installe ? ---------------------------------------------------
$devDir = Join-Path $env:APPDATA "Garmin\ConnectIQ\Devices\$Device"
if (-not (Test-Path (Join-Path $devDir 'compiler.json'))) {
  Write-Host ""
  Write-Host "Le device '$Device' n'est pas installe." -ForegroundColor Yellow
  Write-Host "Lance le SDK Manager, connecte-toi avec ton compte Garmin, onglet Devices," -ForegroundColor Yellow
  Write-Host "puis installe '$Device' :" -ForegroundColor Yellow
  Write-Host "  $env:LOCALAPPDATA\Garmin\sdk-manager\sdkmanager.exe" -ForegroundColor Yellow
  Fail "device '$Device' manquant"
}

# --- 4. DataUrl -------------------------------------------------------------
if ($DataUrl) {
  Step "DataUrl -> $DataUrl"
  $xml = New-Object xml
  $xml.PreserveWhitespace = $true
  $xml.Load($props)
  $node = $xml.SelectSingleNode("//property[@id='DataUrl']")
  if (-not $node) { Fail "propriete DataUrl introuvable dans $props" }
  $node.InnerText = $DataUrl
  $xml.Save($props)
}
$propText = Get-Content $props -Raw
if ($propText -match 'REMPLACER') {
  Fail "DataUrl vaut encore le placeholder REMPLACER. Deploie le Worker (backend/), puis relance avec -DataUrl <ton URL>. Sans ca le cadran affichera 'URL a configurer'."
}

# --- 5. Build ---------------------------------------------------------------
$outDir = Join-Path $proj 'bin'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$prg = Join-Path $outDir "LacanauSurf-$Device.prg"
Step "compilation pour $Device"
& java "-Xms1g" "-Dfile.encoding=UTF-8" -cp "$jar" com.garmin.monkeybrains.Monkeybrains `
    -o "$prg" -f (Join-Path $proj 'monkey.jungle') -d $Device -y "$key" -r -w
if ($LASTEXITCODE -ne 0) { Fail "monkeyc a retourne $LASTEXITCODE" }
if (-not (Test-Path $prg)) { Fail "aucun .prg produit" }
$kb = [math]::Round((Get-Item $prg).Length / 1KB, 1)
Write-Host "OK : $prg ($kb Ko)" -ForegroundColor Green

# --- 6. Installation sur la montre -----------------------------------------
if ($Install) {
  $vol = Get-Volume | Where-Object { $_.FileSystemLabel -eq 'GARMIN' -and $_.DriveLetter } | Select-Object -First 1
  if (-not $vol) { Fail "montre introuvable : aucun volume etiquete GARMIN. Branche-la en USB." }
  $apps = "$($vol.DriveLetter):\GARMIN\APPS"
  if (-not (Test-Path $apps)) { Fail "$apps introuvable" }
  $freeKb = [math]::Round($vol.SizeRemaining / 1KB, 1)
  if ($vol.SizeRemaining -lt (Get-Item $prg).Length) { Fail "pas assez de place sur la montre ($freeKb Ko libres)" }
  $dest = Join-Path $apps 'LACANAU.PRG'
  Step "copie vers $dest"
  Copy-Item $prg $dest -Force
  $destKb = [math]::Round((Get-Item $dest).Length / 1KB, 1)
  Write-Host "OK : copie ($destKb Ko). Debranche la montre, puis appui long sur UP -> Cadran de montre -> Lacanau Surf." -ForegroundColor Green
}
