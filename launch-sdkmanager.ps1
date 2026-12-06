# Lance le Connect IQ SDK Manager en diagnostiquant les causes d'echec courantes.
$dir = Join-Path $env:LOCALAPPDATA 'Garmin\sdk-manager'
$exe = Join-Path $dir 'sdkmanager.exe'
if (-not (Test-Path $exe)) { Write-Host "ECHEC: $exe introuvable. Lance install-toolchain.ps1." -ForegroundColor Red; exit 1 }

# les DLL VC++ fournies sont dans bin\, pas a cote de l'exe
$env:Path = (Join-Path $dir 'bin') + ';' + $env:Path

Write-Host "==> WebView2 Runtime (requis pour l'ecran de connexion Garmin)" -ForegroundColor Cyan
$keys = @(
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
  'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
)
$wv = $null
foreach ($k in $keys) { if (-not $wv) { $wv = Get-ItemProperty $k -ErrorAction SilentlyContinue } }
if ($wv -and $wv.pv) { Write-Host "    installe, version $($wv.pv)" -ForegroundColor Green }
else { Write-Host "    ABSENT -> c'est probablement la cause" -ForegroundColor Yellow }

Write-Host ""
Write-Host "==> lancement de sdkmanager.exe" -ForegroundColor Cyan
try {
  $p = Start-Process -FilePath $exe -WorkingDirectory $dir -PassThru -ErrorAction Stop
  Start-Sleep -Seconds 5
  $p.Refresh()
  if ($p.HasExited) {
    Write-Host "    le process s'est arrete tout de suite, code de sortie $($p.ExitCode)" -ForegroundColor Red
  } else {
    Write-Host "    OK : le SDK Manager tourne (PID $($p.Id))." -ForegroundColor Green
    Write-Host "    Connecte-toi, onglet Devices, installe Forerunner 55." -ForegroundColor Green
  }
} catch {
  Write-Host "    ECHEC au lancement : $($_.Exception.Message)" -ForegroundColor Red
}
