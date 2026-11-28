# Installation Fixes - Raspberry Pi Real Hardware Testing

## Issues Found During Real Hardware Testing

### 1. **Privileged Ports Issue**
**Problem**: Systemd service running as unprivileged user `fsd-mitm` cannot bind to ports 443 and 53.

**Solution**: 
- Changed `fsd-mitm.service` to run as `root` user
- Ports 443 (HTTPS) and 53 (DNS) now accessible

### 2. **Port 53 Conflict**
**Problem**: Both `fsd-dnsmasq.service` and `dns_sink.py` tried to bind to port 53.

**Solution**:
- Disabled DNS in dnsmasq (set `port=0`)
- dnsmasq now handles DHCP only
- dns_sink.py handles DNS exclusively
- Both run without conflict

### 3. **Service Architecture Issue**
**Problem**: `cli.py start` exits after starting background processes, causing systemd to think service failed.

**Solution**:
- Changed systemd service to start components directly
- All three components (mitmdump, dns_sink.py, fsd_panel.py) started in one ExecStart
- Service stays running with `wait` command

## Changes Made

### `install-linux.sh`

**create_systemd_services():**
```bash
# OLD:
User=fsd-mitm
ExecStart=/opt/fsd-mitm/venv/bin/python /opt/fsd-mitm/app/cli.py start --ip 192.168.4.1

# NEW:
User=root
ExecStart=/bin/bash -c 'mitmdump ... & dns_sink.py ... & fsd_panel.py ... & wait'
```

**configure_network():**
```bash
# OLD dnsmasq.conf:
server=8.8.8.8
address=/mothership.vn.teslamotors.com/192.168.4.1

# NEW dnsmasq.conf:
port=0  # DNS disabled - handled by dns_sink.py
# DHCP only
```

### `config-examples/fsd-mitm.service`
- Updated to match working configuration from real hardware
- User: root
- Direct process execution
- Proper background process management

### `config-examples/dnsmasq.conf`
- Added `port=0` to disable DNS
- DHCP only configuration
- Clear comments explaining why

## Tested On

- **Hardware**: Raspberry Pi 3 Model B Rev 1.2
- **OS**: Debian GNU/Linux 13 (trixie)
- **Kernel**: 6.18.50+rpt-rpi-v8 aarch64
- **Python**: 3.13.5

## Verification

After installation:
```bash
systemctl status fsd-mitm.service
# Active: active (running)

systemctl status fsd-hotspot.service  
# Active: active (running)

systemctl status fsd-dnsmasq.service
# Active: active (running)

curl http://192.168.4.1:8900
# Dashboard accessible

ss -tlnp | grep 8900
# Dashboard listening on 0.0.0.0:8900
```

## Next Installation

Run these commands:
```bash
git clone -b linux https://github.com/mondychan/Tesla-drug.git
cd Tesla-drug
sudo bash install-linux.sh
```

Installation will now complete without manual fixes.
