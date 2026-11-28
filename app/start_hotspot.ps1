#requires -Version 5.1
<#
start_hotspot.ps1 — Hotspot mode one-click start (default link)

  Phone USB network sharing → PC starts hotspot FSD-PC → vehicle connects to FSD-PC
  Vehicle gateway/DNS are both localhost 192.168.137.1, PC itself is gateway, so no ARP poisoning.

  .\start_hotspot.ps1                  # start 443 intercept + DNS hijacking + dashboard 8900
  .\start_hotspot.ps1 -Status          # Only view status, do not execute
  .\start_hotspot.ps1 -OurIp 192.168.137.1

For router mode (vehicle and PC connect to same router), use start_all.cmd instead.
#>
[CmdletBinding()]
param([switch]$Status, [switch]$Elevated, [switch]$NoFirewall, [string]$OurIp = '192.168.137.1')

$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
$logs = Join-Path $root 'logs'
if (-not (Test-Path $logs)) { New-Item -ItemType Directory -Path $logs -Force | Out-Null }

$mitm = Join-Path $root 'venv\Scripts\mitmdump.exe'
$py   = Join-Path $root 'venv\Scripts\python.exe'
$pyw  = Join-Path $root 'venv\Scripts\pythonw.exe'

function PortOpen([int]$p) {
    try { $c = New-Object System.Net.Sockets.TcpClient; $ok = $c.ConnectAsync('127.0.0.1', $p).Wait(300); $c.Dispose(); return $ok } catch { return $false }
}

function ProcCount([string]$pattern) {
    @(Get-CimInstance Win32_Process -Filter "Name like 'python%'" -ErrorAction SilentlyContinue |
      Where-Object { $_.CommandLine -and $_.CommandLine -match $pattern }).Count
}

function HotspotIpUp {
    [bool](Get-NetIPAddress -IPAddress $OurIp -ErrorAction SilentlyContinue)
}

function CarSeen {
    @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue |
      Where-Object { $_.IPAddress -like '192.168.137.*' -and $_.IPAddress -ne $OurIp -and $_.State -ne 'Unreachable' }).Count -gt 0
}

function Show-Status {
    $rows = @(
        [pscustomobject]@{ component='443 intercept';  status=$(if (PortOpen 443) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='DNS 53';    status=$(if ((ProcCount 'dns_sink\.py') -gt 0) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='dashboard 8900'; status=$(if (PortOpen 8900) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component="hotspot $OurIp"; status=$(if (HotspotIpUp) { 'OK' } else { 'DOWN' }) },
        [pscustomobject]@{ component='vehicleonline';  status=$(if (CarSeen) { 'OK' } else { 'not seen' }) }
    )
    $rows | Format-Table -AutoSize | Out-String -Width 80
}

Write-Host "`n===== FSD intercept environment · hotspot mode =====" -ForegroundColor Cyan

if ($Status) { Show-Status; return }

# 1) Firewall (443 TCP / 53 UDP inbound)
if ($NoFirewall) {
    Write-Host 'Firewall: skipped (-NoFirewall)' -ForegroundColor DarkGray
} else {
$rules = @(
    @{ Name='fsd-mitm-api443'; Proto='TCP'; Port=443 },
    @{ Name='fsd-mitm-dns-53'; Proto='UDP'; Port=53 }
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
            -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',$PSCommandPath,'-Elevated' | Out-Null
        Start-Sleep -Seconds 4
    }
} else { Write-Host 'Firewall: all rules present' -ForegroundColor Green }
}

# 2) Hotspot check (not auto-started, prompt user)
if (HotspotIpUp) {
    Write-Host "hotspot: $OurIp online" -ForegroundColor Green
} else {
    Write-Host "Hotspot: no $OurIp -- start hotspot first (phone USB network sharing + command below)" -ForegroundColor Yellow
    Write-Host '      C:\fsd-mitm\route-b.ps1 -Ssid FSD-PC -Key fsd2026!!' -ForegroundColor Yellow
}

# 3) 443 reverseintercept
if (-not (PortOpen 443)) {
    Write-Host '443 intercept: starting...' -ForegroundColor Yellow
    $env:FSD_MOCK_JSON      = Join-Path $root 'payload.json'
    $env:FSD_MOCK_LOG_DIR   = $logs
    $env:FSD_MOCK_LOG_ALL   = '1'
    $env:FSD_MOCK_MODE_FILE = Join-Path $root 'mode.json'
    $a = @('-s',(Join-Path $root 'fsd_mock.py'),
           '--set',('confdir=' + (Join-Path $root 'certs2')),'--set','ssl_insecure=true',
           '--set','connection_strategy=lazy','--set','block_global=false','--emudhra',
           '--mode','reverse:https://api-prd.vn.cloud.tesla.cn@443')
    Start-Process -FilePath $mitm -ArgumentList $a -WindowStyle Hidden
    Start-Sleep -Seconds 8
} else { Write-Host '443 intercept: already running' -ForegroundColor Green }

# 4) DNS hijacking (UDP 53, no TCP listening to probe, check by process)
if ((ProcCount 'dns_sink\.py') -eq 0) {
    Write-Host 'DNS 53: starting...' -ForegroundColor Yellow
    Start-Process -FilePath $py -WindowStyle Hidden -ArgumentList @(
        (Join-Path $root 'dns_sink.py'), '--ip', $OurIp, '--redirect', 'api-prd.vn.cloud.tesla.cn')
    Start-Sleep -Seconds 3
    if ((ProcCount 'dns_sink\.py') -eq 0) {
        Write-Host 'DNS 53: cannot start -- likely port 53 occupied by another process (hotspot DNS proxy common), check with netstat -ano | findstr ":53 "' -ForegroundColor Red
    }
} else { Write-Host 'DNS 53: already running' -ForegroundColor Green }

# 5) dashboard
if (-not (PortOpen 8900)) {
    Write-Host 'dashboard 8900: starting...' -ForegroundColor Yellow
    Start-Process -FilePath $pyw -ArgumentList @((Join-Path $root 'web\fsd_panel.py'),'--port','8900') -WindowStyle Hidden
    Start-Sleep -Seconds 3
} else { Write-Host 'Dashboard 8900: already running' -ForegroundColor Green }

Write-Host "`n===== status =====" -ForegroundColor Cyan
Show-Status
Write-Host "dashboard:   http://127.0.0.1:8900" -ForegroundColor Green
Write-Host "config:   http://127.0.0.1:8900/config" -ForegroundColor Green
Write-Host "stop:   C:\fsd-mitm\stop_hotspot.cmd`n" -ForegroundColor DarkGray





