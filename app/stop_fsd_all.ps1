#requires -Version 3.0
<# stop_fsd_all.ps1 — Stop entire FSD intercept environment (stop watchdog together, otherwise will be restarted) #>
$root = $PSScriptRoot
Write-Host 'stopwatchdog...' -ForegroundColor Yellow
Get-CimInstance Win32_Process -Filter "Name like 'python%'" -ErrorAction SilentlyContinue |
  Where-Object { $_.CommandLine -match 'supervise_all\.py' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Write-Host 'stop ARP redirection / 443 intercept / dashboard / persistent stack...' -ForegroundColor Yellow
foreach ($pat in @('arp_mitm\.py','fsd_panel\.py','@443')) {
  Get-CimInstance Win32_Process -Filter "Name like 'python%'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -match $pat } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
& (Join-Path $root 'svc\stop_stack.ps1') | Out-Null
Start-Sleep -Seconds 2
Write-Host 'Stopped. Vehicle will restore direct connection within ~1 minute.' -ForegroundColor Green




