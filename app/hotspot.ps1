#requires -Version 5.1
<#
hotspot.ps1 — Use Windows mobile hotspot to provide WiFi for vehicle (no admin needed)

  .\hotspot.ps1 -Action start
  .\hotspot.ps1 -Action start -Ssid FSD-SCORE -Key fsd2026!!
  .\hotspot.ps1 -Action status
  .\hotspot.ps1 -Action stop

Note:
  * Windows 11 uses Local Area Connection|Wi-Fi Direct (no "Hosted network" needed), can work even if NIC does not support;
  * To give vehicle internet access, in Settings→Network→Mobile hotspot set "Share my Internet connection from" to uplink NIC;
  * Hotspot subnet is usually 192.168.137.0/24, local gateway 192.168.137.1 -- DNS/hosts solution needs to give this IP to vehicle.
#>
[CmdletBinding()]
param(
    [ValidateSet('start', 'stop', 'status')] [string]$Action = 'status',
    [string]$Ssid = 'FSD-SCORE',
    [string]$Key = 'fsd2026!!'
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Runtime.WindowsRuntime | Out-Null
$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
})[0]

function Await($WinRtTask, $ResultType) {
    $asTask = $asTaskGeneric.MakeGenericMethod($ResultType)
    $task = $asTask.Invoke($null, @($WinRtTask))
    if (-not $task.Wait(20000)) { throw 'Waiting for mobile hotspot operation timeout' }
    $task.Result
}

[Windows.Networking.Connectivity.NetworkInformation, Windows.Networking.Connectivity, ContentType = WindowsRuntime] | Out-Null
[Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager, Windows.Networking.NetworkOperators, ContentType = WindowsRuntime] | Out-Null

$profile = [Windows.Networking.Connectivity.NetworkInformation]::GetInternetConnectionProfile()
if (-not $profile) { throw 'No available Internet connection config currently, connect to Wi-Fi/Ethernet first' }

$mgr = [Windows.Networking.NetworkOperators.NetworkOperatorTetheringManager]::CreateFromConnectionProfile($profile)

switch ($Action) {
    'status' {
        Write-Host ("internet profile : {0}" -f $profile.ProfileName)
        Write-Host ("tethering state  : {0}" -f $mgr.TetheringOperationalState)
        Write-Host ("ssid             : {0}" -f $mgr.GetCurrentAccessPointConfiguration().Ssid)
        Write-Host ("max clients      : {0}" -f $mgr.MaxClientCount)
        Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -match 'Local Area Connection|Wi-Fi Direct|Local Area Connection|Wi-Fi Direct|Local Area Connection|Wi-Fi Direct' } |
            Select-Object IPAddress, InterfaceAlias | Format-Table -AutoSize | Out-String -Width 100
    }
    'start' {
        if ($mgr.TetheringOperationalState -eq 'On') {
            Write-Host 'Hotspot already running' -ForegroundColor Yellow
        }
        else {
            $cfg = $mgr.GetCurrentAccessPointConfiguration()
            $cfg.Ssid = $Ssid
            $cfg.Passphrase = $Key
            $asActionTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
                $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and
                $_.GetParameters()[0].ParameterType.FullName -eq 'Windows.Foundation.IAsyncAction'
            }
            $task = $asActionTask.Invoke($null, @($mgr.ConfigureAccessPointAsync($cfg)))
            if (-not $task.Wait(20000)) { throw 'Save mobile hotspot config timeout' }

            $res = Await ($mgr.StartTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
            if ($res.Status -ne 'Success') {
                throw ("Start mobile hotspot failed: {0} {1}" -f $res.Status, $res.AdditionalErrorMessage)
            }
        }
        Start-Sleep -Seconds 2
        if ($mgr.TetheringOperationalState -ne 'On') { throw "Mobile hotspot status: $($mgr.TetheringOperationalState)" }
        $cfg = $mgr.GetCurrentAccessPointConfiguration()
        Write-Host ("state: {0}" -f $mgr.TetheringOperationalState)
        Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '192.168.137.*' } |
            Select-Object IPAddress, InterfaceAlias | Format-Table -AutoSize | Out-String -Width 100
        Write-Host ("SSID={0}  KEY={1}" -f $cfg.Ssid, $cfg.Passphrase) -ForegroundColor Green
    }
    'stop' {
        $res = Await ($mgr.StopTetheringAsync()) ([Windows.Networking.NetworkOperators.NetworkOperatorTetheringOperationResult])
        if ($res.Status -ne 'Success') {
            throw ("Close mobile hotspot failed: {0} {1}" -f $res.Status, $res.AdditionalErrorMessage)
        }
        Write-Host ("state: {0}" -f $mgr.TetheringOperationalState)
    }
}


