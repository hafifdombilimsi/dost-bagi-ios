# Dost Bagi'nin Cloudflare tunelini yonetir (yalnizca 127.0.0.1:3002'ye giden); baska projelerin tunellerine dokunmaz.
#   -Restart : varsa kapatip yeniden acar
#   (bos)    : calismiyorsa acar (run-service.bat her dongude cagirir)
# server\.env icinde TUNNEL_TOKEN varsa kalici (named) tunel calisir, yoksa ucretsiz "quick tunnel".
param([switch]$Restart)

$server = Split-Path -Parent $PSScriptRoot
$log = Join-Path $server 'data\tunnel.log'
New-Item -ItemType Directory -Force -Path (Join-Path $server 'data') | Out-Null

$exe = @("${env:ProgramFiles(x86)}\cloudflared\cloudflared.exe", "$env:ProgramFiles\cloudflared\cloudflared.exe") |
  Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $exe) { $exe = 'cloudflared' }

$token = $null
$envFile = Join-Path $server '.env'
if (Test-Path $envFile) {
  $line = Get-Content $envFile | Where-Object { $_ -match '^\s*TUNNEL_TOKEN\s*=' } | Select-Object -First 1
  if ($line) { $token = ($line -split '=', 2)[1].Trim().Trim('"') }
}

$mine = Get-CimInstance Win32_Process -Filter "Name='cloudflared.exe'" |
  Where-Object { $_.CommandLine -like '*127.0.0.1:3002*' -or $_.CommandLine -like '*dostbagi-tunnel*' }

if ($Restart -and $mine) {
  $mine | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
  Start-Sleep -Seconds 1
  $mine = $null
}

if (-not $mine) {
  Remove-Item $log -Force -ErrorAction SilentlyContinue
  if ($token) {
    # Kalici adres: Cloudflare panelinde tunelin "Public Hostname" ayari http://127.0.0.1:3002'ye yonlendirilmeli.
    $argList = @('tunnel', '--no-autoupdate', '--logfile', "`"$log`"", '--label', 'dostbagi-tunnel', 'run', '--token', $token)
  } else {
    $argList = @('tunnel', '--no-autoupdate', '--url', 'http://127.0.0.1:3002', '--logfile', "`"$log`"")
  }
  Start-Process -FilePath $exe -ArgumentList $argList -WindowStyle Hidden | Out-Null
}
