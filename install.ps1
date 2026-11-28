#requires -Version 5.1
<#
install.ps1 —— FSD Intercept Environment（Hotspot mode）One-click installer

  Double-click "Quick-Install.cmd" or run in this directory:

    .\install.ps1                 # Health check → Copy → Create venv → Install deps → Shortcuts → Autostart → Start
    .\install.ps1 -Check          # Health check only, do not modify files
    .\install.ps1 -SkipVenv       # Skip venv rebuild if already usable
    .\install.ps1 -NoStart        # Do not start after deployment
    .\install.ps1 -UseMirror      # pip uses Tsinghua mirror (for slow Chinese networks)
    .\install.ps1 -Force          # Force overwrite source when target has deployment (preserve logs/venv, backup payload.json)

Install directory fixed at C:\fsd-mitm: about 24 paths hardcoded in project (svc\stack.py, tools\supervise_all.py, 
web\server.py, stop_stack.ps1, etc.), changing drive requires editing each, installer does not do this.
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$Force,
    [switch]$SkipVenv,
    [switch]$NoStart,
    [switch]$NoShortcut,
    [switch]$NoAutostart,
    [switch]$UseMirror,
    [switch]$AutoInstallPython,
    [string]$PythonExe,
    [string]$Target = 'C:\fsd-mitm'
)

$ErrorActionPreference = 'Continue'
$src = Join-Path $PSScriptRoot 'app'
$script:okCount = 0
$script:warnCount = 0
$script:failCount = 0

function Step([string]$n, [string]$t) {
    Write-Host ''
    Write-Host ("[{0}] {1}" -f $n, $t) -ForegroundColor Cyan
}
function Good([string]$m) { $script:okCount++;   Write-Host "     OK    $m" -ForegroundColor Green }
function Note([string]$m) { $script:warnCount++; Write-Host "     WARN  $m" -ForegroundColor Yellow }
function Fail([string]$m) { $script:failCount++; Write-Host "     FAIL  $m" -ForegroundColor Red }
function Info([string]$m) { Write-Host "           $m" -ForegroundColor DarkGray }

function Test-Port([int]$p) {
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $ok = $c.ConnectAsync('127.0.0.1', $p).Wait(250)
        $c.Dispose()
        return $ok
    } catch { return $false }
}

function Test-PythonExe([string]$Exe, [string[]]$PreArgs = @()) {
    if (-not $Exe) { return $null }
    if (-not (Test-Path -LiteralPath $Exe)) { return $null }
    # Microsoft Store App Execution Alias: 0-byte placeholder, execution opens Store only -- must exclude
    if ($Exe -match '\\WindowsApps\\') { return $null }
    try { $item = Get-Item -LiteralPath $Exe -Force -ErrorAction Stop } catch { return $null }
    if ($item.Length -eq 0) { return $null }
    try {
        $raw = & $Exe @PreArgs -c "import sys;print('%d.%d' % sys.version_info[:2])" 2>$null
    } catch { return $null }
    if ($LASTEXITCODE -ne 0 -or -not $raw) { return $null }
    $v = "$(@($raw) | Select-Object -First 1)".Trim()
    if ($v -notmatch '^(\d+)\.(\d+)$') { return $null }
    $maj = [int]$Matches[1]; $min = [int]$Matches[2]
    if ($maj -lt 3 -or ($maj -eq 3 -and $min -lt 10)) { return $null }
    return [pscustomobject]@{ Exe = $Exe; Pre = $PreArgs; Version = $v; Via = '' }
}

function Find-Python {
    # 1) User explicitly specified
    if ($PythonExe) {
        $c = Test-PythonExe $PythonExe
        if ($c) { $c.Via = '-PythonExe'; return $c }
        Note "Specified Python not usable: $PythonExe"
    }
    # 2) PATH（Store placeholder will be rejected by Test-PythonExe）
    foreach ($n in @('python', 'python3')) {
        $cmd = Get-Command $n -ErrorAction SilentlyContinue
        if ($cmd) {
            $c = Test-PythonExe $cmd.Source
            if ($c) { $c.Via = "PATH ($n)"; return $c }
        }
    }
    # 3) py launcher
    $pyCmd = Get-Command 'py' -ErrorAction SilentlyContinue
    if ($pyCmd) {
        foreach ($v in @('3.12', '3.11', '3.13', '3')) {
            $c = Test-PythonExe $pyCmd.Source @("-$v")
            if ($c) { $c.Via = "py -$v"; return $c }
        }
    }
    # 4) Standard install directories
    foreach ($pat in @(
            "$env:LOCALAPPDATA\Programs\Python\Python3*\python.exe",
            "C:\Python3*\python.exe",
            "$env:ProgramFiles\Python3*\python.exe",
            "${env:ProgramFiles(x86)}\Python3*\python.exe")) {
        foreach ($f in @(Get-ChildItem $pat -ErrorAction SilentlyContinue | Sort-Object FullName -Descending)) {
            $c = Test-PythonExe $f.FullName
            if ($c) { $c.Via = 'Install directory'; return $c }
        }
    }
    # 5) Registry
    foreach ($hive in @('HKLM:\SOFTWARE\Python\PythonCore',
                        'HKCU:\SOFTWARE\Python\PythonCore',
                        'HKLM:\SOFTWARE\WOW6432Node\Python\PythonCore')) {
        foreach ($k in @(Get-ChildItem $hive -ErrorAction SilentlyContinue | Sort-Object PSChildName -Descending)) {
            $ip = (Get-ItemProperty (Join-Path $k.PSPath 'InstallPath') -ErrorAction SilentlyContinue).'(default)'
            if ($ip) {
                $c = Test-PythonExe (Join-Path $ip 'python.exe')
                if ($c) { $c.Via = 'Registry'; return $c }
            }
        }
    }
    # 6) Bundled / portable runtime (e.g., Python bundled with DSH)
    foreach ($g in @("$env:USERPROFILE\.dsh\dsh-runtimes\*\dependencies\python\python.exe",
                     "$env:LOCALAPPDATA\dsh\dsh-runtimes\*\dependencies\python\python.exe")) {
        foreach ($f in @(Get-ChildItem $g -ErrorAction SilentlyContinue | Sort-Object FullName -Descending)) {
            $c = Test-PythonExe $f.FullName
            if ($c) { $c.Via = 'Bundled runtime'; return $c }
        }
    }
    # 7) Existing venv base (home in pyvenv.cfg)
    $cfg = Join-Path $Target 'venv\pyvenv.cfg'
    if (Test-Path $cfg) {
        $line = @(Get-Content $cfg | Where-Object { $_ -match '^\s*home\s*=' })
        if ($line.Count -gt 0) {
            $homePath = (($line[0] -split '=', 2)[1]).Trim()
            $c = Test-PythonExe (Join-Path $homePath 'python.exe')
            if ($c) { $c.Via = 'existing venv base'; return $c }
        }
    }
    return $null
}

# ---------------------------------------------------------------- Header
Write-Host ''
Write-Host '  ============================================' -ForegroundColor White
Write-Host '   FSD Intercept Environment' -ForegroundColor White
Write-Host '   ============================================' -ForegroundColor White
Write-Host ("   Package location : {0}" -f $PSScriptRoot) -ForegroundColor DarkGray
Write-Host ("   Install to : {0}" -f $Target) -ForegroundColor DarkGray
if ($Check) { Write-Host '   Mode   : Health check only (no file changes)' -ForegroundColor DarkGray }

$transcript = $null
if (-not $Check) {
    try {
        $logDir = Join-Path $Target 'logs'
        if (Test-Path $logDir) {
            $transcript = Join-Path $logDir ('install-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
            Start-Transcript -Path $transcript -Force | Out-Null
        }
    } catch { }
}

try {

# ---------------------------------------------------------------- 0 Environment
Step '0/7' 'Runtime environment'
if ($PSVersionTable.PSVersion.Major -lt 5) {
    Fail ("PowerShell version too low: {0}(requires 5.1+)" -f $PSVersionTable.PSVersion)
    exit 1
}
Good ("PowerShell {0}" -f $PSVersionTable.PSVersion)
if (-not [Environment]::Is64BitOperatingSystem) {
    Fail 'Requires 64-bit Windows'
} else {
    Good 'Windows x64'
}
if (-not (Test-Path (Join-Path $src 'start_all.ps1'))) {
    Fail "Install source incomplete: missing $src\start_all.ps1"
    Fail 'Please extract entire archive before running, do not copy only install script.'
    exit 1
}
Good ("Install source complete: app\\ total {0} files" -f (Get-ChildItem $src -Recurse -File).Count)

# ---------------------------------------------------------------- 1 Target
Step '1/7' 'Install directory check'
$canonical = 'C:\fsd-mitm'
if ($Target.TrimEnd('\') -ne $canonical) {
    Fail ("Install directory must be {0}" -f $canonical)
    Info 'About 24 hardcoded paths in project (svc\stack.py / tools\supervise_all.py / web\server.py / stop_stack.ps1 ...),'
    Info 'Changing drive requires editing source code in each location, this installer does not auto-rewrite.'
    exit 2
}
$existing = Test-Path (Join-Path $Target 'start_all.ps1')
if ($existing) {
    Note "Target directory has existing deployment: $Target"
    Info 'Treating as overwrite install: overwrite source, preserve logs\\ and venv\\, auto-backup payload.json.'
    if ($Check) { Info '(-Check mode does not modify any files)' }
} else {
    Good 'Target directory empty or does not exist (fresh install)'
}

$busy = @()
foreach ($p in @(443, 4567, 8080, 8899, 8900)) {
    if (Test-Port $p) { $busy += $p }
}
if ($busy.Count -gt 0) {
    Note ("Following ports already listening: {0}" -f (($busy | Sort-Object) -join ', '))
    Info 'Indicates an instance set is running. Overwriting source does not affect loaded processes (takes effect after restart);'
    Info 'To stop first: C:\fsd-mitm\stop_hotspot.ps1(Hotspot mode) or C:\fsd-mitm\stop_fsd_all.ps1(Router mode)'
} else {
    Good 'Related ports free（443 / 4567 / 8080 / 8899 / 8900）'
}

if ($Check) {
    Write-Host ''
    Write-Host '  ===== Health check result (no changes made) =====' -ForegroundColor Cyan
    $items = @(
        @{ N = 'pythonw.exe';       P = (Join-Path $Target 'venv\Scripts\pythonw.exe') },
        @{ N = 'mitmdump.exe';      P = (Join-Path $Target 'venv\Scripts\mitmdump.exe') },
        @{ N = 'CA (certs2)';       P = (Join-Path $Target 'certs2\mitmproxy-ca.pem') },
        @{ N = 'payload.json';      P = (Join-Path $Target 'payload.json') },
        @{ N = 'start_hotspot.ps1'; P = (Join-Path $Target 'start_hotspot.ps1') },
        @{ N = 'stop_hotspot.ps1';  P = (Join-Path $Target 'stop_hotspot.ps1') },
        @{ N = 'start_all.ps1';     P = (Join-Path $Target 'start_all.ps1') },
        @{ N = 'stop_fsd_all.ps1';  P = (Join-Path $Target 'stop_fsd_all.ps1') },
        @{ N = 'tools\arp_mitm.py'; P = (Join-Path $Target 'tools\arp_mitm.py') },
        @{ N = 'web\fsd_panel.py';  P = (Join-Path $Target 'web\fsd_panel.py') }
    )
    foreach ($i in $items) {
        if (Test-Path $i.P) { Good $i.N }
        elseif ($i.N -eq 'CA (certs2)') { Note 'CA file will be generated on first mitmdump start if missing' }
        else { Fail $i.N }
    }
    # Python interpreter detection: system Python not needed when venv is ready
    $venvPywCheck = Join-Path $Target 'venv\Scripts\pythonw.exe'
    $probe = Find-Python
    if ($probe) {
        Good ("Python {0}(source: {1}）" -f $probe.Version, $probe.Via)
    } elseif (Test-Path $venvPywCheck) {
        Good 'Python: venv ready (does not depend on system Python)'
    } else {
        Fail 'Python 3.10+：Not found (remove -Check and add -AutoInstallPython to retry)'
    }
    $pl = Join-Path $Target 'payload.json'
    if (Test-Path $pl) {
        try {
            $txt = (Get-Content -LiteralPath $pl -Raw).Trim()
            $obj = $txt | ConvertFrom-Json
            $n = @($obj.PSObject.Properties).Count
            Good ("payload.json Valid:  {0} bytes / {1} fields" -f (Get-Item $pl).Length, $n)
        } catch { Fail 'payload.json is not valid JSON' }
    }
    Write-Host ''
    Write-Host ("  OK={0} WARN={1} FAIL={2}" -f $script:okCount, $script:warnCount, $script:failCount) -ForegroundColor $(if ($script:failCount) { 'Red' } else { 'Green' })
    if ($script:failCount -eq 0) {
        Write-Host '  Dependencies complete, can run: C:\fsd-mitm\start_all.cmd' -ForegroundColor Green
    } else {
        Write-Host '  Missing items in table above, remove -Check and rerun to complete.' -ForegroundColor Yellow
    }
    exit $(if ($script:failCount) { 1 } else { 0 })
}

# ---------------------------------------------------------------- 2 Copy
Step '2/7' 'Copy program files'
New-Item -ItemType Directory -Path $Target -Force | Out-Null
$plTarget = Join-Path $Target 'payload.json'
if (Test-Path $plTarget) {
    $ts = Get-Date -Format 'yyyyMMdd-HHmmss'
    Copy-Item -LiteralPath $plTarget -Destination ("{0}.preinstall-{1}" -f $plTarget, $ts) -Force
    Info ("Backed up original payload: payload.json.preinstall-{0}" -f $ts)
}
$rc = robocopy $src $Target /E /NFL /NDL /NJH /NJS /NP /XD 'logs' 'venv' 'backup' '__pycache__' /XF '*.pyc'
if ($LASTEXITCODE -ge 8) {
    Fail ("robocopy failed, exit code {0}" -f $LASTEXITCODE)
    exit 3
}
Good ("Copied {0} files(logs / venv not overwritten)" -f (Get-ChildItem $src -Recurse -File).Count)

# PowerShell 5.1 reads .ps1 as system ANSI; Chinese without BOM becomes garbled and triggers syntax errors.
# After copy, uniformly add UTF-8 BOM to avoid errors like "missing = operator after key in hash text".
$bomFixed = 0
Get-ChildItem -LiteralPath $Target -Recurse -Filter '*.ps1' -File -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notlike "*\venv\*" } |
    ForEach-Object {
        $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
        $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        if (-not $hasBom) {
            $out = New-Object 'byte[]' ($bytes.Length + 3)
            $out[0] = 0xEF; $out[1] = 0xBB; $out[2] = 0xBF
            [Array]::Copy($bytes, 0, $out, 3, $bytes.Length)
            [System.IO.File]::WriteAllBytes($_.FullName, $out)
            $script:bomFixed++
        }
    }
if ($bomFixed -gt 0) { Good ("Added UTF-8 BOM for {0} .ps1 files" -f $bomFixed) }
else { Good 'All .ps1 files have UTF-8 BOM' }

# ---------------------------------------------------------------- 3 venv
Step '3/7' 'Python virtual environment'
$venvDir = Join-Path $Target 'venv'
$venvPy  = Join-Path $venvDir 'Scripts\python.exe'
$venvPyw = Join-Path $venvDir 'Scripts\pythonw.exe'
$venvMit = Join-Path $venvDir 'Scripts\mitmdump.exe'
$req     = Join-Path $Target 'requirements.txt'

if ($SkipVenv) {
    Note 'Skipped venv (-SkipVenv)'
} elseif ((Test-Path $venvMit) -and (Test-Path $venvPyw)) {
    Good 'venv ready (mitmdump.exe / pythonw.exe exist)'
} else {
    if (Test-Path $venvDir) {
        $bak = "$venvDir.broken-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Move-Item -LiteralPath $venvDir -Destination $bak -Force
        Note ("Original venv incomplete, renamed to {0}" -f (Split-Path $bak -Leaf))
    }
    $py = Find-Python
    if (-not $py -and $AutoInstallPython) {
        $winget = Get-Command 'winget' -ErrorAction SilentlyContinue
        if ($winget) {
            Info 'Python not found, using winget to install 3.12 (will prompt UAC, requires network)...'
            & $winget.Source install --id Python.Python.3.12 -e --silent `
                --accept-package-agreements --accept-source-agreements
            $py = Find-Python
        } else {
            Note 'This machine does not have winget, cannot auto-install Python'
        }
    }
    if (-not $py) {
        Fail 'Cannot find usable Python 3.10+'
        Info 'Tried: -PythonExe → PATH → py launcher → common install directories → Registry → bundled runtime → existing venv base'
        Info '(WindowsApps\python.exe in PATH is Store placeholder, auto-skipped, not real Python)'
        Info ''
        Info 'Four options:'
        Info '  1) Auto-install:  .\install.ps1 -AutoInstallPython'
        Info '  2) Manual install:  winget install Python.Python.3.12'
        Info '             or https://www.python.org/downloads/windows/ (check Add to PATH)'
        Info '  3) Specify path:.\install.ps1 -PythonExe "C:\Path\python.exe"'
        Info '  4) Skip Python: copy venv from another machine to C:\fsd-mitm\venv(path must match), then .\install.ps1 -SkipVenv'
        exit 4
    }
    Good ("Using Python {0}(source: {1}）" -f $py.Version, $py.Via)
    Info ("Interpreter: {0} {1}" -f $py.Exe, ($py.Pre -join ' '))
    Info 'Creating venv...'
    & $py.Exe @($py.Pre) -m venv $venvDir
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $venvPy)) {
        Fail 'venv creation failed'
        exit 4
    }
    Good 'venv Created'

    $pip = Join-Path $venvDir 'Scripts\pip.exe'
    $pipArgs = @('install', '--disable-pip-version-check', '--no-input', '-r', $req)
    if ($UseMirror) {
        $pipArgs += @('-i', 'https://pypi.tuna.tsinghua.edu.cn/simple',
                      '--trusted-host', 'pypi.tuna.tsinghua.edu.cn')
        Info 'pip using Tsinghua mirror'
    }
    Info 'Installing dependencies (mitmproxy 12.3.1 / scapy / flask / cryptography), first time ~2-5 minutes...'
    if (Test-Path $pip) {
        & $pip @pipArgs
    } else {
        & $venvPy -m pip @pipArgs
    }
    if ($LASTEXITCODE -ne 0) {
        Fail ("pip install failed (exit code {0}）" -f $LASTEXITCODE)
        Info 'Network issues, can retry: .\install.ps1 -UseMirror -SkipVenv'
        exit 4
    }
    if (-not (Test-Path $venvMit)) {
        Fail 'Dependencies installed but no mitmdump.exe, venv abnormal'
        exit 4
    }
    Good 'Dependencies installation complete (mitmdump.exe ready)'
}

# ---------------------------------------------------------------- 4 Health check
Step '4/7' 'Key files health check'
$checks = @(
    @{ N = 'venv\Scripts\pythonw.exe';   P = $venvPyw },
    @{ N = 'venv\Scripts\mitmdump.exe';  P = $venvMit },
    @{ N = 'certs2\mitmproxy-ca.pem';    P = (Join-Path $Target 'certs2\mitmproxy-ca.pem') },
    @{ N = 'payload.json';               P = $plTarget },
    @{ N = 'fsd_mock.py';                P = (Join-Path $Target 'fsd_mock.py') },
    @{ N = 'start_hotspot.ps1';          P = (Join-Path $Target 'start_hotspot.ps1') },
    @{ N = 'stop_hotspot.ps1';           P = (Join-Path $Target 'stop_hotspot.ps1') },
    @{ N = 'dns_sink.py';                P = (Join-Path $Target 'dns_sink.py') },
    @{ N = 'start_all.ps1';              P = (Join-Path $Target 'start_all.ps1') },
    @{ N = 'stop_fsd_all.ps1';           P = (Join-Path $Target 'stop_fsd_all.ps1') },
    @{ N = 'tools\arp_mitm.py';          P = (Join-Path $Target 'tools\arp_mitm.py') },
    @{ N = 'tools\supervise_all.py';     P = (Join-Path $Target 'tools\supervise_all.py') },
    @{ N = 'web\fsd_panel.py';           P = (Join-Path $Target 'web\fsd_panel.py') }
)
foreach ($c in $checks) {
    if (Test-Path $c.P) { Good $c.N }
    elseif ($c.N -eq 'certs2\mitmproxy-ca.pem') { Note 'CA file will be generated on first mitmdump start if missing' }
    else { Fail $c.N }
}
if (Test-Path $plTarget) {
    try {
        $txt = (Get-Content -LiteralPath $plTarget -Raw).Trim()
        $null = $txt | ConvertFrom-Json
        Good ("payload.json Valid:  {0} bytes" -f (Get-Item $plTarget).Length)
    } catch { Fail 'payload.json is not valid JSON' }
}

# ---------------------------------------------------------------- 5 Shortcuts
Step '5/7' 'Desktop shortcuts'
if ($NoShortcut) {
    Note 'Skipped (-NoShortcut)'
} else {
    try {
        $ws = New-Object -ComObject WScript.Shell
        $desktop = [Environment]::GetFolderPath('Desktop')

        $l1 = $ws.CreateShortcut((Join-Path $desktop 'FSD Quick Start.lnk'))
        $l1.TargetPath = Join-Path $Target 'start_hotspot.cmd'
        $l1.WorkingDirectory = $Target
        $l1.IconLocation = 'C:\Windows\System32\shell32.dll,137'
        $l1.Description = 'Quick start FSD Intercept Environment (Hotspot mode: 443 intercept + DNS hijacking + Dashboard)'
        $l1.Save()

        $l2 = $ws.CreateShortcut((Join-Path $desktop 'FSD Quick Stop.lnk'))
        $l2.TargetPath = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
        $l2.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $Target 'stop_hotspot.ps1') + '" -NoExit'
        $l2.WorkingDirectory = $Target
        $l2.IconLocation = 'C:\Windows\System32\shell32.dll,131'
        $l2.Description = 'Stop FSD Intercept Environment (Hotspot mode three components)'
        $l2.Save()

        Good 'FSD Quick Start / FSD Quick Stop Created'
    } catch {
        Fail ("Shortcuts creation failed: {0}" -f $_.Exception.Message)
    }
}

# ---------------------------------------------------------------- 6 Autostart
Step '6/7' 'Login autostart (watchdog)'
if ($NoAutostart) {
    Note 'Skipped (-NoAutostart)'
} else {
    try {
        $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        if (-not (Test-Path $runKey)) { New-Item -Path $runKey -Force | Out-Null }
        $val = '"' + (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') + '" ' +
               '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' +
               (Join-Path $Target 'start_hotspot.ps1') + '" -NoFirewall'
        Set-ItemProperty -Path $runKey -Name 'fsd-mitm-supervisor' -Value $val -Type String
        Good 'HKCU\Run\fsd-mitm-supervisor Written (Hotspot mode start)'
    } catch {
        Fail ("Autostart write failed: {0}" -f $_.Exception.Message)
    }
}

# ---------------------------------------------------------------- 7 Start
Step '7/7' 'Start'
if ($NoStart) {
    Note 'Skipped start (-NoStart)'
} else {
    if ($script:failCount -gt 0) {
        Note 'Previous FAIL items, skipped start. After fixing, run: C:\fsd-mitm\start_hotspot.cmd'
    } else {
        Info 'Starting (first time will prompt UAC to add firewall rules, click "Yes")...'
        & (Join-Path $Target 'start_hotspot.ps1')
    }
}

# ---------------------------------------------------------------- Summary
Write-Host ''
Write-Host '  ============================================' -ForegroundColor White
Write-Host ("   Result: OK={0} WARN={1} FAIL={2}" -f $script:okCount, $script:warnCount, $script:failCount) -ForegroundColor $(if ($script:failCount) { 'Red' } else { 'Green' })
Write-Host '  ============================================' -ForegroundColor White
Write-Host ("   Dashboard      : http://127.0.0.1:8900") -ForegroundColor White
Write-Host ("   Payload editor  : http://127.0.0.1:8900/payload") -ForegroundColor White
Write-Host ("   Start      : {0}\start_hotspot.cmd   （Hotspot mode）" -f $Target) -ForegroundColor DarkGray
Write-Host ("   Status      : powershell -File {0}\start_hotspot.ps1 -Status" -f $Target) -ForegroundColor DarkGray
Write-Host ("   Stop      : powershell -File {0}\stop_hotspot.ps1" -f $Target) -ForegroundColor DarkGray
Write-Host ("   Router mode  : {0}\start_all.cmd（Use when vehicle and computer connect to same router）" -f $Target) -ForegroundColor DarkGray
Write-Host ("   Remove intercept only  : powershell -File {0}\stop_api_intercept.ps1" -f $Target) -ForegroundColor DarkGray
Write-Host ''

} finally {
    if ($transcript) {
        try { Stop-Transcript | Out-Null } catch { }
    }
}

exit $(if ($script:failCount) { 1 } else { 0 })












