# FSD Intercept Environment - Linux/Raspberry Pi Guide

Linux port of the FSD intercept environment, optimized for Raspberry Pi and Debian-based systems.

**Purpose:** When the vehicle computer requests feature configuration, this Raspberry Pi acts as the server and responds with an "FSD all switches enabled" configuration.

**Network Chain:** Vehicle connects to Raspberry Pi hotspot → Pi intercepts and responds to FSD config requests

---

## Hardware Requirements

### Recommended Setup
- **Raspberry Pi 4 Model B** (2GB+ RAM recommended)
- **MicroSD card** (16GB+ Class 10 or better)
- **Power supply** (official 5V 3A USB-C recommended)
- **Ethernet cable** (for internet uplink)

### Alternative Hardware
- Raspberry Pi 3B+ or newer
- Any Debian-based Linux system with Wi-Fi capability
- Ubuntu Desktop/Server (20.04+)

### Network Interfaces Required
- **Wireless interface** (wlan0) - for vehicle hotspot
- **Ethernet/Wi-Fi** (eth0/wlan1) - for internet uplink

---

## Quick Start

### 1. Prepare Raspberry Pi

**Download and flash Raspberry Pi OS:**
```bash
# Download Raspberry Pi OS Lite (64-bit recommended)
# Flash to microSD using Raspberry Pi Imager or Etcher
# Enable SSH before first boot (create empty 'ssh' file in boot partition)
```

**Initial setup:**
```bash
# SSH into Pi (default: pi/raspberry)
ssh pi@raspberrypi.local

# Update system
sudo apt update && sudo apt upgrade -y

# Change default password
passwd
```

### 2. Install FSD Intercept

**Clone repository:**
```bash
cd ~
git clone https://github.com/mondychan/Tesla-drug.git
cd Tesla-drug
git checkout linux  # Switch to Linux branch
```

**Run installer:**
```bash
sudo ./install-linux.sh
```

The installer will:
- Install system dependencies (hostapd, dnsmasq, Python packages)
- Create service user and directories
- Set up Python virtual environment
- Configure systemd services
- Create management scripts

**Installation time:** ~5-10 minutes depending on Pi model and network speed

### 3. Configure Network

**Connect Ethernet cable** for internet uplink, or configure wlan1 for Wi-Fi uplink:
```bash
# Configure Wi-Fi uplink (if not using Ethernet)
sudo raspi-config
# Navigate to: System Options → Wireless LAN
# Enter your Wi-Fi SSID and password
```

**Verify internet connectivity:**
```bash
ping -c 4 8.8.8.8
```

### 4. Start Services

**Start FSD intercept:**
```bash
sudo fsd-control start
```

This will:
- Configure network interfaces
- Start Wi-Fi hotspot (SSID: FSD-PC, Password: fsd2026!!)
- Start DHCP/DNS server
- Start intercept services (443, DNS, dashboard)

**Check status:**
```bash
sudo fsd-control status
```

### 5. Connect Vehicle

1. **Connect vehicle to hotspot:**
   - SSID: `FSD-PC`
   - Password: `fsd2026!!`
   - Vehicle will get IP: `192.168.4.x`

2. **Reboot vehicle computer** (long-press both scroll wheels ~10 seconds)

3. **Wait 5-10 minutes** for first config request

4. **Check dashboard:** http://192.168.4.1:8900 (from connected device)

---

## Management Commands

```bash
# Start all services
sudo fsd-control start

# Stop all services
sudo fsd-control stop

# Restart services
sudo fsd-control restart

# Check status
sudo fsd-control status

# View live logs
sudo fsd-control logs

# Enable auto-start at boot
sudo fsd-control enable

# Disable auto-start
sudo fsd-control disable
```

---

## Network Configuration

### Default Settings

| Setting | Value |
|---------|-------|
| Hotspot Interface | wlan0 |
| Hotspot IP | 192.168.4.1 |
| DHCP Range | 192.168.4.10 - 192.168.4.100 |
| SSID | FSD-PC |
| Password | fsd2026!! |
| Uplink Interface | eth0 (auto-detect) |

### Customize Configuration

**Edit hotspot settings:**
```bash
sudo nano /etc/fsd-mitm/hostapd.conf
```

**Edit DHCP/DNS settings:**
```bash
sudo nano /etc/fsd-mitm/dnsmasq.conf
```

**After changes, restart:**
```bash
sudo fsd-control restart
```

### Using Different Interfaces

**If your Pi has different interface names:**
```bash
# List available interfaces
ip link show

# Edit start script
sudo nano /opt/fsd-mitm/start-hotspot.sh
# Change WLAN_INTERFACE and UPSTREAM_INTERFACE variables
```

---

## Troubleshooting

### Services won't start

**Check system logs:**
```bash
sudo journalctl -u fsd-mitm -n 50
sudo journalctl -u fsd-hotspot -n 50
```

**Verify interfaces:**
```bash
ip link show
iw dev  # Check wireless capabilities
```

**Check if ports are free:**
```bash
sudo ss -tlnp | grep -E '443|8900'
sudo ss -ulnp | grep 53
```

### Hotspot doesn't appear

**Check Wi-Fi interface:**
```bash
iw list  # Verify AP mode support
rfkill list  # Check if Wi-Fi is blocked
```

**Unblock if necessary:**
```bash
sudo rfkill unblock wifi
```

**Restart networking:**
```bash
sudo systemctl restart networking
sudo fsd-control restart
```

### Vehicle not getting IP

**Check DHCP server:**
```bash
sudo systemctl status fsd-dnsmasq
tail -f /var/log/syslog | grep dnsmasq
```

**Verify clients:**
```bash
iw dev wlan0 station dump  # Show connected clients
```

### No intercepts showing

**Check DNS resolution:**
```bash
# From vehicle or test device connected to FSD-PC
nslookup mothership.vn.teslamotors.com 192.168.4.1
# Should return 192.168.4.1
```

**Check intercept logs:**
```bash
tail -f /var/log/fsd-mitm/hits.jsonl
tail -f /var/log/fsd-mitm/dns.jsonl
```

**Verify mitmproxy is running:**
```bash
ps aux | grep mitmdump
sudo ss -tlnp | grep 443
```

---

## Configuration Changes

### Edit Payload

**Via dashboard:**
- http://192.168.4.1:8900/config (form editor)
- http://192.168.4.1:8900/payload (JSON editor)

**Via command line:**
```bash
sudo nano /opt/fsd-mitm/app/payload.json
# Changes take effect immediately (hot-reload)
```

**Rollback to defaults:**
```bash
sudo cp /opt/fsd-mitm/app/payload-282b.json /opt/fsd-mitm/app/payload.json
```

### Switch to Observe Mode

**Only log requests without responding:**
```bash
echo '{"mode":"observe"}' | sudo tee /opt/fsd-mitm/app/mode.json
# Changes take effect on next request
```

**Switch back to reply mode:**
```bash
echo '{"mode":"reply"}' | sudo tee /opt/fsd-mitm/app/mode.json
```

---

## Performance Optimization

### For Raspberry Pi

**Enable hardware acceleration:**
```bash
# Edit boot config
sudo nano /boot/config.txt

# Add or uncomment:
arm_64bit=1
gpu_mem=16  # Minimal GPU memory (we don't need graphics)
```

**Reduce swappiness:**
```bash
echo "vm.swappiness=10" | sudo tee -a /etc/sysctl.conf
sudo sysctl -p
```

**Disable unnecessary services:**
```bash
sudo systemctl disable bluetooth
sudo systemctl disable avahi-daemon
```

### Monitor Resources

**Check CPU/Memory:**
```bash
htop
```

**Check temperature (Pi only):**
```bash
vcgencmd measure_temp
```

**Monitor network:**
```bash
iftop -i wlan0
```

---

## Security Considerations

### Change Default Passwords

**Hotspot password:**
```bash
sudo nano /etc/fsd-mitm/hostapd.conf
# Change wpa_passphrase line
sudo fsd-control restart
```

**SSH (highly recommended):**
```bash
# Use key-based authentication
ssh-copy-id pi@raspberrypi.local

# Disable password auth
sudo nano /etc/ssh/sshd_config
# Set: PasswordAuthentication no
sudo systemctl restart sshd
```

### Firewall

The installation configures iptables automatically. To review:
```bash
sudo iptables -L -n -v
sudo iptables -t nat -L -n -v
```

---

## Uninstallation

**Remove FSD intercept:**
```bash
cd ~/Tesla-drug
sudo ./install-linux.sh --uninstall
```

This will:
- Stop all services
- Remove systemd units
- Delete installation directory
- Remove service user
- Keep logs in `/var/log/fsd-mitm` (manual removal if needed)

---

## Advanced Usage

### Manual Service Control

**Without using fsd-control:**
```bash
# Start services individually
sudo systemctl start fsd-hotspot
sudo systemctl start fsd-dnsmasq
sudo systemctl start fsd-mitm

# Check individual service status
sudo systemctl status fsd-mitm
```

### Development Mode

**Run from source without installing:**
```bash
cd ~/Tesla-drug/app

# Setup Python venv
python3 -m venv ../.venv
../.venv/bin/pip install -r requirements.txt

# Start services manually (requires root for ports 443/53)
sudo bash start-hotspot.sh
```

### Custom Python Version

**Using a specific Python version:**
```bash
# Install Python 3.11
sudo apt install python3.11 python3.11-venv

# Recreate venv
sudo rm -rf /opt/fsd-mitm/venv
sudo -u fsd-mitm python3.11 -m venv /opt/fsd-mitm/venv
sudo -u fsd-mitm /opt/fsd-mitm/venv/bin/pip install -r /opt/fsd-mitm/app/requirements.txt
```

---

## Differences from Windows Version

### Architecture Changes

| Component | Windows | Linux |
|-----------|---------|-------|
| Hotspot | Windows Mobile Hotspot | hostapd |
| DHCP | Windows built-in | dnsmasq |
| DNS | dns_sink.py | dnsmasq + dns_sink.py |
| Firewall | Windows Firewall | iptables |
| Services | PowerShell scripts | systemd |
| Auto-start | Registry | systemd enable |

### Feature Parity

**Supported on Linux:**
- ✅ Wi-Fi hotspot (AP mode)
- ✅ DHCP server
- ✅ DNS hijacking
- ✅ 443 HTTPS intercept
- ✅ Dashboard (port 8900)
- ✅ Payload editing
- ✅ Observe mode
- ✅ Hot-reload

**Linux-native implementations:**
- ✅ Routing/NAT (iptables MASQUERADE replaces Windows ARP redirection)
- ✅ Service watchdog (systemd Restart=on-failure replaces supervise_all.py)
- ➖ Windows PowerShell tools (not needed - Linux uses bash/systemd)

---

## Getting Help

### Log Locations

```bash
/var/log/fsd-mitm/           # Application logs
/var/log/syslog              # System logs (dnsmasq, hostapd)
journalctl -u fsd-mitm       # Service logs
```

### Diagnostic Commands

```bash
# Full system diagnostic
sudo fsd-control status
ip addr show
ip route show
sudo iptables -L -n
sudo ss -tlnp
sudo ss -ulnp
iw dev wlan0 station dump
```

### Common Issues

1. **"Cannot start hostapd"** → Check if wlan0 supports AP mode: `iw list`
2. **"Port 53 already in use"** → Stop systemd-resolved: `sudo systemctl stop systemd-resolved`
3. **"No internet on vehicle"** → Check NAT: `sudo iptables -t nat -L -n -v`
4. **"Dashboard not accessible"** → Check firewall: `sudo iptables -L INPUT -n`

---

## Contributing

This is the Linux branch of the Tesla-drug project. For improvements:
1. Create a fork
2. Make changes on `linux` branch
3. Test on actual Raspberry Pi hardware
4. Submit pull request

---

## License

Same as main project. See LICENSE file.

---

**Dashboard:** http://192.168.4.1:8900  
**GitHub:** https://github.com/mondychan/Tesla-drug/tree/linux
