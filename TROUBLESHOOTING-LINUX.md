# Troubleshooting Guide - Linux/Raspberry Pi

Common issues and solutions for the FSD Intercept Linux port.

---

## Installation Issues

### "Cannot find Python 3.10+"

**Problem:** System Python is too old.

**Solution:**
```bash
# On Raspberry Pi OS / Debian
sudo apt install python3.11 python3.11-venv python3.11-dev

# Then specify Python version
sudo PYTHON=python3.11 ./install-linux.sh
```

### "hostapd: command not found"

**Problem:** Missing system packages.

**Solution:**
```bash
# Install all required packages
sudo apt update
sudo apt install hostapd dnsmasq iptables wireless-tools
```

### "Installation fails with permission denied"

**Problem:** Not running as root.

**Solution:**
```bash
# Always use sudo for installation
sudo ./install-linux.sh
# Or
sudo make install
```

---

## Hotspot Issues

### Hotspot doesn't appear / wlan0 not found

**Problem:** Wireless interface not available or wrong name.

**Check interface name:**
```bash
ip link show | grep wlan
# Or
iw dev
```

**Solution:**
```bash
# If your interface is wlan1 or something else
sudo nano /etc/fsd-mitm/hostapd.conf
# Change: interface=wlan0 to interface=wlan1

sudo nano /etc/fsd-mitm/dnsmasq.conf
# Change: interface=wlan0 to interface=wlan1

# Also update start script
sudo nano /opt/fsd-mitm/app/start-hotspot.sh
# Change WLAN_INTERFACE="wlan0" to your interface

# Restart
sudo fsd-control restart
```

### "nl80211: Could not configure driver mode"

**Problem:** Interface doesn't support AP mode or is in use.

**Check AP mode support:**
```bash
iw list | grep -A 10 "Supported interface modes"
# Look for "* AP" in output
```

**Solution:**
```bash
# If not supported, you may need:
# 1. Different USB Wi-Fi adapter (Realtek RTL8192, Atheros AR9271)
# 2. Different Raspberry Pi model (3B+ or 4B recommended)

# If supported but failing:
sudo rfkill unblock wifi
sudo ip link set wlan0 down
sudo iw dev wlan0 set type managed
sudo ip link set wlan0 up
sudo fsd-control restart
```

### Hotspot starts but no devices can connect

**Problem:** Country code not set, channel conflict.

**Solution:**
```bash
sudo nano /etc/fsd-mitm/hostapd.conf
# Add at top:
country_code=US  # Or your country code (GB, DE, JP, etc.)

# Try different channel
channel=1  # Instead of 7

sudo fsd-control restart
```

---

## Network Issues

### Vehicle connects but gets no IP address

**Problem:** DHCP server not working.

**Check dnsmasq:**
```bash
sudo systemctl status fsd-dnsmasq
journalctl -u fsd-dnsmasq -n 50
```

**Solution:**
```bash
# Restart dnsmasq
sudo systemctl restart fsd-dnsmasq

# Check if port 67 (DHCP) is free
sudo ss -ulnp | grep 67

# If conflict, stop other DHCP servers
sudo systemctl stop systemd-networkd
```

### Vehicle has IP but no internet

**Problem:** NAT/routing not configured.

**Check IP forwarding:**
```bash
cat /proc/sys/net/ipv4/ip_forward
# Should be 1
```

**Check NAT rules:**
```bash
sudo iptables -t nat -L -n -v
# Should see MASQUERADE rule
```

**Solution:**
```bash
# Enable IP forwarding
echo 1 | sudo tee /proc/sys/net/ipv4/ip_forward

# Add NAT rule manually
sudo iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
sudo iptables -A FORWARD -i wlan0 -o eth0 -j ACCEPT
sudo iptables -A FORWARD -i eth0 -o wlan0 -m state --state RELATED,ESTABLISHED -j ACCEPT

# Or restart services
sudo fsd-control restart
```

### "Cannot reach dashboard at 192.168.4.1:8900"

**Problem:** Service not running or firewall blocking.

**Check if running:**
```bash
sudo ss -tlnp | grep 8900
ps aux | grep fsd_panel
```

**Solution:**
```bash
# Check service status
sudo systemctl status fsd-mitm

# Check firewall
sudo iptables -L INPUT -n | grep 8900

# View service logs
sudo journalctl -u fsd-mitm -f

# Restart service
sudo systemctl restart fsd-mitm
```

---

## Service Issues

### "Port 53 already in use"

**Problem:** systemd-resolved or another DNS server running.

**Solution:**
```bash
# Check what's using port 53
sudo ss -ulnp | grep :53

# If systemd-resolved:
sudo systemctl disable systemd-resolved
sudo systemctl stop systemd-resolved

# Remove symlink and create static resolv.conf
sudo rm /etc/resolv.conf
echo "nameserver 8.8.8.8" | sudo tee /etc/resolv.conf
echo "nameserver 8.8.4.4" | sudo tee -a /etc/resolv.conf

# Restart
sudo fsd-control restart
```

### "Port 443 already in use"

**Problem:** Another service (nginx, apache) using 443.

**Solution:**
```bash
# Check what's using 443
sudo ss -tlnp | grep :443

# Stop conflicting service
sudo systemctl stop nginx
sudo systemctl stop apache2

# Or change FSD to use different port
# Edit: /opt/fsd-mitm/app/cli.py
# Change --https-port 443 to --https-port 8443
```

### Services keep crashing/restarting

**Problem:** Resource exhaustion or configuration error.

**Check logs:**
```bash
sudo journalctl -u fsd-mitm -n 100
sudo journalctl -u fsd-hotspot -n 100
sudo journalctl -u fsd-dnsmasq -n 100
```

**Check resources:**
```bash
free -h  # Memory
df -h    # Disk space
vcgencmd measure_temp  # Temperature (Pi only)
```

**Solution:**
```bash
# If out of memory:
# Reduce memory usage by disabling unused services
sudo systemctl disable bluetooth
sudo systemctl disable avahi-daemon

# If overheating (Pi):
# Add heatsink/fan, improve ventilation

# If disk full:
# Clean logs
sudo rm -rf /opt/fsd-mitm/app/logs/*.log
sudo rm -rf /var/log/fsd-mitm/*.log
```

---

## Intercept Issues

### No hits showing in dashboard

**Problem:** DNS not redirecting or mitmproxy not intercepting.

**Test DNS resolution from vehicle:**
```bash
# From device connected to FSD-PC hotspot:
nslookup mothership.vn.teslamotors.com 192.168.4.1
# Should return 192.168.4.1
```

**Check intercept logs:**
```bash
tail -f /var/log/fsd-mitm/hits.jsonl
tail -f /var/log/fsd-mitm/dns.jsonl
```

**Solution:**
```bash
# Verify dnsmasq config
cat /etc/fsd-mitm/dnsmasq.conf | grep address=

# Should have:
# address=/mothership.vn.teslamotors.com/192.168.4.1

# Restart services
sudo fsd-control restart
```

### Dashboard shows traffic but no HIT records

**Problem:** Path not matching or mode set to observe.

**Check mode:**
```bash
cat /opt/fsd-mitm/app/mode.json
# Should be: {"mode":"reply"}
```

**Check payload:**
```bash
ls -lh /opt/fsd-mitm/app/payload.json
# Should exist and be ~300 bytes
```

**Solution:**
```bash
# Ensure reply mode
echo '{"mode":"reply"}' | sudo tee /opt/fsd-mitm/app/mode.json

# Verify payload exists
if [ ! -f /opt/fsd-mitm/app/payload.json ]; then
    sudo cp /opt/fsd-mitm/app/payload-282b.json /opt/fsd-mitm/app/payload.json
fi

# No restart needed (hot-reload)
```

---

## Performance Issues

### High CPU usage

**Problem:** Raspberry Pi struggling with TLS interception.

**Check CPU:**
```bash
htop
# Or
top
```

**Solution:**
```bash
# Reduce concurrent connections limit in mitmproxy
# (requires editing cli.py or starting manually with --set connection_strategy=lazy)

# Upgrade to Raspberry Pi 4B if using 3B
# Consider x86_64 system for heavy loads
```

### Slow dashboard response

**Problem:** Insufficient resources or slow disk.

**Check I/O:**
```bash
iostat -x 1 10
```

**Solution:**
```bash
# Use faster microSD card (UHS-I or better)
# Reduce log verbosity
# Disable query logging in dnsmasq.conf:
sudo nano /etc/fsd-mitm/dnsmasq.conf
# Comment out: # log-queries

sudo fsd-control restart
```

---

## Raspberry Pi Specific

### "Under-voltage detected"

**Problem:** Insufficient power supply.

**Solution:**
```bash
# Use official Raspberry Pi power supply
# Pi 4: 5V 3A USB-C
# Pi 3: 5V 2.5A micro-USB

# Check current power supply output
# Avoid phone chargers, use dedicated PSU
```

### Wi-Fi keeps disconnecting

**Problem:** Power management or interference.

**Solution:**
```bash
# Disable Wi-Fi power management
sudo iw dev wlan0 set power_save off

# Make permanent:
echo "iw dev wlan0 set power_save off" | sudo tee -a /etc/rc.local

# Or
sudo nano /etc/NetworkManager/conf.d/wifi-powersave.conf
# Add:
# [connection]
# wifi.powersave = 2
```

### SD card corruption

**Problem:** Unexpected power loss, cheap card.

**Prevention:**
```bash
# Use quality microSD card (SanDisk, Samsung)
# Enable daily log rotation (see REQUIREMENTS-LINUX.md)
# Use proper shutdown: sudo shutdown -h now

# Recovery:
# Flash new SD card, reinstall
# Logs may be lost if /var/log corrupted
```

---

## Development/Testing

### Running from source (without installing)

```bash
cd Tesla-drug
bash setup-permissions.sh

# Setup venv
./install.sh --venv-only

# Start services (requires root for ports 443/53)
sudo bash app/start-hotspot.sh

# Stop
sudo bash app/stop-hotspot.sh --all
```

### Testing without vehicle

```bash
# Test DNS resolution
dig @192.168.4.1 mothership.vn.teslamotors.com

# Test HTTPS intercept
curl -k https://192.168.4.1:443

# Test dashboard
curl http://192.168.4.1:8900
```

---

## Getting More Help

### Gather diagnostic information

```bash
# Run test script
sudo bash test-linux.sh > diagnostic.txt 2>&1

# Gather logs
sudo journalctl -u fsd-mitm -n 200 >> diagnostic.txt
sudo journalctl -u fsd-hotspot -n 50 >> diagnostic.txt
sudo journalctl -u fsd-dnsmasq -n 50 >> diagnostic.txt

# System info
uname -a >> diagnostic.txt
cat /etc/os-release >> diagnostic.txt
ip addr show >> diagnostic.txt
iw list >> diagnostic.txt

# Share diagnostic.txt when asking for help
```

### Useful commands for debugging

```bash
# Monitor all logs in real-time
sudo journalctl -f

# Monitor specific service
sudo journalctl -u fsd-mitm -f

# Check all listening ports
sudo ss -tulnp

# Monitor network traffic
sudo tcpdump -i wlan0 -n

# Monitor wireless
watch -n1 'iw dev wlan0 station dump'

# Check firewall
sudo iptables -L -n -v
sudo iptables -t nat -L -n -v
```

---

## Clean Reinstall

If all else fails, completely remove and reinstall:

```bash
# Stop all services
sudo fsd-control stop

# Uninstall
sudo ./install-linux.sh --uninstall

# Clean up any remaining files
sudo rm -rf /opt/fsd-mitm
sudo rm -rf /etc/fsd-mitm
sudo rm -rf /var/log/fsd-mitm
sudo rm -f /usr/local/bin/fsd-control
sudo rm -f /etc/systemd/system/fsd-*.service
sudo systemctl daemon-reload

# Reinstall
sudo ./install-linux.sh

# Start
sudo fsd-control start
```
