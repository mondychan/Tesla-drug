# FSD Intercept Environment · User Manual

When the vehicle computer requests feature configuration, this computer acts as the server and responds with a "FSD all switches enabled" configuration.

**Default chain: Phone USB provides internet to computer → Computer creates hotspot → Vehicle computer connects to computer's hotspot.**
Users only need to complete the first four steps. The rest is for troubleshooting.

---

## Quick Start

### Step 1: Double-click Install

Double-click **`Quick-Install.cmd`**, wait for it to finish, and close the window as prompted.

- If UAC prompt appears, click "Yes" (first-time firewall rule setup).
- Installation location is fixed at `C:\fsd-mitm`, two desktop shortcuts will be created.

### Step 2: Set Up Network

1. Connect phone to computer via USB cable, enable **"USB Network Tethering"** on the phone.
2. Confirm the computer has internet access (network icon in taskbar shows normal).
3. **Open PowerShell**: Press `Win + X`, select "Terminal" or "Windows PowerShell"; or press `Win + R`, type `powershell` and Enter.
4. Paste the following line in PowerShell and press Enter:

```powershell
C:\fsd-mitm\route-b.ps1 -Ssid FSD-PC -Key fsd2026!!
```

5. Connect vehicle computer to Wi-Fi **`FSD-PC`** (password `fsd2026!!`). The vehicle will get `192.168.137.x`, with gateway and DNS both at `192.168.137.1`.

> Hotspot will auto-close after ~5 minutes of inactivity. For long-running sessions, open another PowerShell window and run `C:\fsd-mitm\tools\keep_hotspot.ps1`.

### Step 3: Double-click Start

Double-click desktop shortcut **"FSD Quick Start"**.

It will start 443 intercept, DNS hijacking, dashboard on port 8900, and display a status table in the window. When all items show OK, proceed to next step.

Command-line equivalent (for manual window control):

```powershell
C:\fsd-mitm\start_hotspot.cmd
```

> Status-only without restarting processes: `powershell -File C:\fsd-mitm\start_hotspot.ps1 -Status`

### Step 4: Reboot Vehicle Computer and Wait

1. Reboot vehicle computer (long-press both scroll wheels for ~10 seconds).
2. After boot, wait **5–10 minutes**, the vehicle will automatically send the first configuration request.
3. Open dashboard: <http://127.0.0.1:8900>

Success looks like: A `HIT` entry appears in the hit list, client is **vehicle IP** (`192.168.137.x`, not `127.0.0.1`), byte count matches `payload.json`.

After that, it requests once every **12 hours ± 2 hours**. After one hit, it won't come again shortly—don't assume it didn't work.

If unsuccessful, jump to "Troubleshooting FAQ" below.

---

## Troubleshooting FAQ

### Q1: Are the services really running?

```powershell
powershell -File C:\fsd-mitm\start_hotspot.ps1 -Status
```

Five items: 443 intercept / DNS 53 / Dashboard 8900 / Hotspot `192.168.137.1` / Vehicle online.

- First three should be OK.
- "Hotspot" shows DOWN → go back to Step 2 to start hotspot.
- "Vehicle online" shows "not seen" → Vehicle hasn't connected to `FSD-PC` yet.

### Q2: Is vehicle traffic reaching the computer?

```powershell
Get-Content C:\fsd-mitm\logs\hits.jsonl -Tail 5
```

Records present means traffic arrived. **No records at all** means traffic didn't arrive: check if vehicle is connected to `FSD-PC`, if phone USB sharing is still on, if hotspot was closed by system. Dashboard homepage "Recent Traffic" also shows this.

### Q3: Was there a hit?

Same command as above, look for this line:

```json
{"kind":"HIT","client":"192.168.137.42", ...}
```

- `client` is vehicle IP → success.
- `client` is `127.0.0.1` → just a self-test, doesn't count.
- Only `FLOW` without `HIT` → traffic arrived but path didn't match, check the `url` / `host_header` of that entry.

### Q4: Does the delivered content match?

The `bytes` in `HIT` log should equal the file size of `payload.json`. If they don't match, it means the vehicle hasn't fetched after config change, wait for next cycle.

`C:\fsd-mitm\logs\requests\*.bin` has files = captured vehicle's raw request.

### Q5: Waiting long time without hits?

Vehicle only checks once per 12 hours. Reboot vehicle to trigger once, then wait another 5–10 minutes.

### Q6: Music/notifications/weather report 400 after hit?

Non-mock endpoints require client certificates and can't connect upstream. FSD config delivery is unaffected.

### Q7: Vehicle occasionally disconnects, browser flashes black frame every 2 seconds?

Vehicle disconnect is caused by brief interruption from ARP redirection; black frame is from calling console programs in `pythonw`. Neither affects hits.

### Q8: `dns_sink` won't start, port 53 occupied?

Windows hotspot DNS proxy sometimes occupies port 53. First run `netstat -ano | findstr ":53 "` to find the occupying process and stop it, then double-click "FSD Quick Start" again.

---

## Common Modifications

### Change Delivered Configuration

| Method | Location | Best For |
|---|---|---|
| Form | <http://127.0.0.1:8900/config> | Change a few switches |
| JSON | <http://127.0.0.1:8900/payload> | Batch changes |
| File | Edit `C:\fsd-mitm\payload.json` | Scripting |

Changes take effect immediately without restart; vehicle uses them on next request.

Rollback: `payload-282b.json` (official original), `payload-16f.json` (16-field version).

### Observe Only Without Response

Change `C:\fsd-mitm\mode.json` to `{"mode":"observe"}`, or click button in dashboard right panel. Only log, don't respond—used to see what vehicle really sent first.

### Stop

Double-click desktop shortcut **"FSD Quick Stop"**, or:

```powershell
C:\fsd-mitm\stop_hotspot.cmd            # Stop three components, keep hotspot
C:\fsd-mitm\stop_hotspot.cmd -StopHotspot   # Also close FSD-PC hotspot

# Clear dashboard records (preview / actual delete)
C:\fsd-mitm\Clear-FSD-Records.ps1
C:\fsd-mitm\Clear-FSD-Records.ps1 -Force
```

Vehicle side recovery: Disconnect from `FSD-PC`, reconnect to original Wi-Fi.

---

# Appendix

## A. Switch to "Vehicle and Computer Both Connected to Same Router"

If not using hotspot, but vehicle and computer both connect to same router (original `FSD-SCORE` plan), switch to the `start_all` suite. **This chain is mutually exclusive with Steps 2 & 3**, desktop shortcuts default to hotspot mode, use command line for router mode:

```powershell
# 1) Connect this machine to that router, confirm address
Get-NetIPConfiguration -InterfaceAlias 'Wi-Fi' | Select-Object IPv4Address, IPv4DefaultGateway
#    Expected: this machine 192.168.199.148 / gateway 192.168.199.1

# 2) One-click start (includes firewall, persistent stack, ARP redirection, 443 intercept, dashboard, watchdog)
C:\fsd-mitm\start_all.cmd

# 3) Check status
powershell -File C:\fsd-mitm\start_all.ps1 -Status
```

Addresses for this chain are hardcoded in `C:\fsd-mitm\start_all.ps1` around line ~91, must change when switching vehicle/network segment (`stop_api_intercept.ps1` has the same copy, change together):

```
--target   Vehicle IP           192.168.199.95
--gateway  Router gateway        192.168.199.1
--our-ip   This machine IP       192.168.199.148
--answer   DNS answer points to  192.168.199.148
--iface    Network interface     Wi-Fi
--rst-dst  Old upstream IP       52.81.9.181
```

Stop:

```powershell
powershell -File C:\fsd-mitm\stop_fsd_all.ps1
powershell -File C:\fsd-mitm\stop_api_intercept.ps1   # Only remove api-prd intercept
```

Status table "ARP Redirection" should now show OK.

## B. Additional Notes

**What the installer does**: Health check → Copy to `C:\fsd-mitm` → Create venv → Install dependencies → Create shortcuts (pointing to hotspot mode) → Login autostart (`start_hotspot.ps1`) → Start. Old `payload.json` automatically backed up, `logs\` and `venv\` preserved. Logs in `logs\install-<timestamp>.log`.

**Command-line parameters**:

```powershell
.\install.ps1 -Check       # Health check only, don't modify files
.\install.ps1 -NoStart     # Don't start after installation
.\install.ps1 -UseMirror   # pip uses Tsinghua mirror
.\install.ps1 -Force       # Overwrite source when deployment exists
```

**Why only install to `C:\fsd-mitm`**: About 24 paths hardcoded in scripts, changing drive requires editing each one.

## C. Directory Quick Reference

```
fsd-mitm\
├─ Quick-Install.cmd     Double-click install
├─ install.ps1           Installer core
├─ README.md             This file
└─ app\
    ├─ start_hotspot.cmd Quick start (hotspot mode, desktop shortcut points here)
    ├─ stop_hotspot.cmd  Quick stop (hotspot mode)
    ├─ start_all.cmd     Quick start (router mode only)
    ├─ stop_fsd_all.ps1  Stop all (router mode only)
    ├─ stop_api_intercept.ps1  Remove api-prd intercept only
    ├─ Clear-FSD-Records.ps1   Clear dashboard records
    ├─ fsd_mock.py       Hit-and-respond plugin
    ├─ dns_sink.py       DNS hijacking
    ├─ hotspot.ps1       Windows mobile hotspot on/off
    ├─ route-b.ps1       Start hotspot (wrapper for hotspot.ps1)
    ├─ payload.json      ★ Current delivery payload
    ├─ payload-16f.json  Rollback sample (16 fields)
    ├─ payload-282b.json Rollback sample (official original)
    ├─ mode.json         reply / observe
    ├─ svc\stack.py      Persistent stack (router mode)
    ├─ tools\arp_mitm.py ARP redirection (router mode only)
    ├─ tools\supervise_all.py   Watchdog (router mode)
    ├─ tools\keep_hotspot.ps1   Hotspot keepalive
    ├─ web\fsd_panel.py  Dashboard 8900
    ├─ web\server.py     Old dashboard 8899
    └─ certs2\           Certificate chain for 443 intercept
```
