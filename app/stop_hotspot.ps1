#requires -Version 5.1
<#
stop_hotspot.ps1 — Stop three components started in hotspot mode (443 intercept / DNS hijacking / dashboard 8900)

  .\stop_hotspot.ps1                  # Only stop components, keep hotspot
  .\stop_hotspot.ps1 -StopHotspot     # Close FSD-PC hotspot together
  .\stop_hotspot.ps1 -DryRun          # Only list which processes will be stopped

Do not touch router mode persistent stack and ARP redirection (use stop_fsd_all.ps1 for those).
#>
[CmdletBinding()]
param([switch]$StopHotspot, [switch]$DryRun)

$ErrorActionPreference = 'Continue'
$root = $PSScriptRoot
$patterns = @('fsd_mock\.py', 'dns_sink\.py', 'fsd_panel\.py', '@443')

$targets = @(Get-CimInstance Win32_Process -Filter "Name like 'python%'" -ErrorAction SilentlyContinue |
    Where-Object {
        $proc = $_
        if (-not $proc.CommandLine) { return $false }
        @($patterns | Where-Object { $proc.CommandLine -match $_ }).Count -gt 0
    })

if ($targets.Count -eq 0) {
    Write-Host 'No hotspot mode components running.' -ForegroundColor Green
} else {
    foreach ($p in $targets) {
        if ($DryRun) {
            Write-Host ("[dry] pid={0}  {1}" -f $p.ProcessId, $p.CommandLine) -ForegroundColor DarkGray
        } else {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
            Write-Host ("Stopped pid={0}" -f $p.ProcessId) -ForegroundColor Yellow
        }
    }
}

if ($StopHotspot -and -not $DryRun) {
    Write-Host 'Closing hotspot...' -ForegroundColor Yellow
    & (Join-Path $root 'route-b.ps1') -Stop
}

if (-not $DryRun) {
    Write-Host 'Complete. Vehicle can restore by reconnecting to original Wi-Fi.' -ForegroundColor Green
}




