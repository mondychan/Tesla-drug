#requires -Version 5.1
<#
Clear-FSD-Records.ps1 — Clear dashboard records (only modify record files in <project>\logs)

  .\Clear-FSD-Records.ps1            # preview: only list files and size to delete, do not execute
  .\Clear-FSD-Records.ps1 -Force     # actual delete

Will delete: hits.jsonl / dns.jsonl / arp_mitm.log / handshake.log / car_recent.jsonl /
      config_history.jsonl / requests\ / *.log / __pycache__
Will not delete: logs directory itself, payload.json, payload.json.bak, certs, any source code

Why do this: dashboard (8900) is read-only, all page records come from logs\ -- clearing logs clears dashboard.
Dashboard not affected while running, refresh page to see empty; if concerned, first run stop_fsd_all.ps1。
#>
[CmdletBinding()]
param(
    [switch]$Force,
    [string]$Root = 'C:\fsd-mitm'
)

$ErrorActionPreference = 'Stop'
$logs = Join-Path $Root 'logs'

if (-not (Test-Path -LiteralPath $logs)) {
    Write-Host "No logs directory: $logs" -ForegroundColor Yellow
    Write-Host 'Dashboard has no records to begin with.' -ForegroundColor Green
    return
}

$targets = @(Get-ChildItem -LiteralPath $logs -Force -ErrorAction SilentlyContinue)
if ($targets.Count -eq 0) {
    Write-Host "logs already empty: $logs" -ForegroundColor Green
    Write-Host 'Dashboard has no records to delete.' -ForegroundColor Green
    return
}

$total = 0
Write-Host ''
Write-Host "Will clean: $logs" -ForegroundColor Cyan
foreach ($t in $targets) {
    $size = 0
    if ($t.PSIsContainer) {
        $size = (Get-ChildItem -LiteralPath $t.FullName -Recurse -File -ErrorAction SilentlyContinue |
                 Measure-Object Length -Sum).Sum
    } else {
        $size = $t.Length
    }
    if (-not $size) { $size = 0 }
    $total += $size
    Write-Host ("  {0,-44} {1,10:N1} KB" -f $t.Name, ($size / 1KB))
}
Write-Host ("  Total {0:N1} KB / {1} items" -f ($total / 1KB), $targets.Count) -ForegroundColor DarkGray

if (-not $Force) {
    Write-Host ''
    Write-Host 'This is preview, nothing deleted. To confirm execution:' -ForegroundColor Yellow
    Write-Host '  .\Clear-FSD-Records.ps1 -Force' -ForegroundColor Yellow
    return
}

# Only delete entries under logs, never delete logs directory itself
foreach ($t in $targets) {
    Remove-Item -LiteralPath $t.FullName -Recurse -Force -ErrorAction SilentlyContinue
}

$left = @(Get-ChildItem -LiteralPath $logs -Force -ErrorAction SilentlyContinue)
Write-Host ''
Write-Host ("Cleared, remaining {0} items" -f $left.Count) -ForegroundColor Green
foreach ($l in $left) { Write-Host "  Leftover $($l.Name)" -ForegroundColor Yellow }
Write-Host 'Dashboard (8900) will be empty after refresh.' -ForegroundColor Green


