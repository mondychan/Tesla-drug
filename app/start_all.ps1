#requires -Version 5.1
<#
start_all.ps1 — One-click start entire FSD intercept environment (idempotent, can run repeatedly)

  .\start_all.ps1             # Normal run
  .\start_all.ps1 -Status     # Only view status, do not execute

Will ensure:
  1) Firewall inbound allow TCP 4567/8080/8899/443 + UDP 53 (auto-elevate once if rules missing)
  2) persistent stack svc\stack.py（DNS/proxy/reverse/web）
  3) ARP redirection tools\arp_mitm.py (--rst-dst, redirect vehicle traffic to localhost)
  4) 443 intercept mitmdump (api-prd reverse + fsd_mock short-circuit)
  5) dashboard http://127.0.0.1:8900
  6) Watchdog tools\supervise_all.py (auto-restart if down)
  7) Login autostart (HKCU Run, points to watchdog)
#>
[CmdletBinding()]
param([switch]$Status, [switch]$Elevated)

$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
$pyw  = Join-Path $root 'venv\Scripts\pythonw.exe'
$logs = Join-Path $root 'logs'
if (-not (Test-Path $logs)) { New-Item -ItemType Directory -Path $logs -Force | Out-Null }
$env:FSD_MOCK_LOG_DIR = $logs
$env:FSD_MOCK_JSON = Join-Path $root 'payload.json'
$env:FSD_MOCK_LOG_ALL = '1'
$env:FSD_MOCK_MODE_FILE = Join-Path $root 'mode.json'

function PortOpen([int]$p) {
    try { $c = New-Object System.Net.Sockets.TcpClient; $ok = $c.ConnectAsync('127.0.0.1', $p).Wait(300); $c.Dispose(); return $ok } catch { return $false }
}

function ProcCount([string]$pattern) {
    @(Get-CimInstance Win32_Process -Filter "Name like 'python%'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -and $_.CommandLine -match $pattern }).Count
}

function Show-Status {
    $rows = @(
        [pscustomobject]@{ component='persistent stack 4567';   status=$(if (PortOpen 4567) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='proxy 8080';     status=$(if (PortOpen 8080) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='dashboard 8899';     status=$(if (PortOpen 8899) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='443 intercept';      status=$(if (PortOpen 443) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='dashboard 8900';     status=$(if (PortOpen 8900) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='ARP redirection';      status=$(if ((ProcCount 'arp_mitm\.py') -gt 0) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='watchdog';        status=$(if ((ProcCount 'supervise_all\.py') -gt 0) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='Firewall rules';    status=("{0}/5" -f @('fsd-mitm-reverse-4567','fsd-mitm-proxy-8080','fsd-mitm-dns-53','fsd-mitm-web-8899','fsd-mitm-api443' | Where-Object { Get-NetFirewallRule -DisplayName $_ -ErrorAction SilentlyContinue }).Count) },
        [pscustomobject]@{ component='Login autostart';      status=$(if ((Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'fsd-mitm-supervisor' -ErrorAction SilentlyContinue)) { 'OK' } else { 'None' }) }
    )
    $rows | Format-Table -AutoSize | Out-String -Width 80
}

Write-Host "`n===== FSD intercept environment · one-click start =====" -ForegroundColor Cyan

if ($Status) { Show-Status; return }

# 1) Firewall
$rules = @(
    @{ Name='fsd-mitm-reverse-4567'; Proto='TCP'; Port=4567 },
    @{ Name='fsd-mitm-proxy-8080';   Proto='TCP'; Port=8080 },
    @{ Name='fsd-mitm-dns-53';       Proto='UDP'; Port=53 },
    @{ Name='fsd-mitm-web-8899';     Proto='TCP'; Port=8899 },
    @{ Name='fsd-mitm-api443';       Proto='TCP'; Port=443 }
)
$missing = @($rules | Where-Object { -not (Get-NetFirewallRule -DisplayName $_.Name -ErrorAction SilentlyContinue) })
if ($missing.Count -gt 0) {
    if ($Elevated) {
        foreach ($r in $missing) {
            New-NetFirewallRule -DisplayName $r.Name -Direction Inbound -Action Allow -Protocol $r.Proto -LocalPort $r.Port -Profile Any -Description 'FSD lab' -ErrorAction SilentlyContinue | Out-Null
        }
        Write-Host ("Firewall: added {0} rules" -f $missing.Count) -ForegroundColor Green
    } else {
        Write-Host ("Firewall: missing {0} rules, elevating to add (please click UAC)..." -f $missing.Count) -ForegroundColor Yellow
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs `
            -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',$PSCommandPath,'-Elevated'
        Start-Sleep -Seconds 4
    }
} else { Write-Host 'Firewall: all 5 rules present' -ForegroundColor Green }

# 2) persistent stack
if (-not (PortOpen 4567)) {
    Write-Host 'persistent stack: starting...' -ForegroundColor Yellow
    Start-Process -FilePath $pyw -ArgumentList (Join-Path $root 'svc\stack.py') -WindowStyle Hidden
    Start-Sleep -Seconds 10
} else { Write-Host 'Persistent stack: already running' -ForegroundColor Green }

# 3) ARP redirection
if ((ProcCount 'arp_mitm\.py') -eq 0) {
    Write-Host 'ARP redirection: starting...' -ForegroundColor Yellow
    Start-Process -FilePath $pyw -WindowStyle Hidden -ArgumentList @(
        (Join-Path $root 'tools\arp_mitm.py'), '--target','192.168.199.95','--gateway','192.168.199.1',
        '--our-ip','192.168.199.148','--answer','192.168.199.148','--iface','Wi-Fi',
        '--duration','7200','--rst-dst','52.81.9.181')
    Start-Sleep -Seconds 6
} else { Write-Host 'ARP redirection: already running' -ForegroundColor Green }

# 4) 443 intercept
if (-not (PortOpen 443)) {
    Write-Host '443 intercept: starting...' -ForegroundColor Yellow
    $a = @('-s',(Join-Path $root 'fsd_mock.py'),
           '--set',('confdir=' + (Join-Path $root 'certs2')),'--set','ssl_insecure=true',
           '--set','connection_strategy=lazy','--set','block_global=false','--emudhra',
           '--mode','reverse:https://api-prd.vn.cloud.tesla.cn@443')
    Start-Process -FilePath (Join-Path $root 'venv\Scripts\mitmdump.exe') -ArgumentList $a -WindowStyle Hidden
    Start-Sleep -Seconds 8
} else { Write-Host '443 intercept: already running' -ForegroundColor Green }

# 5) dashboard
if (-not (PortOpen 8900)) {
    Write-Host 'dashboard 8900: starting...' -ForegroundColor Yellow
    Start-Process -FilePath $pyw -ArgumentList @((Join-Path $root 'web\fsd_panel.py'),'--port','8900') -WindowStyle Hidden
    Start-Sleep -Seconds 4
} else { Write-Host 'Dashboard 8900: already running' -ForegroundColor Green }

# 6) watchdog
if ((ProcCount 'supervise_all\.py') -eq 0) {
    Write-Host 'watchdog: starting...' -ForegroundColor Yellow
    Start-Process -FilePath $pyw -ArgumentList (Join-Path $root 'tools\supervise_all.py') -WindowStyle Hidden
    Start-Sleep -Seconds 3
} else { Write-Host 'Watchdog: already running' -ForegroundColor Green }

# 7) Login autostart
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$want = '"' + $pyw + '" "' + (Join-Path $root 'tools\supervise_all.py') + '"'
Set-ItemProperty -Path $runKey -Name 'fsd-mitm-supervisor' -Value $want -Type String
Write-Host 'Login autostart: ensured' -ForegroundColor Green

Write-Host "`n===== status =====" -ForegroundColor Cyan
Show-Status
Write-Host "dashboard: http://127.0.0.1:8900    Edit config: http://127.0.0.1:8900/config`n" -ForegroundColor Green





