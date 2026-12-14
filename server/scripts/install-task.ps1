# Dost Bagi sunucusunu Windows acilisinda (oturum acmadan) baslayan bir zamanlanmis gorev olarak kurar.
#   powershell -ExecutionPolicy Bypass -File install-task.ps1            -> kur ve baslat
#   powershell -ExecutionPolicy Bypass -File install-task.ps1 -Mode uninstall
param([string]$Mode = 'install')
$ErrorActionPreference = 'Stop'
$server = Split-Path -Parent $PSScriptRoot
$taskName = 'Dost Bagi Sunucu'

function Stop-DostBagi {
  # Once node (ebeveyni bizim run-service.bat olan), sonra bat dongusu, sonra tunel
  $runners = Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | Where-Object { $_.CommandLine -like '*Dost Ba*run-service.bat*' }
  foreach ($r in $runners) {
    Get-CimInstance Win32_Process -Filter "ParentProcessId=$($r.ProcessId)" | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Stop-Process -Id $r.ProcessId -Force -ErrorAction SilentlyContinue
  }
  Get-CimInstance Win32_Process -Filter "Name='cloudflared.exe'" |
    Where-Object { $_.CommandLine -like '*127.0.0.1:3002*' -or $_.CommandLine -like '*dostbagi-tunnel*' } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

if ($Mode -eq 'uninstall') {
  Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
  Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
  Stop-DostBagi
  Write-Host 'Kaldirildi.'
  exit 0
}

Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
Stop-DostBagi
$runner = Join-Path $server 'scripts\run-service.bat'
$action = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c `"$runner`"" -WorkingDirectory $server
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 `
  -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
  -StartWhenAvailable -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
Start-ScheduledTask -TaskName $taskName
Write-Host "Kuruldu ve baslatildi: $taskName"
