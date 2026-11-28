#!/bin/bash
# start-hotspot.sh - Start FSD intercept in hotspot mode (Linux/Raspberry Pi)
#
# Usage:
#   sudo ./start-hotspot.sh                 # Start all services
#   sudo ./start-hotspot.sh --status        # Check status only

set -e

INSTALL_DIR="/opt/fsd-mitm"
WLAN_INTERFACE="wlan0"
UPSTREAM_INTERFACE="eth0"
HOTSPOT_IP="192.168.4.1"
HOTSPOT_SUBNET="192.168.4.0/24"
DHCP_RANGE_START="192.168.4.10"
DHCP_RANGE_END="192.168.4.100"

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

check_root() {
    if [ "$EUID" -ne 0 ]; then
        echo -e "${RED}This script must be run as root${NC}"
        exit 1
    fi
}

check_status() {
    echo -e "\n${CYAN}===== FSD Intercept Status =====${NC}\n"
    
    # Check hotspot interface
    if ip addr show "$WLAN_INTERFACE" 2>/dev/null | grep -q "$HOTSPOT_IP"; then
        echo -e "${GREEN}✓${NC} Hotspot interface: $WLAN_INTERFACE ($HOTSPOT_IP)"
    else
        echo -e "${RED}✗${NC} Hotspot interface: DOWN"
    fi
    
    # Check hostapd
    if pgrep hostapd >/dev/null; then
        echo -e "${GREEN}✓${NC} Hotspot (hostapd): RUNNING"
    else
        echo -e "${YELLOW}○${NC} Hotspot (hostapd): NOT RUNNING"
    fi
    
    # Check dnsmasq
    if pgrep dnsmasq >/dev/null; then
        echo -e "${GREEN}✓${NC} DHCP/DNS (dnsmasq): RUNNING"
    else
        echo -e "${YELLOW}○${NC} DHCP/DNS (dnsmasq): NOT RUNNING"
    fi
    
    # Check port 443
    if ss -tlnp | grep -q ":443 "; then
        echo -e "${GREEN}✓${NC} 443 intercept: LISTENING"
    else
        echo -e "${YELLOW}○${NC} 443 intercept: NOT LISTENING"
    fi
    
    # Check port 53
    if ss -ulnp | grep -q ":53 "; then
        echo -e "${GREEN}✓${NC} DNS 53: LISTENING"
    else
        echo -e "${YELLOW}○${NC} DNS 53: NOT LISTENING"
    fi
    
    # Check port 8900
    if ss -tlnp | grep -q ":8900 "; then
        echo -e "${GREEN}✓${NC} Dashboard 8900: LISTENING"
    else
        echo -e "${YELLOW}○${NC} Dashboard 8900: NOT LISTENING"
    fi
    
    # Check connected clients
    CLIENTS=$(iw dev "$WLAN_INTERFACE" station dump 2>/dev/null | grep -c "^Station" || echo "0")
    if [ "$CLIENTS" -gt 0 ]; then
        echo -e "${GREEN}✓${NC} Connected clients: $CLIENTS"
    else
        echo -e "${YELLOW}○${NC} Connected clients: 0 (vehicle not connected)"
    fi
    
    echo ""
}

setup_network() {
    echo -e "${CYAN}Setting up network...${NC}"
    
    # Bring down interface
    ip link set "$WLAN_INTERFACE" down 2>/dev/null || true
    
    # Configure interface
    ip addr flush dev "$WLAN_INTERFACE"
    ip addr add "$HOTSPOT_IP/24" dev "$WLAN_INTERFACE"
    ip link set "$WLAN_INTERFACE" up
    
    # Enable IP forwarding
    echo 1 > /proc/sys/net/ipv4/ip_forward
    
    # Setup NAT
    iptables -t nat -F POSTROUTING 2>/dev/null || true
    iptables -t nat -A POSTROUTING -o "$UPSTREAM_INTERFACE" -j MASQUERADE
    
    # Setup forwarding
    iptables -F FORWARD 2>/dev/null || true
    iptables -A FORWARD -i "$WLAN_INTERFACE" -o "$UPSTREAM_INTERFACE" -j ACCEPT
    iptables -A FORWARD -i "$UPSTREAM_INTERFACE" -o "$WLAN_INTERFACE" -m state --state RELATED,ESTABLISHED -j ACCEPT
    
    # Allow required ports
    iptables -F INPUT 2>/dev/null || true
    iptables -A INPUT -i lo -j ACCEPT
    iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
    iptables -A INPUT -p tcp --dport 443 -j ACCEPT
    iptables -A INPUT -p tcp --dport 4567 -j ACCEPT
    iptables -A INPUT -p tcp --dport 8080 -j ACCEPT
    iptables -A INPUT -p tcp --dport 8900 -j ACCEPT
    iptables -A INPUT -p udp --dport 53 -j ACCEPT
    iptables -A INPUT -p udp --dport 67 -j ACCEPT  # DHCP
    
    echo -e "${GREEN}✓${NC} Network configured"
}

start_hostapd() {
    echo -e "${CYAN}Starting Wi-Fi hotspot...${NC}"
    
    # Check if hostapd config exists
    if [ ! -f /etc/hostapd/hostapd.conf ]; then
        # Create basic hostapd config
        cat > /etc/hostapd/hostapd.conf << EOF
interface=$WLAN_INTERFACE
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
    fi
    
    # Kill existing hostapd
    pkill hostapd 2>/dev/null || true
    sleep 1
    
    # Start hostapd
    hostapd -B /etc/hostapd/hostapd.conf
    sleep 2
    
    if pgrep hostapd >/dev/null; then
        echo -e "${GREEN}✓${NC} Hotspot started (SSID: FSD-PC, Password: fsd2026!!)"
    else
        echo -e "${RED}✗${NC} Failed to start hotspot"
        exit 1
    fi
}

start_dnsmasq() {
    echo -e "${CYAN}Starting DHCP/DNS server...${NC}"
    
    # Create dnsmasq config
    cat > /tmp/fsd-dnsmasq.conf << EOF
interface=$WLAN_INTERFACE
bind-interfaces
dhcp-range=$DHCP_RANGE_START,$DHCP_RANGE_END,255.255.255.0,24h
dhcp-option=3,$HOTSPOT_IP
dhcp-option=6,$HOTSPOT_IP
server=8.8.8.8
server=8.8.4.4
log-queries
log-dhcp
address=/mothership.vn.teslamotors.com/$HOTSPOT_IP
address=/api-prd.vn.cloud.tesla.cn/$HOTSPOT_IP
EOF
    
    # Kill existing dnsmasq
    pkill dnsmasq 2>/dev/null || true
    sleep 1
    
    # Start dnsmasq
    dnsmasq --conf-file=/tmp/fsd-dnsmasq.conf
    sleep 1
    
    if pgrep dnsmasq >/dev/null; then
        echo -e "${GREEN}✓${NC} DHCP/DNS started"
    else
        echo -e "${RED}✗${NC} Failed to start DHCP/DNS"
        exit 1
    fi
}

start_intercept() {
    echo -e "${CYAN}Starting intercept services...${NC}"
    
    # Check if running from installed location or source
    if [ -d "$INSTALL_DIR/app" ]; then
        WORK_DIR="$INSTALL_DIR/app"
        PYTHON="$INSTALL_DIR/venv/bin/python"
    else
        WORK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/app" && pwd)"
        # Try to use venv if available
        if [ -f "../.venv/bin/python" ]; then
            PYTHON="../.venv/bin/python"
        else
            PYTHON="python3"
        fi
    fi
    
    cd "$WORK_DIR" || exit 1
    
    # Start using cli.py if available
    if [ -f "cli.py" ]; then
        "$PYTHON" cli.py start --ip "$HOTSPOT_IP" >/dev/null 2>&1 &
        sleep 2
        echo -e "${GREEN}✓${NC} Intercept services started"
    else
        # Fallback: start services individually
        
        # Start DNS sink
        "$PYTHON" dns_sink.py --ip "$HOTSPOT_IP" --redirect mothership.vn.teslamotors.com \
            --log logs/dns.jsonl >/dev/null 2>&1 &
        echo -e "${GREEN}✓${NC} DNS sink started"
        
        # Start mitmproxy for 443 intercept
        "$INSTALL_DIR/venv/bin/mitmdump" -s fsd_mock.py \
            --mode reverse:https://mothership.vn.teslamotors.com@443 \
            --listen-port 443 --set block_global=false >/dev/null 2>&1 &
        echo -e "${GREEN}✓${NC} 443 intercept started"
        
        # Start dashboard
        "$PYTHON" web/fsd_panel.py --host 0.0.0.0 --port 8900 >/dev/null 2>&1 &
        echo -e "${GREEN}✓${NC} Dashboard started"
    fi
}

main() {
    echo -e "\n${CYAN}===== FSD Intercept Hotspot Mode =====${NC}\n"
    
    if [ "$1" = "--status" ] || [ "$1" = "-s" ]; then
        check_status
        exit 0
    fi
    
    check_root
    
    # Setup network
    setup_network
    
    # Start services
    start_hostapd
    start_dnsmasq
    start_intercept
    
    echo -e "\n${GREEN}✓ All services started${NC}\n"
    check_status
    
    echo -e "${CYAN}Dashboard:${NC} http://$HOTSPOT_IP:8900"
    echo -e "${CYAN}Wi-Fi:${NC} Connect vehicle to 'FSD-PC' (password: fsd2026!!)\n"
}

main "$@"
