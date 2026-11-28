#requires -Version 5.1
<#
route-b.ps1 — Use Windows mobile hotspot to establish Wi-Fi link between PC and vehicle

  .\route-b.ps1                 # Start hotspot, share Windows current Internet connection
  .\route-b.ps1 -Stop           # Close mobile hotspot
  .\route-b.ps1 -Ssid FSD-PC -Key fsd2026!! -NoShare

Windows mobile hotspot uses current Internet connection as uplink.
Keep -NoShare parameter for compatibility with original calls. Uplink sharing managed by Windows.
#>
[CmdletBinding()]
param(
    [string]$Ssid = 'FSD-PC',
    [string]$Key = 'fsd2026!!',
    [switch]$NoShare,
    [switch]$Stop
)

$ErrorActionPreference = 'Stop'
$shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$hotspot = Join-Path $PSScriptRoot 'hotspot.ps1'
$action = if ($Stop) { 'stop' } else { 'start' }
& $shell -NoProfile -ExecutionPolicy Bypass -File $hotspot -Action $action -Ssid $Ssid -Key $Key
if ($LASTEXITCODE -ne 0) { throw "Mobile hotspot operation failed (exit $LASTEXITCODE)" }



