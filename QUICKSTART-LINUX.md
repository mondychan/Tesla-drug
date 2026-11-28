# Quick Start Guide - Linux/Raspberry Pi

## Ultra-Quick Setup (5 minutes)

For Raspberry Pi or Debian-based Linux systems.

### 1. Clone Repository
```bash
git clone https://github.com/mondychan/Tesla-drug.git
cd Tesla-drug
git checkout linux
```

### 2. Set Permissions
```bash
bash setup-permissions.sh
```

### 3. Install
```bash
sudo ./install-linux.sh
```

### 4. Start
```bash
sudo fsd-control start
```

### 5. Connect Vehicle
- **Wi-Fi SSID:** FSD-PC
- **Password:** fsd2026!!
- **Dashboard:** http://192.168.4.1:8900

---

## What Gets Installed

- **Location:** `/opt/fsd-mitm`
- **Services:** hostapd, dnsmasq, intercept services
- **Command:** `fsd-control` (start/stop/status/logs)
- **Auto-start:** Optional (`sudo fsd-control enable`)

---

## Management Commands

```bash
sudo fsd-control start      # Start all services
sudo fsd-control stop       # Stop all services
sudo fsd-control status     # Check status
sudo fsd-control logs       # View live logs
sudo fsd-control enable     # Enable auto-start at boot
```

Or use Makefile:
```bash
sudo make install    # Install
sudo make start      # Start
sudo make stop       # Stop
sudo make status     # Status
```

---

## Troubleshooting

**Services won't start?**
```bash
sudo systemctl status fsd-mitm
journalctl -u fsd-mitm -n 50
```

**No hotspot visible?**
```bash
sudo systemctl restart fsd-hotspot
iw dev wlan0 info
```

**Vehicle not getting IP?**
```bash
iw dev wlan0 station dump
tail -f /var/log/syslog | grep dnsmasq
```

---

## Full Documentation

- **Linux Guide:** [README-LINUX.md](README-LINUX.md)
- **Requirements:** [REQUIREMENTS-LINUX.md](REQUIREMENTS-LINUX.md)
- **Main README:** [README.md](README.md)

---

## Uninstall

```bash
sudo ./install-linux.sh --uninstall
```

Or:
```bash
sudo make uninstall
```
