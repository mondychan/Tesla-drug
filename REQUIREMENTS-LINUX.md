# System Requirements for Linux Installation

## Required System Packages

### Debian/Ubuntu/Raspberry Pi OS
```bash
sudo apt-get install -y \
    python3-pip \
    python3-venv \
    python3-dev \
    hostapd \
    dnsmasq \
    iptables \
    bridge-utils \
    wireless-tools \
    net-tools \
    iproute2 \
    tcpdump \
    libnetfilter-queue-dev \
    build-essential
```

### Fedora/RHEL/CentOS
```bash
sudo dnf install -y \
    python3-pip \
    python3-devel \
    hostapd \
    dnsmasq \
    iptables \
    bridge-utils \
    wireless-tools \
    net-tools \
    iproute \
    tcpdump \
    libnetfilter_queue-devel \
    gcc \
    make
```

### Arch Linux
```bash
sudo pacman -S \
    python-pip \
    python-virtualenv \
    hostapd \
    dnsmasq \
    iptables \
    bridge-utils \
    wireless_tools \
    net-tools \
    iproute2 \
    tcpdump \
    libnetfilter_queue \
    base-devel
```

## Python Version
- **Minimum:** Python 3.10
- **Recommended:** Python 3.11 or 3.12

## Hardware Requirements

### Minimum
- **CPU:** ARMv7+ or x86_64
- **RAM:** 512MB
- **Storage:** 2GB free space
- **Network:** Wi-Fi capable of AP mode + Ethernet/second Wi-Fi for uplink

### Recommended (Raspberry Pi 4)
- **CPU:** ARM Cortex-A72 (4 cores)
- **RAM:** 2GB or more
- **Storage:** 16GB microSD (Class 10)
- **Network:** Built-in Wi-Fi + Gigabit Ethernet

## Wireless Interface Requirements

The wireless interface (typically wlan0) must support **AP mode** (Access Point).

**Check if your interface supports AP mode:**
```bash
iw list | grep -A 10 "Supported interface modes"
```

Look for `* AP` in the output.

**Common Supported Hardware:**
- Raspberry Pi built-in Wi-Fi (BCM43xx)
- Realtek RTL8188/RTL8192 series
- Atheros AR9271
- Ralink RT5370/RT5572

## Network Configuration

### Required Network Interfaces
- **wlan0:** Wi-Fi interface for vehicle hotspot (AP mode)
- **eth0 or wlan1:** Internet uplink (NAT upstream)

### Firewall Requirements
- Must be able to configure iptables rules
- NAT/masquerading support in kernel
- Port forwarding support

### DNS Requirements
- Port 53 (UDP) must be available
- systemd-resolved may conflict (can be disabled)

## Kernel Requirements

**Required kernel features:**
- `CONFIG_NETFILTER=y`
- `CONFIG_IP_NF_NAT=y`
- `CONFIG_NF_NAT=y`
- `CONFIG_IP_NF_TARGET_MASQUERADE=y`

**Check if features are enabled:**
```bash
zcat /proc/config.gz | grep -E 'CONFIG_NETFILTER|CONFIG_IP_NF_NAT|CONFIG_NF_NAT|CONFIG_IP_NF_TARGET_MASQUERADE'
```

Or check modprobe:
```bash
lsmod | grep -E 'iptable_nat|nf_nat'
```

## Tested Platforms

### Fully Tested ✓
- Raspberry Pi OS (Bullseye) - Raspberry Pi 4B
- Ubuntu Server 22.04 LTS - Raspberry Pi 4B
- Debian 11 (Bullseye) - x86_64

### Partially Tested
- Raspberry Pi OS (Buster) - Raspberry Pi 3B+
- Ubuntu Desktop 20.04 LTS - x86_64
- Arch Linux ARM - Raspberry Pi 4B

### Known Issues

**Raspberry Pi Zero/Zero W:**
- Limited CPU power, may struggle with TLS interception
- 512MB RAM may be insufficient under load
- Not recommended for production use

**Virtual Machines:**
- Wi-Fi passthrough may not work reliably
- AP mode often unavailable in VM environments
- Use physical hardware for best results

**USB Wi-Fi Adapters:**
- Compatibility varies by chipset
- Many adapters don't support AP mode
- Test with `iw list` before purchase

## Performance Expectations

### Raspberry Pi 4B (2GB+)
- **Concurrent connections:** 5-10 vehicles
- **Dashboard response time:** <100ms
- **TLS handshake time:** ~200-500ms
- **CPU usage (idle):** 5-10%
- **CPU usage (active intercept):** 20-40%
- **Memory usage:** 300-500MB

### Raspberry Pi 3B+
- **Concurrent connections:** 2-5 vehicles
- **Dashboard response time:** <200ms
- **TLS handshake time:** ~500-1000ms
- **CPU usage (idle):** 10-15%
- **CPU usage (active intercept):** 40-70%
- **Memory usage:** 300-500MB

### x86_64 (Modern CPU)
- **Concurrent connections:** 20+ vehicles
- **Dashboard response time:** <50ms
- **TLS handshake time:** <100ms
- **CPU usage:** Minimal (<5%)
- **Memory usage:** 300-600MB

## Power Requirements

### Raspberry Pi 4B
- **Official PSU:** 5V 3A USB-C (recommended)
- **Minimum:** 5V 2.5A
- **Average consumption:** 2-4W idle, 4-8W active

### Raspberry Pi 3B+
- **Official PSU:** 5V 2.5A micro-USB (recommended)
- **Minimum:** 5V 2A
- **Average consumption:** 1.5-3W idle, 3-5W active

**Warning:** Underpowered Pi may cause:
- Random reboots
- Wi-Fi disconnections
- SD card corruption
- Throttling under load

## Storage Recommendations

### microSD Card
- **Minimum:** 8GB (Raspberry Pi OS Lite)
- **Recommended:** 16GB+ Class 10 or UHS-I
- **Avoid:** Generic/no-name cards (high failure rate)

### Recommended Brands
- SanDisk Extreme/Ultra
- Samsung EVO/PRO
- Kingston Canvas

### Log Rotation
Logs are stored in `/var/log/fsd-mitm/`. Consider:
```bash
# Add log rotation
sudo nano /etc/logrotate.d/fsd-mitm
```

```
/var/log/fsd-mitm/*.log {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
}
```

## Security Considerations

### Default Credentials
- **SSH:** Change default `pi` password immediately
- **Wi-Fi:** Default password is `fsd2026!!` (change in config)

### Network Isolation
- Hotspot network (192.168.4.0/24) is isolated
- NAT provides basic security
- No services exposed to upstream network by default

### Firewall
- iptables rules configured automatically
- Only required ports opened (443, 53, 8900)
- Incoming connections blocked by default

### Updates
```bash
# Regular system updates
sudo apt update && sudo apt upgrade -y

# Update Python packages
sudo -u fsd-mitm /opt/fsd-mitm/venv/bin/pip install --upgrade pip
sudo -u fsd-mitm /opt/fsd-mitm/venv/bin/pip install --upgrade -r /opt/fsd-mitm/app/requirements.txt
```

## Troubleshooting Package Issues

### hostapd fails to install
```bash
# Raspberry Pi OS may need this
sudo apt-get install -y raspberrypi-kernel-headers
```

### Python build fails
```bash
# Install additional build dependencies
sudo apt-get install -y \
    libssl-dev \
    libffi-dev \
    python3-distutils \
    pkg-config
```

### dnsmasq conflicts with systemd-resolved
```bash
# Disable systemd-resolved
sudo systemctl disable systemd-resolved
sudo systemctl stop systemd-resolved

# Remove symlink
sudo rm /etc/resolv.conf

# Create static resolv.conf
echo "nameserver 8.8.8.8" | sudo tee /etc/resolv.conf
```

## Verification Commands

**After installation, verify:**
```bash
# Check services
sudo systemctl status fsd-mitm
sudo systemctl status fsd-hotspot
sudo systemctl status fsd-dnsmasq

# Check network
ip addr show wlan0
iw dev wlan0 info

# Check firewall
sudo iptables -L -n
sudo iptables -t nat -L -n

# Check processes
ps aux | grep -E 'hostapd|dnsmasq|python.*fsd'

# Check ports
sudo ss -tlnp | grep -E '443|8900'
sudo ss -ulnp | grep 53
```
