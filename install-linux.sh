#!/usr/bin/env bash
# install-linux.sh - FSD Intercept Environment Linux/Raspberry Pi Installer
# 
# This script installs and configures the FSD intercept system on Debian-based
# Linux distributions, with specific optimizations for Raspberry Pi.
#
# Usage:
#   sudo ./install-linux.sh                    # Full installation
#   sudo ./install-linux.sh --check            # Check prerequisites only
#   sudo ./install-linux.sh --uninstall        # Remove installation

set -e

# Configuration
INSTALL_DIR="/opt/fsd-mitm"
SERVICE_USER="fsd-mitm"
VENV_DIR="$INSTALL_DIR/venv"
LOG_DIR="/var/log/fsd-mitm"
SYSTEMD_DIR="/etc/systemd/system"
CONFIG_DIR="/etc/fsd-mitm"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Counters
OK_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

# Functions
log_step() {
    echo -e "\n${CYAN}[$1] $2${NC}"
}

log_ok() {
    echo -e "     ${GREEN}OK${NC}    $1"
    OK_COUNT=$((OK_COUNT + 1))
}

log_warn() {
    echo -e "     ${YELLOW}WARN${NC}  $1"
    WARN_COUNT=$((WARN_COUNT + 1))
}

log_fail() {
    echo -e "     ${RED}FAIL${NC}  $1"
    FAIL_COUNT=$((FAIL_COUNT + 1))
}

log_info() {
    echo -e "           ${BLUE}$1${NC}"
}

check_root() {
    if [ "$EUID" -ne 0 ]; then
        log_fail "This script must be run as root (use sudo)"
        exit 1
    fi
}

detect_system() {
    log_step "0/8" "Detecting system"
    
    # Detect OS
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS_NAME="$NAME"
        OS_VERSION="$VERSION_ID"
        log_ok "OS: $OS_NAME $OS_VERSION"
    else
        log_fail "Cannot detect OS (no /etc/os-release)"
        exit 1
    fi
    
    # Detect Raspberry Pi
    if [ -f /proc/device-tree/model ]; then
        PI_MODEL=$(cat /proc/device-tree/model 2>/dev/null || echo "Unknown")
        log_ok "Raspberry Pi detected: $PI_MODEL"
        IS_RPI=true
    else
        log_info "Not running on Raspberry Pi"
        IS_RPI=false
    fi
    
    # Check architecture
    ARCH=$(uname -m)
    log_ok "Architecture: $ARCH"
}

check_prerequisites() {
    log_step "1/8" "Checking prerequisites"
    
    # Check Python
    if command -v python3 >/dev/null 2>&1; then
        PY_VERSION=$(python3 --version | cut -d' ' -f2)
        PY_MAJOR=$(echo "$PY_VERSION" | cut -d'.' -f1)
        PY_MINOR=$(echo "$PY_VERSION" | cut -d'.' -f2)
        
        if [ "$PY_MAJOR" -eq 3 ] && [ "$PY_MINOR" -ge 10 ]; then
            log_ok "Python $PY_VERSION"
        else
            log_fail "Python 3.10+ required, found $PY_VERSION"
            exit 1
        fi
    else
        log_fail "Python 3 not found"
        exit 1
    fi
    
    # Check required commands
    for cmd in git systemctl iptables ip; do
        if command -v "$cmd" >/dev/null 2>&1; then
            log_ok "$cmd available"
        else
            log_fail "$cmd not found"
            exit 1
        fi
    done
    
    # Check if hostapd is available (for AP mode)
    if command -v hostapd >/dev/null 2>&1; then
        log_ok "hostapd available"
    else
        log_warn "hostapd not installed (will install)"
    fi
    
    # Check if dnsmasq is available (for DHCP/DNS)
    if command -v dnsmasq >/dev/null 2>&1; then
        log_ok "dnsmasq available"
    else
        log_warn "dnsmasq not installed (will install)"
    fi
}

install_dependencies() {
    log_step "2/8" "Installing system dependencies"
    
    # Update package lists
    log_info "Updating package lists..."
    apt-get update -qq
    
    # Install required packages
    PACKAGES=(
        "python3-pip"
        "python3-venv"
        "python3-dev"
        "hostapd"
        "dnsmasq"
        "iptables"
        "bridge-utils"
        "wireless-tools"
        "net-tools"
        "iproute2"
        "tcpdump"
        "libnetfilter-queue-dev"
        "build-essential"
    )
    
    log_info "Installing packages..."
    for pkg in "${PACKAGES[@]}"; do
        if dpkg -l | grep -q "^ii  $pkg"; then
            log_ok "$pkg already installed"
        else
            apt-get install -y "$pkg" >/dev/null 2>&1
            log_ok "$pkg installed"
        fi
    done
}

create_user() {
    log_step "3/8" "Creating service user"
    
    if id "$SERVICE_USER" >/dev/null 2>&1; then
        log_ok "User $SERVICE_USER already exists"
    else
        useradd -r -s /bin/false -d "$INSTALL_DIR" "$SERVICE_USER"
        log_ok "User $SERVICE_USER created"
    fi
    
    # Add to netdev group for wireless control
    usermod -a -G netdev "$SERVICE_USER" 2>/dev/null || true
}

install_files() {
    log_step "4/8" "Installing files"
    
    # Create directories
    mkdir -p "$INSTALL_DIR"
    mkdir -p "$LOG_DIR"
    mkdir -p "$CONFIG_DIR"
    mkdir -p "$INSTALL_DIR/app"
    
    # Copy application files
    SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    
    if [ -d "$SCRIPT_DIR/app" ]; then
        cp -r "$SCRIPT_DIR/app/"* "$INSTALL_DIR/app/"
        log_ok "Application files copied"
    else
        log_fail "Cannot find app directory"
        exit 1
    fi
    
    # Copy payload files
    for file in payload.json payload-16f.json payload-282b.json mode.json; do
        if [ -f "$SCRIPT_DIR/app/$file" ]; then
            cp "$SCRIPT_DIR/app/$file" "$INSTALL_DIR/app/"
        fi
    done
    
    # Set ownership
    chown -R "$SERVICE_USER:$SERVICE_USER" "$INSTALL_DIR"
    chown -R "$SERVICE_USER:$SERVICE_USER" "$LOG_DIR"
    chmod 755 "$INSTALL_DIR"
    
    log_ok "File permissions set"
}

setup_python_venv() {
    log_step "5/8" "Setting up Python virtual environment"
    
    # Create venv
    if [ -d "$VENV_DIR" ]; then
        log_info "Removing old venv..."
        rm -rf "$VENV_DIR"
    fi
    
    python3 -m venv "$VENV_DIR"
    log_ok "Virtual environment created"
    
    # Install Python dependencies
    log_info "Installing Python packages..."
    "$VENV_DIR/bin/pip" install --upgrade pip >/dev/null 2>&1
    
    if [ -f "$INSTALL_DIR/app/requirements.txt" ]; then
        "$VENV_DIR/bin/pip" install -r "$INSTALL_DIR/app/requirements.txt" >/dev/null 2>&1
        log_ok "Python dependencies installed"
    else
        log_fail "requirements.txt not found"
        exit 1
    fi
    
    # Verify critical packages
    if "$VENV_DIR/bin/python" -c "import flask, mitmproxy" 2>/dev/null; then
        log_ok "Critical packages verified (Flask, mitmproxy)"
    else
        log_fail "Failed to import required packages"
        exit 1
    fi
}

create_systemd_services() {
    log_step "6/8" "Creating systemd services"
    
    # Main FSD service - runs all components (mitm, dns, dashboard)
    # Runs as root to allow binding to privileged ports (443, 53)
    cat > "$SYSTEMD_DIR/fsd-mitm.service" << 'EOF'
[Unit]
Description=FSD Intercept Main Service
Documentation=https://github.com/mondychan/Tesla-drug/tree/linux
After=network-online.target fsd-hotspot.service
Wants=network-online.target
Requires=fsd-hotspot.service

[Service]
Type=simple
User=root
Group=root
WorkingDirectory=/opt/fsd-mitm/app

# Start all three components in background
ExecStartPre=/bin/sleep 2
ExecStart=/bin/bash -c '/opt/fsd-mitm/venv/bin/mitmdump -s /opt/fsd-mitm/app/fsd_mock.py --set confdir=/opt/fsd-mitm/app/certs2 --set ssl_insecure=true --set connection_strategy=lazy --set block_global=false --mode reverse:https://api-prd.vn.cloud.tesla.cn@443 & /opt/fsd-mitm/venv/bin/python /opt/fsd-mitm/app/dns_sink.py --ip 192.168.4.1 --bind 192.168.4.1 --port 53 --redirect api-prd.vn.cloud.tesla.cn & /opt/fsd-mitm/venv/bin/python /opt/fsd-mitm/app/web/fsd_panel.py --port 8900 --https-port 443 & wait'

Restart=on-failure
RestartSec=10
StartLimitBurst=5
StartLimitIntervalSec=60

StandardOutput=journal
StandardError=journal
SyslogIdentifier=fsd-mitm

[Install]
WantedBy=multi-user.target
EOF
    log_ok "fsd-mitm.service created"
    
    # Hotspot service (hostapd wrapper)
    cat > "$SYSTEMD_DIR/fsd-hotspot.service" << 'EOF'
[Unit]
Description=FSD Wi-Fi Hotspot
Before=fsd-mitm.service
After=network.target

[Service]
Type=forking
ExecStartPre=/usr/sbin/rfkill unblock wifi
ExecStartPre=/usr/sbin/ip addr flush dev wlan0
ExecStartPre=/usr/sbin/ip addr add 192.168.4.1/24 dev wlan0
ExecStart=/usr/sbin/hostapd -B /etc/fsd-mitm/hostapd.conf
ExecStop=/usr/bin/killall hostapd
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    log_ok "fsd-hotspot.service created"
    
    # DHCP service (dnsmasq for DHCP only, DNS disabled)
    cat > "$SYSTEMD_DIR/fsd-dnsmasq.service" << 'EOF'
[Unit]
Description=FSD DHCP Server (DNS disabled)
After=fsd-hotspot.service
Before=fsd-mitm.service

[Service]
Type=forking
ExecStart=/usr/sbin/dnsmasq --conf-file=/etc/fsd-mitm/dnsmasq.conf
ExecStop=/usr/bin/killall dnsmasq
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    log_ok "fsd-dnsmasq.service created (DHCP only)"
    
    # Disable system dnsmasq if it exists (conflicts with our dns_sink)
    systemctl stop dnsmasq 2>/dev/null || true
    systemctl disable dnsmasq 2>/dev/null || true
    log_info "System dnsmasq disabled (conflicts with dns_sink)"
    # NAT and IP forwarding service
    cat > "$SYSTEMD_DIR/fsd-nat.service" << 'EOF'
[Unit]
Description=FSD NAT and IP Forwarding
After=network.target fsd-hotspot.service
Before=fsd-dnsmasq.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/sbin/iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
ExecStart=/usr/sbin/iptables -A FORWARD -i wlan0 -o eth0 -j ACCEPT
ExecStart=/usr/sbin/iptables -A FORWARD -i eth0 -o wlan0 -m state --state RELATED,ESTABLISHED -j ACCEPT
ExecStop=/usr/sbin/iptables -t nat -D POSTROUTING -o eth0 -j MASQUERADE
ExecStop=/usr/sbin/iptables -D FORWARD -i wlan0 -o eth0 -j ACCEPT
ExecStop=/usr/sbin/iptables -D FORWARD -i eth0 -o wlan0 -m state --state RELATED,ESTABLISHED -j ACCEPT

[Install]
WantedBy=multi-user.target
EOF
    log_ok "fsd-nat.service created"
    
    # Enable IP forwarding permanently
    echo "net.ipv4.ip_forward=1" > /etc/sysctl.d/99-fsd-forwarding.conf
    sysctl -p /etc/sysctl.d/99-fsd-forwarding.conf >/dev/null 2>&1
    log_ok "IP forwarding enabled permanently"

    
    # Reload systemd
    systemctl daemon-reload
    log_ok "Systemd reloaded"
}

configure_network() {
    log_step "7/8" "Configuring network"
    
    # Create hostapd configuration
    cat > "$CONFIG_DIR/hostapd.conf" << 'EOF'
# FSD Hotspot Configuration
interface=wlan0
driver=nl80211
ssid=FSD-PC
hw_mode=g
channel=7
wmm_enabled=0
macaddr_acl=0
auth_algs=1
ignore_broadcast_ssid=0
wpa=2
wpa_passphrase=fsd2026!!
wpa_key_mgmt=WPA-PSK
wpa_pairwise=TKIP
rsn_pairwise=CCMP
EOF
    log_ok "hostapd.conf created"
    
    # Create dnsmasq configuration (DHCP only - DNS handled by dns_sink.py)
    cat > "$CONFIG_DIR/dnsmasq.conf" << 'EOF'
# FSD DHCP Configuration (DNS disabled - handled by dns_sink.py)
interface=wlan0
bind-interfaces

# DHCP settings
dhcp-range=192.168.4.10,192.168.4.100,255.255.255.0,24h
dhcp-option=3,192.168.4.1
dhcp-option=6,192.168.4.1

# Disable DNS (port 53 used by dns_sink.py)
port=0

log-dhcp
EOF
    log_ok "dnsmasq.conf created (DHCP only)"
    
    # Create network setup script
    cat > "$INSTALL_DIR/setup-network.sh" << 'EOF'
#!/bin/bash
# Setup network interfaces for FSD intercept

# Configure wlan0 as AP
ip addr flush dev wlan0
ip addr add 192.168.4.1/24 dev wlan0
ip link set wlan0 up

# Enable IP forwarding
echo 1 > /proc/sys/net/ipv4/ip_forward

# Setup NAT (assuming eth0 is upstream)
iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
iptables -A FORWARD -i wlan0 -o eth0 -j ACCEPT
iptables -A FORWARD -i eth0 -o wlan0 -m state --state RELATED,ESTABLISHED -j ACCEPT

# Allow required ports
iptables -A INPUT -p tcp --dport 443 -j ACCEPT
iptables -A INPUT -p tcp --dport 4567 -j ACCEPT
iptables -A INPUT -p tcp --dport 8080 -j ACCEPT
iptables -A INPUT -p tcp --dport 8900 -j ACCEPT
iptables -A INPUT -p udp --dport 53 -j ACCEPT
EOF
    chmod +x "$INSTALL_DIR/setup-network.sh"
    log_ok "Network setup script created"
    
    # Enable IP forwarding permanently
    if ! grep -q "net.ipv4.ip_forward=1" /etc/sysctl.conf; then
        echo "net.ipv4.ip_forward=1" >> /etc/sysctl.conf
        log_ok "IP forwarding enabled in sysctl.conf"
    fi
}

create_management_scripts() {
    log_step "8/8" "Creating management scripts"
    
    # Main control script
    cat > "$INSTALL_DIR/fsd-control" << 'EOF'
#!/bin/bash
# FSD Intercept Control Script

case "$1" in
    start)
        echo "Starting FSD intercept services..."
        /opt/fsd-mitm/setup-network.sh
        systemctl start fsd-hotspot
        sleep 2
        systemctl start fsd-dnsmasq
        sleep 2
        systemctl start fsd-mitm
        echo "Services started. Dashboard: http://192.168.4.1:8900"
        ;;
    stop)
        echo "Stopping FSD intercept services..."
        systemctl stop fsd-mitm
        systemctl stop fsd-dnsmasq
        systemctl stop fsd-hotspot
        echo "Services stopped"
        ;;
    restart)
        $0 stop
        sleep 2
        $0 start
        ;;
    status)
        echo "=== FSD Intercept Status ==="
        systemctl status fsd-mitm --no-pager
        systemctl status fsd-hotspot --no-pager
        systemctl status fsd-dnsmasq --no-pager
        ;;
    enable)
        echo "Enabling FSD services at boot..."
        systemctl enable fsd-hotspot
        systemctl enable fsd-nat
        systemctl enable fsd-dnsmasq
        systemctl enable fsd-mitm
        echo "Services enabled"
        ;;
    disable)
        echo "Disabling FSD services at boot..."
        systemctl disable fsd-mitm
        systemctl disable fsd-dnsmasq
        systemctl disable fsd-hotspot
        echo "Services disabled"
        ;;
    logs)
        journalctl -u fsd-mitm -f
        ;;
    *)
        echo "Usage: $0 {start|stop|restart|status|enable|disable|logs}"
        exit 1
        ;;
esac
EOF
    chmod +x "$INSTALL_DIR/fsd-control"
    
    # Create symlink in /usr/local/bin
    ln -sf "$INSTALL_DIR/fsd-control" /usr/local/bin/fsd-control
    log_ok "Control script created: fsd-control"
}

print_summary() {
    echo -e "\n${CYAN}============================================${NC}"
    echo -e "${GREEN}Installation Summary${NC}"
    echo -e "${CYAN}============================================${NC}"
    echo -e "  Result: ${GREEN}OK=$OK_COUNT${NC} ${YELLOW}WARN=$WARN_COUNT${NC} ${RED}FAIL=$FAIL_COUNT${NC}"
    echo -e "${CYAN}============================================${NC}"
    echo -e "  ${GREEN}Installation directory:${NC} $INSTALL_DIR"
    echo -e "  ${GREEN}Log directory:${NC} $LOG_DIR"
    echo -e "  ${GREEN}Configuration:${NC} $CONFIG_DIR"
    echo -e "\n${CYAN}Management Commands:${NC}"
    echo -e "  ${GREEN}Start services:${NC}    sudo fsd-control start"
    echo -e "  ${GREEN}Stop services:${NC}     sudo fsd-control stop"
    echo -e "  ${GREEN}Service status:${NC}    sudo fsd-control status"
    echo -e "  ${GREEN}Enable at boot:${NC}    sudo fsd-control enable"
    echo -e "  ${GREEN}View logs:${NC}         sudo fsd-control logs"
    echo -e "\n${CYAN}Dashboard:${NC} http://192.168.4.1:8900"
    echo -e "\n${CYAN}Wi-Fi Hotspot:${NC}"
    echo -e "  ${GREEN}SSID:${NC}     FSD-PC"
    echo -e "  ${GREEN}Password:${NC} fsd2026!!"
    echo -e "  ${GREEN}IP Range:${NC} 192.168.4.10-100"
    echo -e "\n${GREEN}Installation complete!${NC}"
    
    if [ "$FAIL_COUNT" -gt 0 ]; then
        echo -e "\n${RED}WARNING: Some steps failed. Review output above.${NC}"
        exit 1
    fi
}

uninstall() {
    log_step "UNINSTALL" "Removing FSD intercept"
    
    # Stop services
    systemctl stop fsd-mitm 2>/dev/null || true
    systemctl stop fsd-dnsmasq 2>/dev/null || true
    systemctl stop fsd-hotspot 2>/dev/null || true
    
    # Disable services
    systemctl disable fsd-mitm 2>/dev/null || true
    systemctl disable fsd-dnsmasq 2>/dev/null || true
    systemctl disable fsd-hotspot 2>/dev/null || true
    
    # Remove service files
    rm -f "$SYSTEMD_DIR/fsd-mitm.service"
    rm -f "$SYSTEMD_DIR/fsd-hotspot.service"
    rm -f "$SYSTEMD_DIR/fsd-dnsmasq.service"
    systemctl daemon-reload
    
    # Remove installation
    rm -rf "$INSTALL_DIR"
    rm -rf "$CONFIG_DIR"
    rm -f /usr/local/bin/fsd-control
    
    # Remove user
    userdel "$SERVICE_USER" 2>/dev/null || true
    
    log_ok "FSD intercept uninstalled"
}

# Main execution
main() {
    echo -e "${CYAN}=====================================${NC}"
    echo -e "${GREEN}FSD Intercept Linux Installer${NC}"
    echo -e "${CYAN}=====================================${NC}"
    
    if [ "$1" = "--uninstall" ]; then
        check_root
        uninstall
        exit 0
    fi
    
    check_root
    detect_system
    check_prerequisites
    
    if [ "$1" = "--check" ]; then
        echo -e "\n${GREEN}Prerequisite check complete${NC}"
        exit 0
    fi
    
    install_dependencies
    create_user
    install_files
    setup_python_venv
    create_systemd_services
    configure_network
    create_management_scripts
    print_summary
}

# Parse arguments
CHECK_ONLY=false
UNINSTALL=false

for arg in "$@"; do
    case $arg in
        --check)
            CHECK_ONLY=true
            ;;
        --uninstall)
            UNINSTALL=true
            ;;
        --help|-h)
            echo "FSD Intercept Linux Installer"
            echo ""
            echo "Usage: sudo $0 [OPTIONS]"
            echo ""
            echo "Options:"
            echo "  --check       Check prerequisites only"
            echo "  --uninstall   Remove installation"
            echo "  --help        Show this help"
            exit 0
            ;;
    esac
done

main "$@"




