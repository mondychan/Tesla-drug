#requires -Version 5.1
<#
stop_api_intercept.ps1 — One-click remove api-prd intercept, restore vehicle API to normal immediately

  .\stop_api_intercept.ps1            # Actually execute
  .\stop_api_intercept.ps1 -DryRun    # Only list which processes will be killed, do not execute

What it does:
  1) Restart ARP redirection (with --no-api, no longer reply api-prd to localhost) -- ensure vehicle stays online first
  2) Stop mitmproxy reverse intercept instance on 443
  3) Delete firewall rule fsd-mitm-api443 (requires admin, auto-elevate once)
  4) Verify: whether 443 is released, whether redirection is running

Note: does not remove ARP redirection itself (vehicle still exits via localhost, just no longer intercepts api-prd).
      To stop redirection together:& C:\fsd-mitm\svc\stop_stack.ps1
#>
[CmdletBinding()]
param([switch]$DryRun)

$ErrorActionPreference = 'Continue'
$root  = $PSScriptRoot                     # This script is in C:\fsd-mitm
$pyw   = Join-Path $root 'venv\Scripts\pythonw.exe'
$entry = Join-Path $root 'tools\arp_mitm.py'
$log   = Join-Path $root 'logs\stop_api_intercept.log'

function Log($m) {
    $line = "{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $m
    Write-Host $line
    if (-not $DryRun) {
        $dir = Split-Path -Parent $log
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
        Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    }
}

Log ('=== Remove api-prd intercept ===' + $(if ($DryRun) { ' [DryRun]' } else { '' }))

# Only match "interpreter/stub itself", exclude pwsh / cmd / DSH hosts (their command lines also contain these strings)
$selfNames = @('powershell.exe','pwsh.exe','cmd.exe','DeepSeek Harness.exe')
function Get-Targets([string]$pattern, [string]$nameFilter) {
    @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
        $_.Name -like $nameFilter -and
        $selfNames -notcontains $_.Name -and
        $_.CommandLine -and $_.CommandLine -match $pattern
    })
}

# 1) Start redirection first (--no-api), ensure vehicle stays online
$arp = Get-Targets 'arp_mitm\.py' 'python*.exe'
foreach ($pr in $arp) {
    if ($DryRun) { Log ("[dry] will stop arp_mitm pid={0}" -f $pr.ProcessId) }
    else { Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue; Log ("Stop arp_mitm pid={0}" -f $pr.ProcessId) }
}
if (-not $DryRun) {
    Start-Sleep -Seconds 2
    $a = @($entry,'--target','192.168.199.95','--gateway','192.168.199.1',
           '--our-ip','192.168.199.148','--answer','192.168.199.148',
           '--iface','Wi-Fi','--duration','7200','--no-api')
    Start-Process -FilePath $pyw -ArgumentList $a -WindowStyle Hidden
    Start-Sleep -Seconds 4
    $n = @(Get-Targets 'arp_mitm\.py' 'python*.exe').Count
    if ($n -ge 1) { Log ("Redirection restarted ({0} processes), api-prd no longer hijacked" -f $n) }
    else { Log 'ERROR: redirection did not start, vehicle will lose connection! Please run start command immediately' }
}

# 2) Stop 443 intercept instance
$mm = Get-Targets 'mitmdump' 'python*.exe'
foreach ($pr in $mm) {
    if ($pr.CommandLine -notmatch '@443') { continue }
    if ($DryRun) { Log ("[dry] will stop mitm443 pid={0}" -f $pr.ProcessId) }
    else { Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue; Log ("Stop mitm443 pid={0}" -f $pr.ProcessId) }
}
if (@($mm | Where-Object { $_.CommandLine -match '@443' }).Count -eq 0) { Log '443 intercept instance not running' }

# 3) Delete firewall rules
$rule = Get-NetFirewallRule -DisplayName 'fsd-mitm-api443' -ErrorAction SilentlyContinue
if ($rule) {
    if ($DryRun) { Log '[dry] will delete firewall rule fsd-mitm-api443' }
    elseif (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Remove-NetFirewallRule -DisplayName 'fsd-mitm-api443' -ErrorAction SilentlyContinue
        Log 'Firewall rule fsd-mitm-api443 deleted'
    } else {
        Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Verb RunAs `
            -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-Command',"Remove-NetFirewallRule -DisplayName 'fsd-mitm-api443' -ErrorAction SilentlyContinue"
        Log 'Requested elevation to delete firewall rule (please confirm UAC)'
    }
} else { Log 'Firewall rule does not exist (already cleaned)' }

if (-not $DryRun) {
    Start-Sleep -Seconds 4
    Log '--- Verification ---'
    Log ("443 listening count = {0}(should be 0)" -f @(Get-NetTCPConnection -LocalPort 443 -State Listen -ErrorAction SilentlyContinue).Count)
    Log ("arp_mitm processes = {0}(should be 2)" -f @(Get-Targets 'arp_mitm\.py' 'python*.exe').Count)
    Log '=== Complete: vehicle API will restore direct connection within ~1 minute ==='
}





